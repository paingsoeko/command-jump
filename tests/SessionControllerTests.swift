import CoreGraphics
import Foundation
import Testing

@MainActor
@Suite("Session lifecycle")
struct SessionLifecycleTests {
    @Test func startsKeepAwakeByDefaultAndHoldsBothAssertions() {
        let h = Harness()
        #expect(h.controller.start())
        #expect(h.controller.state == .running)
        #expect(h.controller.components == SessionComponents(keepAwake: true, movePointer: false))
        #expect(h.power.isPreventingSystemSleep)
        #expect(h.power.isPreventingDisplaySleep)
    }

    @Test func secondStartIsRefused() {
        let h = Harness()
        #expect(h.controller.start())
        #expect(!h.controller.start())
        h.controller.pause()
        #expect(!h.controller.start())
        #expect(h.controller.state == .paused)
    }

    @Test func stopReleasesAssertionsAndRecordsHistory() {
        let h = Harness()
        h.controller.start()
        h.clock.advance(90)
        h.controller.stop()
        #expect(h.controller.state == .stopped)
        #expect(!h.power.isPreventingSystemSleep && !h.power.isPreventingDisplaySleep)
        #expect(h.mover.cancels >= 1)
        let record = try! #require(h.history.records.first)
        #expect(record.kind == .keepAwake)
        #expect(record.endReason == .userStopped)
        #expect(abs(record.activeSeconds - 90) < 0.01)
        #expect(h.controller.message == nil)
    }

    @Test func stopWhenStoppedDoesNothing() {
        let h = Harness()
        h.controller.stop(.systemSleep)
        #expect(h.history.records.isEmpty)
        #expect(h.controller.message == nil)
    }

    @Test func systemSleepEndsSessionWithReason() {
        let h = Harness()
        h.controller.start()
        h.clock.advance(5)
        h.controller.stop(.systemSleep)
        #expect(h.history.records.first?.endReason == .systemSleep)
        #expect(h.controller.message == "Stopped · mac went to sleep")
    }

    @Test func pauseReleasesPowerAndResumeReacquires() {
        let h = Harness()
        h.controller.start()
        h.controller.pause()
        #expect(h.controller.state == .paused)
        #expect(!h.power.isPreventingSystemSleep)
        h.controller.resume()
        #expect(h.controller.state == .running)
        #expect(h.power.isPreventingSystemSleep)
    }

    @Test func pauseAndResumeAreIgnoredInTheWrongState() {
        let h = Harness()
        h.controller.pause()
        h.controller.resume()
        #expect(h.controller.state == .stopped)
        h.controller.start()
        h.controller.resume()
        #expect(h.controller.state == .running)
    }

    @Test func movePointerAloneNeedsAccessibility() {
        let h = Harness()
        h.permissions.isAccessibilityTrusted = false
        #expect(!h.controller.start(keepAwake: false, movePointer: true))
        #expect(h.permissions.requests == 1)
        #expect(h.controller.state == .stopped)
        #expect(h.controller.message != nil)
    }

    @Test func noModesIsRefused() {
        let h = Harness()
        #expect(!h.controller.start(keepAwake: false, movePointer: false))
        #expect(h.controller.state == .stopped)
    }
}

@MainActor
@Suite("Run timer")
struct RunTimerTests {
    @Test func timerFinishesAndRecordsReason() async {
        let h = Harness()
        h.controller.start(limitMinutes: 1)
        #expect(h.controller.remainingSeconds == 60)
        #expect(h.controller.endsAt != nil)
        h.clock.advance(61)
        await h.controller.tick()
        #expect(h.controller.state == .stopped)
        #expect(h.history.records.first?.endReason == .timerFinished)
    }

