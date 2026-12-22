import AppKit
import CoreAudio

/// Text in the language of the system; German lives in Resources/de.lproj.
func L(_ key: String.LocalizationValue) -> String { String(localized: key) }

struct AudioError: LocalizedError {
    let step: String
    let status: OSStatus
    var errorDescription: String? { L("\(step) (error \(Int(status)))") }
}

func check(_ status: OSStatus, _ step: String) throws {
    if status != noErr { throw AudioError(step: step, status: status) }
}

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector,
                               mScope: kAudioObjectPropertyScopeGlobal,
                               mElement: kAudioObjectPropertyElementMain)
}

func audioValue<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T {
    var addr = address(selector)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
    }
    return status == noErr ? value : initial
}

func audioObjectList(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var addr = address(selector)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &list) == noErr else { return [] }
    return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
}

func audioString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
    }
    return status == noErr ? value?.takeRetainedValue() as String? : nil
}

func setTapDescription(_ tap: AudioObjectID, _ description: CATapDescription) -> OSStatus {
    var addr = address(kAudioTapPropertyDescription)
    var ref = Unmanaged.passUnretained(description)
    return AudioObjectSetPropertyData(tap, &addr, 0, nil,
                                      UInt32(MemoryLayout<Unmanaged<CATapDescription>>.size), &ref)
}

/// Audio processes and the visible app they belong to. Browsers play audio through
/// helper processes, so comparing process IDs is not enough.
enum AudioProcesses {
    struct Entry { let object: AudioObjectID; let playing: Bool }

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsible: ResponsibleFn? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibleFn.self)
    }()

    static func byApp(_ apps: [NSRunningApplication]) -> [String: [Entry]] {
        var byPid: [pid_t: String] = [:]
        for app in apps { if let id = app.bundleIdentifier { byPid[app.processIdentifier] = id } }
        var result: [String: [Entry]] = [:]
        for object in audioObjectList(kAudioHardwarePropertyProcessObjectList) {
            let pid: pid_t = audioValue(object, kAudioProcessPropertyPID, -1)
            guard pid > 0, let owner = owner(of: pid, byPid: byPid, apps: apps) else { continue }
            let playing: UInt32 = audioValue(object, kAudioProcessPropertyIsRunningOutput, 0)
            result[owner, default: []].append(Entry(object: object, playing: playing != 0))
        }
        return result
    }

    private static func owner(of pid: pid_t, byPid: [pid_t: String], apps: [NSRunningApplication]) -> String? {
        if let id = byPid[pid] { return id }
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(cString: buffer)
            if let app = apps.first(where: { $0.bundleURL.map { path.hasPrefix($0.path + "/") } ?? false }) {
                return app.bundleIdentifier
            }
        }
        if let parent = responsible?(pid) { return byPid[parent] }
        return nil
    }
}

func audioDevice(withUID uid: String) -> AudioObjectID? {
    audioObjectList(kAudioHardwarePropertyDevices).first { audioString($0, kAudioDevicePropertyDeviceUID) == uid }
}

/// Zero-based channels a device uses for left and right. Interfaces with many outputs can move them.
func stereoChannels(ofDevice uid: String) -> (Int, Int) {
    guard let device = audioDevice(withUID: uid) else { return (0, 1) }
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelsForStereo,
                                          mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
    var pair: [UInt32] = [1, 2]
    var size = UInt32(8)
    guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &pair) == noErr, pair[0] > 0, pair[1] > 0 else { return (0, 1) }
    return (Int(pair[0]) - 1, Int(pair[1]) - 1)
}

/// The system output, if the app can play into it itself. Multi-output devices cannot be nested.
func playableSystemOutput() -> String? {
    let device: AudioObjectID = audioValue(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, 0)
    let transport: UInt32 = audioValue(device, kAudioDevicePropertyTransportType, 0)
    guard device != 0, transport != kAudioDeviceTransportTypeAggregate else { return nil }
    return audioString(device, kAudioDevicePropertyDeviceUID)
}
