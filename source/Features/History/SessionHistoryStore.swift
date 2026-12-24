import Foundation
import Observation

/// One finished session. Only times, kind and why it ended: no input, apps or screen content.
struct SessionRecord: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var start: Date
    var end: Date
    /// Time actually running, user pauses excluded.
    var activeSeconds: Double
    var kind: SessionKind
    var endReason: EndReason
}

/// Local session history: a small JSON file in Application Support, never synced or sent anywhere.
@MainActor
@Observable
final class SessionHistoryStore {
    static let maxRecords = 500

    /// Newest first.
    private(set) var records: [SessionRecord] = []
    @ObservationIgnored private let fileURL: URL?

    /// `fileURL` nil keeps history in memory only (tests).
    init(fileURL: URL? = SessionHistoryStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "Command Jump", directoryHint: .isDirectory)
            .appending(path: "history.json")
    }

    func record(_ record: SessionRecord) {
        // A session that never really ran (start then stop within a second) isn't worth keeping.
        guard record.activeSeconds >= 1 else { return }
        records.insert(record, at: 0)
        if records.count > Self.maxRecords { records.removeLast(records.count - Self.maxRecords) }
        save()
    }

    func clear() {
        records = []
        save()
    }

    /// Active time that fell on the calendar day of `now`. Sessions spanning midnight count
    /// their wall-clock overlap with today, capped at their active time.
    func totalSeconds(on now: Date, calendar: Calendar = .current) -> Double {
        let day = calendar.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 0)
        return records.reduce(0) { total, record in
            let overlapStart = max(record.start, day.start), overlapEnd = min(record.end, day.end)
            guard overlapEnd > overlapStart else { return total }
            return total + min(record.activeSeconds, overlapEnd.timeIntervalSince(overlapStart))
        }
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        records = (try? JSONDecoder().decode([SessionRecord].self, from: data)) ?? []
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
        } catch {
            // History is a convenience; a failed write must not affect the session.
        }
    }
}