    @Test func pausedTimeDoesNotCount() async {
        let h = Harness()
        h.controller.start(limitMinutes: 10)
        h.clock.advance(60)
        h.controller.pause()
        #expect(h.controller.remainingSeconds == 540)
        #expect(h.controller.endsAt == nil)
        h.clock.advance(3600)
        h.controller.resume()
        await h.controller.tick()
        #expect(h.controller.state == .running)
        #expect(h.controller.remainingSeconds == 540)
        h.clock.advance(30)
        h.controller.stop()
        #expect(abs(h.history.records[0].activeSeconds - 90) < 0.01)
    }

    @Test func limitIsClampedToADay() {
        let h = Harness()
        h.controller.start(limitMinutes: 100_000)
        #expect(h.controller.limitMinutes == 1440)
    }

    @Test func changingStopAfterAppliesToTheRunningSession() {
        let h = Harness()
        h.controller.start()
        #expect(h.controller.remainingSeconds == nil)
        h.settings.runLimitMinutes = 15
        #expect(h.controller.remainingSeconds == 900)
    }

    @Test func keepAwakeWithoutLimitNeedsNoTicks() {
        let h = Harness()
        h.controller.start()
        #expect(h.controller.nextTickDelay() == nil)
    }

    @Test func keepAwakeWithLimitWakesWhenTheMinuteChanges() {
        let h = Harness()
        h.controller.start(limitMinutes: 2)
        h.clock.advance(30)
        _ = h.controller.nextTickDelay()   // remaining not refreshed yet: still 120
        #expect(h.controller.nextTickDelay() == .seconds(60))
    }

    @Test func movementTicksEverySecond() {
        let h = Harness()
        h.controller.start(movePointer: true)
        #expect(h.controller.nextTickDelay() == .seconds(1))
        h.controller.pause()
        #expect(h.controller.nextTickDelay() == nil)
    }
}

@MainActor
@Suite("Pointer movement")
struct MovementTests {
    @Test func movesOnlyAfterTheInterval() async {
        let h = Harness()
        h.settings.interval = 10
        h.controller.start(keepAwake: false, movePointer: true)
        await h.controller.tick()
        #expect(h.mover.moves == 0)
        #expect(h.controller.secondsUntilMove == 10)
        h.clock.advance(10)
        await h.controller.tick()
        #expect(h.mover.moves == 1)
    }

    @Test func activityHoldsMovementAndRestartsTheInterval() async {
        let h = Harness()
        h.settings.interval = 5
        h.controller.start(keepAwake: false, movePointer: true)
        await h.controller.tick()
        h.activity.reasons = [.keyboard]
        h.clock.advance(5)
        await h.controller.tick()
        #expect(h.mover.moves == 0)
        #expect(h.controller.holdReasons == [.keyboard])
        #expect(h.controller.isMovementWaiting)
        h.activity.reasons = []
        await h.controller.tick()
        #expect(h.mover.moves == 0)
        #expect(h.controller.secondsUntilMove == 5)
    }

    @Test func cameraSettingIsPassedToDetection() async {
        let h = Harness()
        h.settings.pauseForCamera = false
        h.controller.start(movePointer: true)
        await h.controller.tick()
        #expect(h.activity.askedCamera == false)
    }

    @Test func screenLockHoldsMovementButKeepsSession() async {
        let h = Harness()
        h.controller.start(movePointer: true)
        h.activity.isScreenLocked = true
        h.clock.advance(60)
        await h.controller.tick()
        #expect(h.controller.state == .running)
        #expect(h.controller.holdReasons == [.screenLocked])
        #expect(h.mover.moves == 0)
        #expect(h.power.isPreventingSystemSleep)
    }

    @Test func lostAccessibilityHoldsWhenKeepingAwakeAndStopsOtherwise() async {
        let both = Harness()
        both.controller.start(movePointer: true)
        both.permissions.isAccessibilityTrusted = false
        await both.controller.tick()
        #expect(both.controller.state == .running)
        #expect(both.controller.holdReasons == [.accessibility])

        let alone = Harness()
        alone.controller.start(keepAwake: false, movePointer: true)
        alone.permissions.isAccessibilityTrusted = false
        await alone.controller.tick()
        #expect(alone.controller.state == .stopped)
        #expect(alone.history.records.isEmpty || alone.history.records[0].endReason == .accessibilityRevoked)
    }

