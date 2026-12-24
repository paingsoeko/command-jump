import AppIntents
import SwiftUI

@main
struct CommandJumpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // The App value lives for the whole process, so a plain constant holds the single controller.
    private let controller: SessionController

    init() {
        let controller = SessionController.live()
        self.controller = controller
        AppDelegate.controller = controller
        AppDependencyManager.shared.add(dependency: controller)
    }

    var body: some Scene {
        Window("Command Jump", id: "main") {
            MainWindowView()
                .environment(controller)
                .frame(minWidth: 400, idealWidth: 420, minHeight: 360, idealHeight: 520)
                .onAppear { AppDelegate.windowDidAppear() }
                .onDisappear { AppDelegate.windowDidDisappear() }
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.presented)

        Settings {
            PreferencesView()
                .environment(controller)
                .onAppear { AppDelegate.windowDidAppear() }
                .onDisappear { AppDelegate.windowDidDisappear() }
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(controller)
        } label: {
            MenuBarLabel()
                .environment(controller)
        }
        .menuBarExtraStyle(.window)
    }
}
