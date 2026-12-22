import AppKit
import AVFoundation
import CoreAudio
import SwiftUI

/// Developer check: `OSXPatchbay --check <folder>` tests logic, audio and UI
/// and writes `check.txt` plus pictures of the UI into the folder.
enum SelfCheck {
    private static var lines: [String] = []
    private static var failures = 0
    private static func expect(_ ok: Bool, _ text: String) {
        lines.append((ok ? "OK      " : "FAILED  ") + text)
        if !ok { failures += 1 }
    }

    static func run(folder: String) -> Int32 {
        let folder = URL(fileURLWithPath: folder, isDirectory: true)
        logic()
        views(folder)
        mouse(folder)
        do { try audio(folder) } catch { expect(false, "Audio: \(error.localizedDescription)") }
        try? lines.joined(separator: "\n").appending("\n")
            .write(to: folder.appendingPathComponent("check.txt"), atomically: true, encoding: .utf8)
        return failures == 0 ? 0 : 1
    }

    private static func logic() {
        var patch = Patch(sources: ["a", "b"], targets: ["t"])
        patch.connect("a", "t"); patch.connect("a", "t"); patch.connect("a", "a")
        expect(patch.cables.count == 1, "No duplicate cable, no cable to itself")
        patch.connect("b", "t"); patch.connect("b", Patch.speakers)
        func requests(_ open: Set<String>, devices: [String: String] = ["t": "D"]) -> [Router.Request] {
            patch.requests(open: open, processes: ["a": [1], "b": [2]], devices: devices, systemOutput: "S", recordingTo: nil)
        }
        let all = requests(["a", "b", "t"])
        expect(all.first { $0.key == "source.a" }?.inputs[0].muted == true, "Source is muted without a speaker cable")
        expect(all.first { $0.key == "source.b" }?.inputs[0].muted == false, "Source stays audible with a speaker cable")
        expect(all.first { $0.key == "target.t" }?.inputs.map(\.processes) == [[1], [2]], "Two sources are mixed in the target")
        expect(!requests(["a", "b"]).contains { $0.key == "source.a" }, "Target closed: source plays normally again")
        expect(requests(["b", "t"]).first { $0.key == "target.t" }?.inputs.map(\.processes) == [[2]], "Closed source is dropped")
        let speaker = Cable(source: "b", target: Patch.speakers)
        patch.setVolume(0.5, of: speaker)
        patch.setVolume(0.5, of: Cable(source: "a", target: "t"))
        let quiet = requests(["a", "b", "t"])
        expect(quiet.first { $0.key == "target.t" }?.inputs.map(\.gain) == [0.25, 1], "Volume applies to one cable only")
        expect(quiet.first { $0.key == "source.b" }?.inputs[0].muted == true
            && quiet.first { $0.key == "target.speakers" }?.output == "S", "Quieter speaker cable is played by the app")
        let copy = try? JSONDecoder().decode(Patch.self, from: JSONEncoder().encode(patch))
        expect(copy == patch, "Volume is saved")
        let old = #"{"sources":["a"],"targets":[],"cables":[{"source":"a","target":"speakers"}],"enabled":true}"#
        expect((try? JSONDecoder().decode(Patch.self, from: Data(old.utf8)))?.cables.count == 1, "Patches of older versions still load")
        patch.setVolume(1, of: speaker)
        expect(!requests(["a", "t"], devices: [:]).contains { $0.key == "source.a" }, "No source is muted without the driver")
        let slots = Driver.slots(for: ["com.apple.logic10", "x", "com.apple.garageband10", "y", "z"])
        expect(Set(slots.values.map(\.uid)).count == 4 && slots["z"] == nil, "Every target app gets its own device")
        patch.enabled = false
        expect(requests(["a", "b", "t"]).isEmpty && patch.cables.count == 3, "Off: no routing, cables stay")
        expect(Board.targetRow(at: CGPoint(x: 360, y: Board.y(1) + 9), count: 3) == 1
            && Board.targetRow(at: CGPoint(x: 200, y: Board.y(1)), count: 3) == nil, "Dropping hits the right target")
    }