    @Test func movementSettingChangeCancelsGlide() async {
        let h = Harness()
        h.controller.start(movePointer: true)
        let before = h.mover.cancels
        h.settings.style = .circle
        #expect(h.mover.cancels == before + 1)
    }
}

@MainActor
@Suite("Modes")
struct ModeTests {
    @Test func startKeepAwakeAddsToAMovementSession() {
        let h = Harness()
        h.controller.start(keepAwake: false, movePointer: true)
        #expect(!h.power.isPreventingSystemSleep)
        #expect(h.controller.startKeepAwake())
        #expect(h.controller.components == SessionComponents(keepAwake: true, movePointer: true))
        #expect(h.power.isPreventingSystemSleep)
    }

    @Test func startKeepAwakeResumesAPausedSession() {
        let h = Harness()
        h.controller.start()
        h.controller.pause()
        h.controller.startKeepAwake()
        #expect(h.controller.state == .running)
    }

    @Test func stopKeepAwakeLeavesMovementRunning() {
        let h = Harness()
        h.controller.start(movePointer: true)
        h.controller.stopKeepAwake()
        #expect(h.controller.state == .running)
        #expect(h.controller.components == SessionComponents(keepAwake: false, movePointer: true))
        #expect(!h.power.isPreventingSystemSleep)
    }

    @Test func stopKeepAwakeEndsAKeepAwakeOnlySession() {
        let h = Harness()
        h.controller.start()
        h.clock.advance(5)
        h.controller.stopKeepAwake()
        #expect(h.controller.state == .stopped)
    }

    @Test func historyKindCoversEveryModeUsed() {
        let h = Harness()
        h.controller.start()
        h.controller.setMovePointer(true)
        h.controller.setMovePointer(false)
        h.clock.advance(5)
        h.controller.stop()
        #expect(h.history.records[0].kind == .keepAwakeAndMovement)
    }

    @Test func toggleChangesDefaultAndLiveSession() {
        let h = Harness()
        h.controller.start()
        h.controller.setMovePointer(true)
        #expect(h.settings.movePointerEnabled)
        #expect(h.controller.components.movePointer)
    }

    @Test func displaySleepSettingUpdatesHeldAssertions() {
        let h = Harness()
        h.controller.start()
        h.settings.preventDisplaySleep = false
        #expect(h.power.isPreventingSystemSleep)
        #expect(!h.power.isPreventingDisplaySleep)
        h.controller.pause()
        h.settings.preventDisplaySleep = true
        #expect(!h.power.isPreventingDisplaySleep)   // paused: nothing held
    }
}

@MainActor
@Suite("Motion paths")
struct MotionPathTests {
    let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900).insetBy(dx: 6, dy: 6)

    @Test(arguments: [CGPoint(x: 6, y: 6), CGPoint(x: 720, y: 450), CGPoint(x: 1434, y: 894)])
    func randomPathsStayOnScreen(start: CGPoint) {
        for _ in 0..<200 {
            let steps = HumanMotion.path(from: start, distance: 400, in: bounds)
            #expect(steps.allSatisfy { bounds.contains($0.point) || bounds.maxX == $0.point.x || bounds.maxY == $0.point.y })
        }
    }

    @Test func circleReturnsToStart() {
        let start = CGPoint(x: 10, y: 10)
        let steps = HumanMotion.circle(from: start, radius: 8, in: bounds)
        #expect(steps.last?.point == start)
    }

    @Test func glideEndsExactlyOnTarget() {
        let steps = HumanMotion.glide(from: .init(x: 100, y: 100), to: .init(x: 104, y: 100))
        #expect(steps.last?.point == CGPoint(x: 104, y: 100))
        #expect(HumanMotion.glide(from: .zero, to: .zero).isEmpty)
    }
}
