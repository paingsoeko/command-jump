import Foundation
import Testing

@MainActor
@Suite("Settings persistence")
struct SettingsTests {
    @Test func freshInstallDefaultsToKeepAwakeOnly() {
        let settings = SessionSettings(defaults: Harness.freshDefaults())
        #expect(settings.keepAwakeEnabled)
        #expect(!settings.movePointerEnabled)
        #expect(settings.preventSystemSleep && settings.preventDisplaySleep)
        #expect(settings.interval == 10 && settings.range == 4 && settings.resumeDelay == 5)
    }

    @Test func valuesSurviveARestart() {
        let defaults = Harness.freshDefaults()
        let first = SessionSettings(defaults: defaults)
        first.interval = 42
        first.style = .random
        first.range = 17
        first.runLimitMinutes = 60
        first.pauseForMicrophone = false
        first.preventDisplaySleep = false
        first.movePointerEnabled = true
        let second = SessionSettings(defaults: defaults)
        #expect(second.interval == 42)
        #expect(second.style == .random)
        #expect(second.range == 17)
        #expect(second.runLimitMinutes == 60)
        #expect(!second.pauseForMicrophone)
        #expect(!second.preventDisplaySleep)
        #expect(second.movePointerEnabled)
    }

    @Test func outOfRangeValuesAreClampedOnLoad() {
        let defaults = Harness.freshDefaults()
        defaults.set(999.0, forKey: SessionSettings.Key.interval)
        defaults.set(-5.0, forKey: SessionSettings.Key.range)
        defaults.set(500, forKey: SessionSettings.Key.resumeDelay)
        defaults.set(37, forKey: SessionSettings.Key.runLimit)
        defaults.set(99, forKey: SessionSettings.Key.style)
        defaults.set(false, forKey: SessionSettings.Key.preventSystemSleep)
        defaults.set(false, forKey: SessionSettings.Key.preventDisplaySleep)
        defaults.set(false, forKey: SessionSettings.Key.keepAwake)
        defaults.set(false, forKey: SessionSettings.Key.movePointer)
        let settings = SessionSettings(defaults: defaults)
        #expect(settings.interval == 10)
        #expect(settings.range == 1)
        #expect(settings.resumeDelay == 60)
        #expect(settings.runLimitMinutes == 0)
        #expect(settings.style == .horizontal)
        #expect(settings.preventSystemSleep)
        #expect(settings.keepAwakeEnabled)
    }

    @Test func upgradeFrom3xKeepsMovementOn() {
        let defaults = Harness.freshDefaults()
        defaults.set(30.0, forKey: SessionSettings.Key.interval)
        let settings = SessionSettings(defaults: defaults)
        #expect(settings.movePointerEnabled)
        #expect(settings.keepAwakeEnabled)
        #expect(settings.interval == 30)
    }

    @Test func laterChangeOnFreshInstallIsNotTakenForAnUpgrade() {
        let defaults = Harness.freshDefaults()
        let first = SessionSettings(defaults: defaults)
        first.interval = 20
        #expect(!SessionSettings(defaults: defaults).movePointerEnabled)
    }

    @Test func resetRestoresDefaultsAndNotifies() {
        let defaults = Harness.freshDefaults()
        defaults.set(30.0, forKey: SessionSettings.Key.interval)
        let settings = SessionSettings(defaults: defaults)
        var changes: [SessionSettings.Change] = []
        settings.onChange = { changes.append($0) }
        settings.range = 50
        settings.resetToDefaults()
        #expect(settings.interval == 10)
        #expect(settings.range == 4)
        #expect(!settings.movePointerEnabled)
        #expect(changes.contains(.power) && changes.contains(.runLimit))
        #expect(!SessionSettings(defaults: defaults).movePointerEnabled)
    }
}

@MainActor
@Suite("Session history")
struct HistoryTests {
    func record(start: Date, seconds: Double, kind: SessionKind = .keepAwake) -> SessionRecord {
        SessionRecord(start: start, end: start.addingTimeInterval(seconds), activeSeconds: seconds,
                      kind: kind, endReason: .userStopped)
    }

    @Test func persistsToFileAndClears() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "cj-\(UUID().uuidString)/history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SessionHistoryStore(fileURL: url)
        store.record(record(start: .now, seconds: 60, kind: .movement))
        let reloaded = SessionHistoryStore(fileURL: url)
        #expect(reloaded.records.count == 1)
        #expect(reloaded.records[0].kind == .movement)
        reloaded.clear()
        #expect(SessionHistoryStore(fileURL: url).records.isEmpty)
    }

    @Test func ignoresSubSecondSessionsAndCapsSize() {
        let store = SessionHistoryStore(fileURL: nil)
        store.record(record(start: .now, seconds: 0.2))
        #expect(store.records.isEmpty)
        for i in 0..<(SessionHistoryStore.maxRecords + 10) {
            store.record(record(start: Date(timeIntervalSince1970: Double(i) * 100), seconds: 10))
        }
        #expect(store.records.count == SessionHistoryStore.maxRecords)
        #expect(store.records[0].start == Date(timeIntervalSince1970: Double(SessionHistoryStore.maxRecords + 9) * 100))
    }

    @Test func todayTotalCountsOnlyTodaysPart() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        let store = SessionHistoryStore(fileURL: nil)
        store.record(record(start: noon.addingTimeInterval(-13 * 3600), seconds: 2 * 3600))   // 23:00–01:00
        store.record(record(start: noon, seconds: 1800))
        store.record(record(start: noon.addingTimeInterval(-2 * 86400), seconds: 3600))       // two days ago
        #expect(store.totalSeconds(on: noon, calendar: calendar) == 3600 + 1800)
    }
}

@MainActor
@Suite("Power management (real IOKit)")
struct PowerManagementTests {
    @Test func acquiresAndReleasesIndependently() {
        let power = PowerManagementService()
        power.update(preventSystemSleep: true, preventDisplaySleep: false)
        #expect(power.isPreventingSystemSleep && !power.isPreventingDisplaySleep)
        power.update(preventSystemSleep: false, preventDisplaySleep: true)
        #expect(!power.isPreventingSystemSleep && power.isPreventingDisplaySleep)
        power.update(preventSystemSleep: true, preventDisplaySleep: true)
        power.update(preventSystemSleep: true, preventDisplaySleep: true)   // idempotent
        power.releaseAll()
        #expect(!power.isPreventingSystemSleep && !power.isPreventingDisplaySleep)
    }
}
