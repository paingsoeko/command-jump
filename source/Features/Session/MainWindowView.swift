import SwiftUI

/// The main window: the session up top, today's history below. Preferences live in Settings (⌘,).
struct MainWindowView: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        Form {
            Section {
                SessionStatusHeader()
                HoldBadges()
                SessionControls(isDefaultAction: true)
            }
            Section("Modes") {
                ModeToggles()
                RunLimitPicker()
            }
            HistorySection(limit: 5)
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")
            }
        }
    }
}
