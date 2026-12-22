import AppKit
import CoreAudio
import SwiftUI

struct Cable: Codable, Hashable { var source: String; var target: String }

struct Patch: Codable, Equatable {
    static let speakers = "speakers"
    static let recorder = "recorder"

    var sources: [String] = []
    var targets: [String] = []
    var cables: [Cable] = []
    var enabled = true
    /// Slider positions below 100 %. Optional, so patches saved by older versions still load.
    private var volumes: [String: Double]?

    init(sources: [String] = [], targets: [String] = []) {
        self.sources = sources
        self.targets = targets
    }

    private static func key(_ cable: Cable) -> String { cable.source + "→" + cable.target }
    func volume(_ cable: Cable) -> Double { volumes?[Self.key(cable)] ?? 1 }
    mutating func setVolume(_ value: Double, of cable: Cable) {
        guard cables.contains(cable) else { return }
        volumes = volumes ?? [:]
        volumes?[Self.key(cable)] = value >= 1 ? nil : max(0, value)
    }
    /// Squared, so the slider feels even to the ear.
    func gain(_ cable: Cable) -> Float { let v = Float(volume(cable)); return v * v }

    mutating func connect(_ source: String, _ target: String) {
        let cable = Cable(source: source, target: target)
        guard source != target, !cables.contains(cable) else { return }
        cables.append(cable)
    }
    mutating func disconnect(_ cable: Cable) {
        cables.removeAll { $0 == cable }
        volumes?[Self.key(cable)] = nil
    }
    mutating func removeSource(_ id: String) {
        sources.removeAll { $0 == id }
        cables.filter { $0.source == id }.forEach { disconnect($0) }
    }
    mutating func removeTarget(_ id: String) {
        targets.removeAll { $0 == id }
        cables.filter { $0.target == id }.forEach { disconnect($0) }
    }

    /// Turns cables into taps. `processes` only contains open apps.
    func requests(open: Set<String>, processes: [String: [AudioObjectID]],
                  devices: [String: String], systemOutput: String?, recordingTo file: URL?) -> [Router.Request] {
        guard enabled else { return [] }
        let live = cables.filter { cable in
            open.contains(cable.source)
                && (cable.target == Self.speakers || cable.target == Self.recorder 
                    || (open.contains(cable.target) && devices[cable.target] != nil))
        }
        /// The untouched system output is best at full volume; only quieter cables are played by the app.
        func passesThrough(_ cable: Cable) -> Bool { systemOutput == nil || volume(cable) >= 1 }
        func inputs(_ cables: [Cable]) -> [TapInput] {
            cables.map { TapInput(id: $0.source, processes: (processes[$0.source] ?? []).sorted(), gain: gain($0)) }
        }
        var result: [Router.Request] = []
        for source in sources where live.contains(where: { $0.source == source }) {
            let own = (processes[source] ?? []).sorted()
            guard !own.isEmpty else { continue }
            let speaker = Cable(source: source, target: Self.speakers)
            let heard = live.contains(speaker) && passesThrough(speaker)
            result.append(.init(key: "source." + source, name: "Patchbay Source",
                                inputs: [TapInput(id: source, processes: own, muted: !heard)]))
        }
        for target in targets where live.contains(where: { $0.target == target }) {
            result.append(.init(key: "target." + target, name: "Patchbay Target",
                                inputs: inputs(live.filter { $0.target == target }), output: devices[target]))
        }
        let quieter = live.filter { $0.target == Self.speakers && !passesThrough($0) }
        if !quieter.isEmpty {
            result.append(.init(key: "target." + Self.speakers, name: "Patchbay Speakers",
                                inputs: inputs(quieter), output: systemOutput))
        }
        if let file {
            result.append(.init(key: Self.recorder, name: "Patchbay Recording",
                                inputs: inputs(live.filter { $0.target == Self.recorder }), file: file))
        }
        return result
    }
}

struct OpenApp: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage
    var playing: Bool
}

final class Levels: ObservableObject {
    @Published var values: [String: (Float, Float)] = [:]
}

