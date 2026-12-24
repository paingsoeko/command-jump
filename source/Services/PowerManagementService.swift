import Foundation
import IOKit.pwr_mgt

/// Holds IOKit power assertions that stop the Mac from idling to sleep.
@MainActor
protocol PowerAsserting: AnyObject {
    /// Holds exactly the assertions asked for, creating or releasing as needed.
    func update(preventSystemSleep: Bool, preventDisplaySleep: Bool)
    func releaseAll()
    var isPreventingSystemSleep: Bool { get }
    var isPreventingDisplaySleep: Bool { get }
}

/// Keep Awake via `IOPMAssertionCreateWithName`. The assertions belong to this process, so
/// macOS also drops them if the app exits or crashes; `releaseAll()` is the normal path.
/// Check them with `pmset -g assertions` (listed under "Command Jump").
@MainActor
final class PowerManagementService: PowerAsserting {
    // The CFSTR macros kIOPMAssertPreventUserIdle*Sleep aren't imported into Swift.
    private static let systemType = "PreventUserIdleSystemSleep"
    private static let displayType = "PreventUserIdleDisplaySleep"

    private var systemID: IOPMAssertionID?
    private var displayID: IOPMAssertionID?

    var isPreventingSystemSleep: Bool { systemID != nil }
    var isPreventingDisplaySleep: Bool { displayID != nil }

    func update(preventSystemSleep: Bool, preventDisplaySleep: Bool) {
        set(&systemID, on: preventSystemSleep, type: Self.systemType, reason: "Command Jump Keep Awake: preventing idle sleep")
        set(&displayID, on: preventDisplaySleep, type: Self.displayType, reason: "Command Jump Keep Awake: keeping the display on")
    }

    func releaseAll() {
        update(preventSystemSleep: false, preventDisplaySleep: false)
    }

    private func set(_ id: inout IOPMAssertionID?, on: Bool, type: String, reason: String) {
        if on, id == nil {
            var newID = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     reason as CFString, &newID)
            if result == kIOReturnSuccess { id = newID }
        } else if !on, let current = id {
            IOPMAssertionRelease(current)
            id = nil
        }
    }
}
