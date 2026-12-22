import ServiceManagement

/// Launch at login. macOS keeps the state, so the app never stores its own copy.
enum LoginItemState { case off, on, needsApproval }

@MainActor
enum LoginItem {
    static func state() -> LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    static func set(_ isOn: Bool) throws {
        if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    static func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
