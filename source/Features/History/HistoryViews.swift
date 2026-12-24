import SwiftUI

/// Today's total and the most recent sessions.
struct HistorySection: View {
    @Environment(SessionController.self) private var controller
    var limit = 5

    var body: some View {
        let history = controller.history
        Section {
            LabeledContent("Today") {
                Text(Formatting.duration(history.totalSeconds(on: .now)))
                    .monospacedDigit()
            }
            if history.records.isEmpty {
                Text("Finished sessions appear here.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(history.records.prefix(limit)) { record in
                    HistoryRow(record: record)
                }
            }
        } header: {
            Text("History")
        } footer: {
            if !history.records.isEmpty { ClearHistoryButton() }
        }
    }
}

struct HistoryRow: View {
    let record: SessionRecord

    var body: some View {
        LabeledContent {
            Text(Formatting.duration(record.activeSeconds))
                .monospacedDigit()
        } label: {
            Label {
                Text(record.kind.title)
                Text("\(record.start.formatted(date: .omitted, time: .shortened))–\(record.end.formatted(date: .omitted, time: .shortened)) · \(record.endReason.title)")
            } icon: {
                Image(systemName: record.kind.symbol)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ClearHistoryButton: View {
    @Environment(SessionController.self) private var controller
    // `@State` is a macro in SDK 27 whose plugin ships only with Xcode; the State struct works with swiftc.
    private let confirming = State(initialValue: false)

    var body: some View {
        Button("Clear History…", role: .destructive) { confirming.wrappedValue = true }
            .confirmationDialog("Clear all session history?", isPresented: confirming.projectedValue) {
                Button("Clear History", role: .destructive) { controller.history.clear() }
            } message: {
                Text("This removes every recorded session from this Mac. It can't be undone.")
            }
    }
}
