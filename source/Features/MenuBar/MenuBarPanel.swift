import SwiftUI

/// The menu bar icon, with the run timer's remaining minutes next to it.
/// It lives as long as the app, so it hands the delegate a way to open the window.
struct MenuBarLabel: View {
    @Environment(SessionController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: controller.menuBarSymbol)
            if controller.settings.showTimeInMenuBar, let remaining = controller.remainingSeconds {
                Text(Formatting.shortRemaining(remaining))
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(controller.accessibilityStatus)
        .onAppear {
            let open = openWindow
            AppDelegate.openMainWindow = { open(id: "main") }
        }
    }
}

/// The panel that opens from the menu bar icon: status, controls and modes, without scrolling.
struct MenuBarPanel: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SessionStatusHeader()
            HoldBadges()
            SessionControls()
            Divider()
            ModeToggles()
            RunLimitPicker()
            Divider()
            HStack(spacing: 8) {
                Button("Open Window", systemImage: "macwindow") {
                    AppDelegate.windowDidAppear()
                    openWindow(id: "main")
                }
                .help("Open Window")
                Button("Settings", systemImage: "gearshape") {
                    AppDelegate.windowDidAppear()
                    openSettings()
                }
                .keyboardShortcut(",")
                .help("Settings")
                Spacer()
                Button("Quit", systemImage: "power") {
                    AppDelegate.quitForReal()
                }
                .keyboardShortcut("q")
                .help("Quit Command Jump")
                .accessibilityLabel("Quit Command Jump")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
        }
        .padding(16)
        .frame(width: 320)
    }
}
