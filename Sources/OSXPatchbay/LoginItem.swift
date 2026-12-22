import ServiceManagement

/// Launch at login through the macOS login items.
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns a message if something is left to do.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            if SMAppService.mainApp.status != .requiresApproval {
                return L("Launch at login not changed: \(error.localizedDescription)")
            }
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return L("Please allow OSX Patchbay in Login Items.")
        }
        return nil
    }
}