    private static func views(_ folder: URL) {
        let model = PatchModel(live: false)
        let ids = model.apps.map(\.id)
        snapshot(model, folder.appendingPathComponent("empty.png"))
        guard ids.count >= 3 else { return }
        model.patch.sources = Array(ids.prefix(3))
        model.patch.targets = [ids.last!]
        model.connect(ids[1], Patch.recorder)
        model.connect(ids[2], Patch.speakers)
        model.connect(ids[0], ids.last!)
        model.levels.values = [ids[0]: (0.74, 0.68), ids[1]: (0.5, 0.57), ids[2]: (0.3, 0.35),
                               "→" + ids.last!: (0.74, 0.68), "→recorder": (0.5, 0.57), "→speakers": (0.3, 0.35)]
        snapshot(model, folder.appendingPathComponent("on.png"))
        model.levels.values = [:]
        model.patch.enabled = false
        model.selected = nil
        snapshot(model, folder.appendingPathComponent("off.png"))
    }

    /// Renders the pictures for the README into a folder.
    static func screenshot(to path: String) {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let sources = ["com.spotify.client", "org.videolan.vlc", "com.apple.Safari"], target = "com.apple.garageband10"
        let model = PatchModel.demo(sources: sources, target: target)
        model.connect(sources[1], Patch.recorder)
        model.connect(sources[2], Patch.speakers)
        model.connect(sources[0], target)
        model.patch.setVolume(0.6, of: Cable(source: sources[2], target: Patch.speakers))
        model.levels.values = [sources[0]: (0.78, 0.71), sources[1]: (0.55, 0.61), sources[2]: (0.36, 0.42),
                               "→" + target: (0.78, 0.71), "→recorder": (0.55, 0.61), "→speakers": (0.36, 0.42)]
        render(ReadmeHero(model: model), to: folder.appendingPathComponent("hero.jpg"))
        render(ReadmeLogo(dark: false), to: folder.appendingPathComponent("logo-light.png"))
        render(ReadmeLogo(dark: true), to: folder.appendingPathComponent("logo-dark.png"))
    }

