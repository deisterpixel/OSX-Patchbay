import CoreAudio
import Foundation

/// The bundled virtual audio driver. GarageBand, Logic and others may only read real
/// inputs, not tapped app audio. So Patchbay plays the audio into one of these devices.
enum Driver {
    static let installed = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/OSX Patchbay.driver")
    static let bundled = Bundle.main.resourceURL?.appendingPathComponent("OSX Patchbay.driver")

    struct Slot: Equatable { let uid: String; let name: String }
    private static let garageBand = Slot(uid: "OSXPatchbay:GarageBand", name: "Patchbay – GarageBand")
    private static let logic = Slot(uid: "OSXPatchbay:Logic", name: "Patchbay – Logic Pro")
    private static let others = [Slot(uid: "OSXPatchbay:1", name: "Patchbay 1"), Slot(uid: "OSXPatchbay:2", name: "Patchbay 2")]

    /// Assigns a device to each target app. Two spare devices serve other apps.
    static func slots(for targets: [String]) -> [String: Slot] {
        var result: [String: Slot] = [:]
        var free = others[...]
        for target in targets {
            if target.hasPrefix("com.apple.garageband") { result[target] = garageBand }
            else if target.hasPrefix("com.apple.logic") { result[target] = logic }
            else { result[target] = free.popFirst() }
        }
        return result
    }

    static func availableUIDs() -> Set<String> {
        Set(audioObjectList(kAudioHardwarePropertyDevices)
            .compactMap { audioString($0, kAudioDevicePropertyDeviceUID) }
            .filter { $0.hasPrefix("OSXPatchbay:") })
    }

    /// Asks for the admin password in the system dialog, copies the driver and
    /// restarts the audio service. Returns an error message or nil.
    static func install(done: @escaping (String?) -> Void) {
        guard let source = bundled, FileManager.default.fileExists(atPath: source.path) else {
            done(L("The driver is missing from the app. Please rebuild it.")); return
        }
        let shell = "set -e; D='\(installed.path)'; rm -rf \\\"$D\\\"; cp -R \" & quoted form of item 1 of argv & \" \\\"$D\\\"; "
            + "chown -R root:wheel \\\"$D\\\"; chmod -R go-w \\\"$D\\\"; killall coreaudiod"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "on run argv", "-e",
            "do shell script \"\(shell)\" with prompt \"\(L("OSX Patchbay wants to install its audio driver."))\" with administrator privileges",
            "-e", "end run", source.path]
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { process in
            let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let message: String?
            if process.terminationStatus == 0 { message = nil }
            else if text.contains("-128") { message = L("Installation cancelled.") }
            else { message = L("Installation failed: \(text)") }
            DispatchQueue.main.async { done(message) }
        }
        do { try process.run() } catch { done(error.localizedDescription) }
    }
}
