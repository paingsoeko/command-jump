import ServiceManagement

/// Launch at login through `SMAppService.mainApp` (no helper app, nothing installed elsewhere).
/// Off unless the user turns it on in Settings › General.
@MainActor
enum LoginItemService {
    enum Status: Equatable {
        case enabled, disabled, requiresApproval, unavailable

        var guidance: String? {
            switch self {
            case .enabled, .disabled: nil
            case .requiresApproval: "Allow Command Jump in System Settings › General › Login Items & Extensions."
            case .unavailable: "Move Command Jump to the Applications folder to launch it at login."
            }
        }
    }

    static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .unavailable
        case .notRegistered: .disabled
        @unknown default: .disabled
        }
    }

    /// Returns an error message, or nil on success.
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