final class PatchModel: ObservableObject {
    @Published var patch: Patch { didSet { if patch != oldValue { save(); sync() } } }
    @Published private(set) var apps: [OpenApp] = []
    @Published var selected: Cable?
    @Published private(set) var recordingSince: Date?
    @Published private(set) var lastRecording: URL?
    @Published private(set) var error: String?
    @Published private(set) var silentSource: String?
    @Published private(set) var installing = false
    @Published private(set) var drivers: Set<String> = []
    /// UID of the system output, or nil if the speaker volume cannot be changed there.
    @Published private(set) var systemOutput: String?
    let levels = Levels()

    private let router: Router?
    private var processes: [String: [AudioObjectID]] = [:]
    private var recordingFile: URL?
    private var silence: [String: Int] = [:]
    private var refreshTimer: Timer?
    private var meterTimer: Timer?
    private static let storeKey = "patch"

    init(live: Bool = true) {
        router = live ? Router() : nil
        let stored = live ? UserDefaults.standard.data(forKey: Self.storeKey) : nil
        patch = stored.flatMap { try? JSONDecoder().decode(Patch.self, from: $0) } ?? Patch()
        router?.onError = { [weak self] in self?.error = $0 }
        refresh()
        if stored == nil && live { prefill() }
        guard live else { return }
        // All taps become invalid when the audio service restarts.
        var restarted = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyServiceRestarted,
                                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &restarted, .main) { [weak self] _, _ in
            self?.audioRestarted()
        }
        let refreshTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        let meterTimer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.updateLevels() }
        RunLoop.main.add(refreshTimer, forMode: .common)
        RunLoop.main.add(meterTimer, forMode: .common)
        self.refreshTimer = refreshTimer
        self.meterTimer = meterTimer
    }

    /// Sample patch with installed apps, used for the README screenshot.
    static func demo(sources: [String], target: String) -> PatchModel {
        let model = PatchModel(live: false)
        model.apps = (sources + [target]).compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return OpenApp(id: id, name: url.deletingPathExtension().lastPathComponent,
                           icon: NSWorkspace.shared.icon(forFile: url.path), playing: true)
        }
        model.patch.sources = sources
        model.patch.targets = [target]
        return model
    }

    // MARK: Visible parts

    func app(_ id: String) -> OpenApp? { apps.first { $0.id == id } }
    var sources: [OpenApp] { patch.sources.compactMap(app) }
    var targetIDs: [String] { [Patch.speakers, Patch.recorder] + patch.targets.filter { app($0) != nil } }
    var cables: [Cable] {
        let targets = Set(targetIDs)
        return patch.cables.filter { app($0.source) != nil && targets.contains($0.target) }
    }
    func name(_ id: String) -> String {
        switch id {
        case Patch.speakers: return L("Speakers")
        case Patch.recorder: return L("Recording")
        default: return app(id)?.name ?? id
        }
    }
    var hasRecorderCable: Bool { cables.contains { $0.target == Patch.recorder } }

    // MARK: Actions

    func connect(_ source: String, _ target: String) {
        guard source != target else { return }
        patch.connect(source, target)
        selected = Cable(source: source, target: target)
    }
    func disconnect(_ cable: Cable) {
        patch.disconnect(cable)
        if selected == cable { selected = nil }
    }
    func toggleMonitor(_ source: String) {
        let cable = Cable(source: source, target: Patch.speakers)
        if patch.cables.contains(cable) { patch.disconnect(cable) } else { patch.connect(source, Patch.speakers) }
    }
    func isMonitored(_ source: String) -> Bool {
        patch.cables.contains(Cable(source: source, target: Patch.speakers))
    }

    private static let recordings = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OSX Patchbay", isDirectory: true)

    func showRecordings() {
        try? FileManager.default.createDirectory(at: Self.recordings, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.recordings)
    }

    func setAutostart(_ on: Bool) {
        error = LoginItem.set(on)
        objectWillChange.send()
    }

    func toggleRecording() {
        if recordingSince != nil { finishRecording(); sync(); return }
        guard patch.enabled, hasRecorderCable else { return }
        let folder = Self.recordings
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            self.error = error.localizedDescription
            return
        }
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        recordingFile = folder.appendingPathComponent("Patchbay \(format.string(from: Date())).wav")
        recordingSince = Date()
        lastRecording = nil
        sync()
    }

    private func finishRecording() {
        guard recordingSince != nil else { return }
        lastRecording = recordingFile
        recordingFile = nil
        recordingSince = nil
    }

    // MARK: Driver

    /// Target apps whose virtual device is currently available.
    private var devices: [String: String] {
        Driver.slots(for: patch.targets).compactMapValues { drivers.contains($0.uid) ? $0.uid : nil }
    }
    func deviceName(_ target: String) -> String? { Driver.slots(for: patch.targets)[target]?.name }
    func lacksDevice(_ cable: Cable) -> Bool {
        cable.target != Patch.speakers && cable.target != Patch.recorder && devices[cable.target] == nil
    }
    var needsDriver: Bool { cables.contains { lacksDevice($0) && deviceName($0.target) != nil } }

    func installDriver() {
        guard !installing else { return }
        if recordingSince != nil { finishRecording(); sync() }
        installing = true
        Driver.install { [weak self] message in
            guard let self else { return }
            error = message
            // The audio service needs a moment after restarting.
            DispatchQueue.main.asyncAfter(deadline: .now() + (message == nil ? 3 : 0)) {
                self.installing = false
                if message == nil { self.audioRestarted() }
            }
        }
    }

    private func audioRestarted() {
        finishRecording()
        router?.stopAll()
        refresh()
    }

    // MARK: Sync

    private func refresh() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        let audio = AudioProcesses.byApp(running)
        processes = audio.mapValues { $0.map(\.object) }
        var seen = Set<String>()
        let next = running.compactMap { app -> OpenApp? in
            guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return OpenApp(id: id, name: app.localizedName ?? id,
                           icon: self.app(id)?.icon ?? app.icon ?? NSImage(),
                           playing: audio[id]?.contains(where: \.playing) ?? false)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if next != apps { apps = next }
        let found = Driver.availableUIDs()
        if found != drivers { drivers = found }
        let output = playableSystemOutput()
        if output != systemOutput { systemOutput = output }
        if let selected, !cables.contains(selected) { self.selected = nil }
        if let message = router?.recordingError(Patch.recorder) { error = message }
        sync()
    }

    private func prefill() {
        patch.sources = Array(apps.filter(\.playing).map(\.id).prefix(3))
        patch.targets = ["com.apple.logic10", "com.apple.garageband10"].filter { app($0) != nil }
    }

    private func sync() {
        if !patch.enabled || !hasRecorderCable { finishRecording() }
        router?.apply(patch.requests(open: Set(apps.map(\.id)), 
                                     processes: processes, devices: devices, systemOutput: systemOutput, recordingTo: recordingFile))
    }

    private func save() {
        guard router != nil, let data = try? JSONEncoder().encode(patch) else { return }
        UserDefaults.standard.set(data, forKey: Self.storeKey)
    }

    private func updateLevels() {
        guard let peaks = router?.peaks() else { return }
        var next: [String: (Float, Float)] = [:]
        var silent: String?
        for source in patch.sources {
            guard let peak = peaks["source." + source] else { silence[source] = 0; continue }
            let old = levels.values[source] ?? (0, 0)
            next[source] = (max(Self.scale(peak.0), old.0 - 0.06), max(Self.scale(peak.1), old.1 - 0.06))
            let quiet = peak.0 == 0 && peak.1 == 0 && app(source)?.playing == true
            silence[source] = quiet ? (silence[source] ?? 0) + 1 : 0
            if silence[source]! > 80 { silent = source }
        }
        for cable in cables where !lacksDevice(cable) {
            guard let s = next[cable.source] else { continue }
            let old = next["→" + cable.target] ?? (0, 0)
            let drop = Self.scale(patch.gain(cable)) - 1
            next["→" + cable.target] = (max(old.0, s.0 + drop), max(old.1, s.1 + drop))
        }
        if !(next.isEmpty && levels.values.isEmpty) { levels.values = next }
        if silent != silentSource { silentSource = silent }
    }

    /// Maps a linear peak to a meter from −60 to 0 dB.
    static func scale(_ peak: Float) -> Float {
        peak <= 0 ? 0 : min(1, max(0, (20 * log10(peak) + 60) / 60))
    }

    func shutdown() {
        finishRecording()
        router?.stopAll()
    }
}
