import AppKit
import ApplicationServices

@MainActor
protocol PermissionChecking: AnyObject {
    /// Accessibility is needed only to post pointer events (Move Pointer).
    var isAccessibilityTrusted: Bool { get }
    /// Shows the system prompt that points the user to Privacy & Security › Accessibility.
    func requestAccessibility()
}

@MainActor
final class PermissionService: PermissionChecking {
    static let accessibilitySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt (a C global Swift 6 rejects).
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}