    private static func render<Content: View>(_ content: Content, to url: URL) {
        let view = NSHostingView(rootView: content)
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let jpeg = url.pathExtension == "jpg"
        try? rep.representation(using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.9] : [:])?.write(to: url)
    }

    private static func snapshot(_ model: PatchModel, _ url: URL) {
        let view = NSHostingView(rootView: PatchbayView(model: model))
        view.appearance = NSAppearance(named: .darkAqua)
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Sends real mouse events to the UI.
    private static func mouse(_ folder: URL) {
        let model = PatchModel(live: false)
        guard model.apps.count >= 2 else { expect(false, "Too few open apps for the mouse check"); return }
        let first = model.apps[0].id, second = model.apps[1].id
        model.patch.sources = [first, second]
        let view = NSHostingView(rootView: PatchbayView(model: model))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        window.alphaValue = 0
        window.orderFrontRegardless()
        func pause(_ time: Double = 0.05) {
            let end = Date().addingTimeInterval(time)
            while Date() < end {
                if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
        }
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: view.frame.height - y), modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
            pause()
        }
        func click(_ x: CGFloat, _ y: CGFloat) { send(.leftMouseDown, x, y); send(.leftMouseUp, x, y); pause(0.4) }
        func capture(_ name: String) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
        }
        pause(0.4)
        let top: CGFloat = 47   // height of the header
        let y1 = top + Board.y(0), y2 = top + Board.y(1)
        send(.leftMouseDown, 40, y1)
        for x in stride(from: CGFloat(60), through: 240, by: 30) { send(.leftMouseDragged, x, y1 + (x - 40) / 5) }
        capture("drag.png")
        send(.leftMouseDragged, 355, y2); send(.leftMouseUp, 355, y2); pause(0.3)
        expect(model.cables == [Cable(source: first, target: Patch.recorder)], "Dragging plugs a cable into the target")
        send(.leftMouseDown, 40, y2)
        for x in stride(from: CGFloat(60), through: 200, by: 35) { send(.leftMouseDragged, x, y2) }
        send(.leftMouseUp, 200, y2); pause(0.3)
        expect(model.cables.count == 1, "Dropping on empty space plugs nothing")
        click(40, y2); click(360, y1)
        expect(model.cables.contains(Cable(source: second, target: Patch.speakers)), "Clicking source and target plugs a cable")
        model.selected = nil; pause(0.2)
        click(200, (y1 + y2) / 2 + Board.sag * 0.75)
        expect(model.selected != nil, "Clicking a cable selects it")
        // The small sockets, in both directions.
        func dragBetween(_ x1: CGFloat, _ a: CGFloat, _ x2: CGFloat, _ b: CGFloat) {
            send(.leftMouseDown, x1, a)
            for i in 1...6 { let t = CGFloat(i) / 6; send(.leftMouseDragged, x1 + (x2 - x1) * t, a + (b - a) * t) }
            send(.leftMouseUp, x2, b); pause(0.3)
        }
        model.patch.cables = []
        click(72, y1); click(328, y2)
        expect(model.cables == [Cable(source: first, target: Patch.recorder)], "Clicking two sockets plugs a cable")
        dragBetween(72, y2, 328, y1)
        expect(model.cables.contains(Cable(source: second, target: Patch.speakers)), "Dragging from a source socket plugs a cable")
        model.patch.cables = []
        dragBetween(328, y1, 72, y1)
        expect(model.cables == [Cable(source: first, target: Patch.speakers)], "Dragging back from a target socket plugs a cable")
        model.connect(second, Patch.recorder); pause(0.3)
        capture("volume.png")
        let slider = top + Board.height(3) + 1 + 74
        if model.systemOutput != nil || model.selected?.target == Patch.recorder { dragBetween(330, slider, 130, slider) }
        let volume = model.patch.volume(Cable(source: second, target: Patch.recorder))
        expect(volume > 0.2 && volume < 0.5, "Slider changes the volume (\(volume))")
        expect(model.patch.volume(Cable(source: first, target: Patch.speakers)) == 1, "Other cables keep their volume")
        click(365, 23)
        expect(!model.patch.enabled && model.cables.count == 2, "Switch pauses, cables stay")
        click(365, 23)
        expect(model.patch.enabled, "Switch activates again")
        window.orderOut(nil)
    }

    /// Plays a test tone in a separate process, muted by the tap.
    private static func audio(_ folder: URL) throws {
        let tone = folder.appendingPathComponent("tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 25)!
        buffer.frameLength = buffer.frameCapacity
        for c in 0..<2 { for i in 0..<Int(buffer.frameLength) {
            // One second of silence first, so the tap is ready before the tone.
            buffer.floatChannelData![c][i] = i < 48000 ? 0 : 0.05 * sin(Float(i % 48000) * 440 * 2 * .pi / 48000)
        } }
        try AVAudioFile(forWriting: tone, settings: format.settings).write(from: buffer)
        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [tone.path]
        try player.run()
        defer { player.terminate(); try? FileManager.default.removeItem(at: tone) }

        var object = AudioObjectID(0)
        let deadline = Date().addingTimeInterval(3)
        while object == 0 && Date() < deadline {
            object = audioObjectList(kAudioHardwarePropertyProcessObjectList).first {
                audioValue($0, kAudioProcessPropertyPID, pid_t(-1)) == player.processIdentifier
            } ?? 0
            usleep(20000)
        }
        expect(object != 0, "Playing process is found")
        guard object != 0 else { return }

        let recording = folder.appendingPathComponent("recording.wav")
        let source = try TapEngine(name: "Patchbay Check", uid: "check.source",
                                   inputs: [TapInput(id: "a", processes: [object], muted: true)], recordTo: recording)
        var peak: Float = 0
        // Leaves time to answer the system prompt for audio permission.
        let end = Date().addingTimeInterval(20)
        while peak < 0.01 && Date() < end { peak = max(peak, source.takePeaks().0); usleep(100000) }
        expect(peak > 0.01, "Level of the test tone arrives (\(peak))")
        sleep(1)

        source.stop()
        let file = try AVAudioFile(forReading: recording)
        let read = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(max(1, file.length)))!
        try file.read(into: read)
        var top: Float = 0
        for i in 0..<Int(read.frameLength) { top = max(top, abs(read.floatChannelData![0][i])) }
        expect(top > 0.01, "WAV contains the test tone (\(Double(file.length) / file.fileFormat.sampleRate) s, peak \(top))")

        // The whole way from cable through router to meter, including off and on.
        var patch = Patch(sources: ["tone"])
        patch.connect("tone", Patch.recorder)
        let router = Router()
        func route() {
            router.apply(patch.requests(open: ["tone"], processes: ["tone": [object]],
                                        devices: [:], systemOutput: nil, recordingTo: nil))
        }
        func level(_ seconds: Double) -> Float {
            var peak: Float = 0
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { peak = max(peak, router.peaks()["source.tone"]?.0 ?? 0); usleep(50000) }
            return peak
        }
        route(); expect(level(1.5) > 0.01, "Plugged cable carries audio")
        patch.enabled = false; route(); _ = level(0.5)
        expect(router.peaks().isEmpty, "Switched off: all taps ended")
        patch.enabled = true; route(); expect(level(1.5) > 0.01, "Switched on again: audio is back at once")
        router.stopAll()
        // The way to GarageBand: tap → virtual device → its input.
        let uid = "OSXPatchbay:2"
        if let device = audioObjectList(kAudioHardwarePropertyDevices).first(where: { audioString($0, kAudioDevicePropertyDeviceUID) == uid }) {
            let target = try TapEngine(name: "Patchbay Check", uid: "check.target", inputs: [
                TapInput(id: "a", processes: [object], muted: true, gain: 0.5), TapInput(id: "b", processes: [object], gain: 0.25)
            ], playInto: uid)
            // The first second contains the start of the stream, so only the later readings count.
            let heard = try (0..<3).map { _ in try readInput(of: device) }
            expect(heard.dropFirst().allSatisfy { abs($0 - 0.0375) < 0.0005 },
                   "Two cables with 50 % and 25 % gain are mixed correctly at the virtual input (\(heard))")
            try target.update([TapInput(id: "a", processes: [object], muted: true, gain: 0.1), TapInput(id: "b", processes: [object], gain: 0)])
            usleep(200000)
            let lower = try readInput(of: device)
            expect(abs(lower - 0.005) < 0.001, "Volume changes while playing (\(lower))")
            target.stop()
        } else { lines.append("–       Driver not installed, the way to GarageBand was not checked") }
        // Quieter speaker cable: silent here (gain 0), but the system output has to accept it.
        if let output = playableSystemOutput() {
            let speakers = try TapEngine(name: "Patchbay Check", uid: "check.speakers",
                                         inputs: [TapInput(id: "a", processes: [object], muted: true, gain: 0)], playInto: output)
            usleep(500000)
            expect(speakers.isRunning, "App can play into the system output")
            speakers.stop()
        }
        // A new cable during a recording continues the same file.
        let long = folder.appendingPathComponent("continued.wav")
        let input = TapInput(id: "a", processes: [object], muted: true)
        let before = try TapEngine(name: "Patchbay Check", uid: "check.source", inputs: [input], recordTo: long)
        usleep(700000)
        let open = before.stop()
        let half = open?.length ?? 0
        let after = try TapEngine(name: "Patchbay Check", uid: "check.source",
                                  inputs: [input, TapInput(id: "b", processes: [object])], recordTo: long, continuing: open)
        usleep(700000)
        let full = after.stop()?.length ?? 0
        expect(half > 0 && full > half, "Recording continues when a cable is added (\(half) → \(full) frames)")
        // Quick off and on: the same device must be available again at once.
        for _ in 0..<5 {
            let again = try TapEngine(name: "Patchbay Check", uid: "check.source",
                                      inputs: [TapInput(id: "a", processes: [object], muted: true)])
            again.stop()
        }
        expect(true, "Switched off and on quickly five times")
        // Core Audio removes devices with a slight delay.
        func left() -> Bool {
            audioObjectList(kAudioHardwarePropertyDevices).contains {
                audioString($0, kAudioDevicePropertyDeviceUID)?.hasPrefix(TapEngine.uidPrefix + "check") == true
            }
        }
        let limit = Date().addingTimeInterval(3)
        while left() && Date() < limit { usleep(50000) }
        expect(!left(), "Devices are removed again")
    }

    private static func readInput(of device: AudioObjectID) throws -> Float {
        final class Box { var peak: Float = 0 }
        let box = Box()
        let queue = DispatchQueue(label: "check")
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, _, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(buffer.mDataByteSize) / 4 { box.peak = max(box.peak, abs(data[i])) }
            }
        }, "Target device not readable")
        try check(AudioDeviceStart(device, proc), "Target device does not start")
        sleep(1)
        AudioDeviceStop(device, proc)
        if let proc { AudioDeviceDestroyIOProcID(device, proc) }
        return queue.sync { box.peak }
    }
}
