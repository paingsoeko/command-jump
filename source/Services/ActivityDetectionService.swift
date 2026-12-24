import AppKit
import CoreAudio
import CoreMediaIO

@MainActor
protocol ActivityDetecting: AnyObject {
    /// What is in use right now. Camera and microphone are checked only when asked for.
    func reasonsInUse(resumeDelay: Double, camera: Bool, microphone: Bool,
                      ignoringSyntheticMoveAt lastSyntheticMove: ContinuousClock.Instant?) async -> [PauseReason]
    var isScreenLocked: Bool { get }
}

/// Polled only while pointer movement is on (once a second, from the session loop).
@MainActor
final class ActivityDetectionService: ActivityDetecting {
    func reasonsInUse(resumeDelay: Double, camera: Bool, microphone: Bool,
                      ignoringSyntheticMoveAt lastSyntheticMove: ContinuousClock.Instant?) async -> [PauseReason] {
        // CoreMediaIO/CoreAudio queries can take a moment, so they run off the main thread.
        let media = await Self.mediaInUse(camera: camera, microphone: microphone)
        var reasons: [PauseReason] = []
        if InputMonitor.secondsSinceMouse(ignoringSyntheticMoveAt: lastSyntheticMove) < resumeDelay { reasons.append(.mouse) }
        if InputMonitor.secondsSinceKeyboard() < resumeDelay { reasons.append(.keyboard) }
        if media.camera { reasons.append(.camera) }
        if media.microphone { reasons.append(.microphone) }
        return reasons
    }

    var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool == true
    }

    @concurrent
    nonisolated private static func mediaInUse(camera: Bool, microphone: Bool) async -> (camera: Bool, microphone: Bool) {
        (camera && InputMonitor.isCameraInUse(), microphone && InputMonitor.isMicrophoneInUse())
    }
}

/// Read-only checks for whether someone is using the Mac's inputs.
/// None of these need Camera or Microphone permission: they only ask the system
/// whether *any* app is capturing, never read audio or video.
enum InputMonitor {

    // MARK: Mouse & keyboard

    static func secondsSinceKeyboard() -> Double {
        secondsSince([.keyDown, .flagsChanged])
    }

    /// Seconds since the user last touched the mouse or trackpad.
    /// `lastSyntheticMove` is when Command Jump itself last moved the pointer, so its own
    /// moves don't count as user activity.
    static func secondsSinceMouse(ignoringSyntheticMoveAt lastSyntheticMove: ContinuousClock.Instant?) -> Double {
        if NSEvent.pressedMouseButtons != 0 { return 0 }
        let clicksAndScrolls = secondsSince([.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                             .leftMouseDragged, .rightMouseDragged, .scrollWheel])
        var moved = secondsSince([.mouseMoved])
        if let lastSyntheticMove {
            let sinceOurMove = lastSyntheticMove.duration(to: .now).seconds
            // The latest mouse-move event is ours (or older): the user hasn't moved since.
            if moved >= sinceOurMove - 0.25 { moved = .infinity }
        }
        return min(clicksAndScrolls, moved)
    }

    private static func secondsSince(_ types: [CGEventType]) -> Double {
        types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    // MARK: Camera (CoreMediaIO)

    /// True if any app is capturing from any camera (built-in, external, Continuity Camera).
    static func isCameraInUse() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == noErr else { return false }

        address.mSelector = CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
        return devices.contains { device in
            var running: UInt32 = 0
            var dataUsed: UInt32 = 0
            let status = CMIOObjectGetPropertyData(device, &address, 0, nil,
                                                   UInt32(MemoryLayout<UInt32>.size), &dataUsed, &running)
            return status == noErr && running != 0
        }
    }

    static func cameraCount() -> Int {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == noErr else { return -1 }
        return Int(size) / MemoryLayout<CMIOObjectID>.size
    }

    // MARK: Microphone (CoreAudio process objects)

    /// True if any app is recording audio input. Checks each audio *process*, not each device,
    /// so music playing through a headset doesn't count as the mic being in use.
    static func isMicrophoneInUse() -> Bool {
        audioProcesses().contains { process in
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &running) == noErr && running != 0
        }
    }

    static func audioProcesses() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes
    }
}
