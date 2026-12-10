// Browse the bounded record in Settings. Current-run diagnostics remain separately accessible.
import SwiftUI

/// The Activity tab: the saved entries by period and kind, a page at a time, each with its renewal evidence, and
/// this run's diagnostic messages.
struct ActivityView: View {
    @SwiftUI.Environment(\.viewClock) private var clock
    @ObservedObject var model: SetupModel
    @ObservedObject var store: ActivityStore

    @State private var scope = Scope()
    @State private var result: PageResult?
    @State private var reload = 0
    @State private var confirmClear = false
    @State private var clearing = false
    @State private var showDiagnostics = false

    private enum Range: String, CaseIterable, Identifiable {
        case day = "24 Hours"
        case week = "7 Days"
        case month = "30 Days"

        var id: Self { self }

        var duration: TimeInterval {
            switch self {
            case .day: return 86400
            case .week: return 7 * 86400
            case .month: return ActivityDatabase.retention
            }
        }
    }

    private struct Scope: Equatable {
        var range = Range.week
        var filter = ActivityFilter.all
        var pageIndex = 0
    }

    private struct PageResult {
        let scope: Scope
        let page: ActivityPage?
    }

    private struct Load: Equatable {
        let scope: Scope
        let revision: Int
        let reload: Int
        let visible: Bool
    }

