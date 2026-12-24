import AppKit

/// Keeps Command Jump alive in the menu bar: ⌘Q, the app menu's Quit, the Dock's Quit and
/// closing the window only hide it. Only the menu bar panel's Quit (or logout/shutdown) exits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var reallyQuit = false
    /// Set by the menu bar icon (which always exists) so windows can be opened from AppKit.
    static var openMainWindow: (() -> Void)?
    /// Set once at launch, so termination can end the session and release power assertions.
    static var controller: SessionController?

    static func showMainWindow() {
        windowDidAppear()
        openMainWindow?()
    }

    static func quitForReal() {
        reallyQuit = true
        NSApp.terminate(nil)
    }

    /// Show the Dock icon while a window is open.
    static func windowDidAppear() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    /// Hide the Dock icon once only the menu bar item is left.
    static func windowDidDisappear() {
        Task { @MainActor in
            await Task.yield()
            let anyOpen = NSApp.windows.contains { $0.isVisible && !($0 is NSPanel) && $0.canBecomeMain }
            if !anyOpen { NSApp.setActivationPolicy(.accessory) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Logging out, restarting or shutting down must not be blocked.
        Task {
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.willPowerOffNotification) {
                Self.reallyQuit = true
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.reallyQuit { return .terminateNow }
        for window in NSApp.windows where window.isVisible && !(window is NSPanel) {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Release the power assertions and record the session before exiting.
        Self.controller?.stop(.appQuit)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again (Finder, Spotlight, Launchpad, Dock) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.showMainWindow()
        return false
    }
}