    var body: some View {
        let load = Load(scope: scope, revision: store.revision, reload: reload, visible: model.tab == "activity" && !showDiagnostics)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Connection Activity").textRole(.sectionHeading)
                Spacer()
                Button(showDiagnostics ? "Back to Activity" : "Recent Diagnostic Messages") {
                    showDiagnostics.toggle()
                }.action(.borderless)
            }
            if showDiagnostics {
                diagnostics
            } else {
                activity
            }
        }
        .task(id: load) { await read(load) }
        .alert("Clear saved activity?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Activity", role: .destructive) { Task { await clear() } }
        } message: {
            Text("This removes saved problems, recoveries and renewals for this Mac. Your connection and account stay as they are.")
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 10) {
            filters
            if let result, result.scope == scope {
                if let page = result.page {
                    history(page)
                } else {
                    Text("Saved activity couldn’t be opened. Check available disk space and try again.")
                        .textRole(.sentence)
                    Button("Try Again") { reload += 1 }.action()
                    Spacer(minLength: 0)
                }
            } else {
                ProgressView("Reading activity…").inlineControl()
                Spacer(minLength: 0)
            }
            // Clear Activity's failure is feedback with its lifetime. It stands in the closing line, which also says so
            // when this run could not save some activity, so no room waits empty above the list.
            FeedbackSentence(feedback: model.feedback[.activity],
                             resting: store.writeFailed ? "Some activity could not be saved during this app run."
                                 : "On this Mac · Up to \(ActivityDatabase.retentionDays) days or \(ActivityDatabase.limit.formatted()) entries",
                             role: .note, tint: Palette.attention)
                .foregroundStyle(store.writeFailed ? AnyShapeStyle(Palette.attention) : AnyShapeStyle(.secondary))
        }
    }

    private var filters: some View {
        HStack {
            Picker("Period", selection: Binding(get: { scope.range }, set: {
                scope = Scope(range: $0, filter: scope.filter)
            })) {
                ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
            }
            Spacer()
            Picker("Events", selection: Binding(get: { scope.filter }, set: {
                scope = Scope(range: scope.range, filter: $0)
            })) {
                ForEach(ActivityFilter.allCases) { Text($0.rawValue).tag($0) }
            }
        }
    }

    private func history(_ page: ActivityPage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ConnectionCountsRow(counts: page.connectionCounts)
            if page.entries.isEmpty {
                Text("No matching activity in this period.")
                    .textRole(.sentence)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                // The record's one scrolling list, in its frame. A new page starts at its top.
                FramedList(rows: page.entries, topRequest: scope.pageIndex) { row($0) }
            }
            HStack {
                Button("Clear Activity…") { confirmClear = true }.action()
                    .disabled(page.oldest == nil || clearing)
                Spacer()
                Button("Newer") { scope.pageIndex -= 1 }.action().disabled(scope.pageIndex == 0)
                Button("Older") { scope.pageIndex += 1 }.action()
                    .disabled((scope.pageIndex + 1) * ActivityStore.pageSize >= page.count(scope.filter))
            }
            if let oldest = page.oldest {
                HStack {
                    Text("Oldest saved event: \(ReadingFormat.time(oldest, relativeTo: clock.now, includeDate: true))")
                    Spacer()
                    if !page.entries.isEmpty {
                        let first = scope.pageIndex * ActivityStore.pageSize + 1
                        let last = first + page.entries.count - 1
                        let total = page.count(scope.filter)
                        Text("\(first)–\(last) of \(total)")
                            .accessibilityLabel("Showing events \(first) through \(last) of \(total)")
                    }
                }.textRole(.note).foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ event: ActivityEntry) -> some View {
        let now = clock.now
        let timestamp = event.completedAt ?? event.startedAt
        let start = ReadingFormat.time(event.startedAt, relativeTo: now, seconds: true)
        let detail = event.completedAt == nil ? event.result : "\(event.result) · Started \(start)"
        return VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.title).textRole(.itemTitle)
                    Spacer(minLength: 8)
                    Text(ReadingFormat.time(timestamp, relativeTo: now, seconds: true, includeDate: true))
                        .textRole(.liveNote).foregroundStyle(.secondary)
                }
                Text(detail).textRole(.note).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if let evidence = event.renewalEvidence {
                DisclosureGroup("Renewal Details") {
                    renewalDetails(evidence, relativeTo: now)
                }.textRole(.note)
            }
            if let reply = event.codeRequest {
                DisclosureGroup("KAIST's Reply to the Code Request") {
                    Text(reply.summary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                }.textRole(.note)
            }
        }
        .textRole(.sentence)
        .padding(.vertical, 6)
    }

    private func renewalDetails(_ evidence: RenewalEvidence, relativeTo now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Auto KVPN \(evidence.build)")
            ForEach(RenewalMilestone.allCases, id: \.self) { milestone in
                if let time = evidence.milestones[milestone] {
                    Text("\(milestone.title) · \(ReadingFormat.time(time, relativeTo: now, seconds: true))")
                }
            }
            if let stop = evidence.transportStop {
                let termination = stop.termination == .signal ? "signal \(stop.status)" : "exit status \(stop.status)"
                let grace = stop.graceSignalSent ? " · SIGKILL sent after grace period" : ""
                Text("Transport stopped in \(ReadingFormat.duration(stop.seconds)) · \(termination)\(grace)")
                if let failure = stop.hookFailure { Text(failure.title) }
            }
            ForEach(evidence.networkFailures ?? [], id: \.rawValue) { failure in
                Text("Network outcome: \(failure.rawValue)")
            }
            if let first = evidence.firstIssue {
                Text("First issue · \(first.issue.title) · \(ReadingFormat.time(first.time, relativeTo: now, seconds: true))")
                if let latest = evidence.latestIssue, latest != first {
                    Text("Later issue · \(latest.issue.title) · \(ReadingFormat.time(latest.time, relativeTo: now, seconds: true))")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .padding(.vertical, 4)
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Newest messages from this run · up to 200 entries or 16 KiB. Long messages are shortened. Review before sharing.")
                .textRole(.note).foregroundStyle(.secondary)
            FramedText {
                Text(model.activity.isEmpty ? "Nothing yet." : model.activity.joined(separator: "\n"))
                    .textRole(.code)
                    .textSelection(.enabled)
            }
        }
    }

    @MainActor private func read(_ load: Load) async {
        guard load.visible else { result = nil; return }
        do {
            let since = clock.now.addingTimeInterval(-load.scope.range.duration)
            let page = try await store.page(since: since, filter: load.scope.filter, index: load.scope.pageIndex)
            guard !Task.isCancelled else { return }
            if load.scope.pageIndex > 0 && page.entries.isEmpty {
                scope.pageIndex = max(0, (page.count(scope.filter) - 1) / ActivityStore.pageSize)
            } else {
                result = PageResult(scope: load.scope, page: page)
            }
        } catch {
            if !Task.isCancelled { result = PageResult(scope: load.scope, page: nil) }
        }
    }

    @MainActor private func clear() async {
        clearing = true
        defer { clearing = false }
        do {
            try await store.clear()
            scope.pageIndex = 0
            model.report(nil, in: .activity)
        } catch {
            model.report("Saved activity could not be cleared.", in: .activity)
        }
    }
}
