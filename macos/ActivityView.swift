// Browse the bounded record in Settings. Current-run diagnostics remain separately accessible.
import SwiftUI

struct ActivityView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var store: ActivityStore

    @State private var scope = Scope()
    @State private var result: PageResult?
    @State private var reload = 0
    @State private var confirmClear = false
    @State private var clearing = false
    @State private var clearFailed = false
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
                Text("Connection Activity").font(.headline)
                Spacer()
                Button(showDiagnostics ? "Back to Activity" : "Recent Diagnostic Messages") {
                    showDiagnostics.toggle()
                }.buttonStyle(.borderless)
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
            if store.writeFailed || clearFailed {
                Text(clearFailed ? "Saved activity could not be cleared." : "Some activity could not be saved during this app run.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let result, result.scope == scope {
                if let page = result.page {
                    history(page)
                } else {
                    Text("Saved activity couldn’t be opened. Check available disk space and try again.")
                        .font(.callout)
                    Button("Try Again") { reload += 1 }
                    Spacer(minLength: 0)
                }
            } else {
                ProgressView("Reading activity…").controlSize(.small)
                Spacer(minLength: 0)
            }
            Text("On this Mac · Up to \(ActivityDatabase.retentionDays) days or \(ActivityDatabase.limit.formatted()) entries")
                .font(.caption)
                .foregroundStyle(.secondary)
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
            HStack(alignment: .top, spacing: 10) {
                count("Problems", page.problems)
                count("Automatic recoveries", page.automaticRecoveries)
                count("Recoveries after action", page.recoveriesAfterAction)
                count("Renewals", page.renewals)
            }
            if page.entries.isEmpty {
                Text("No matching activity in this period.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(page.entries) { row($0) }
                    }
                }
                .id(scope.pageIndex)
            }
            HStack {
                Button("Clear Activity…") { confirmClear = true }
                    .disabled(page.oldest == nil || clearing)
                Spacer()
                Button("Newer") { scope.pageIndex -= 1 }.disabled(scope.pageIndex == 0)
                Button("Older") { scope.pageIndex += 1 }
                    .disabled((scope.pageIndex + 1) * ActivityStore.pageSize >= page.count(scope.filter))
            }
            if let oldest = page.oldest {
                HStack {
                    Text("Oldest saved event: \(ReadingFormat.time(oldest, relativeTo: Date(), includeDate: true))")
                    Spacer()
                    if !page.entries.isEmpty {
                        let first = scope.pageIndex * ActivityStore.pageSize + 1
                        let last = first + page.entries.count - 1
                        let total = page.count(scope.filter)
                        Text("\(first)–\(last) of \(total)")
                            .accessibilityLabel("Showing events \(first) through \(last) of \(total)")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted()).font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ event: ActivityEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(event.title).fontWeight(.medium)
                Spacer(minLength: 8)
                Text(ReadingFormat.time(event.startedAt, relativeTo: Date(), seconds: true, includeDate: true))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(event.result).font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Up to 200 recent messages from this app run. Review them before sharing.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(model.activity.isEmpty ? "Nothing yet." : model.activity.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    @MainActor private func read(_ load: Load) async {
        guard load.visible else { result = nil; return }
        do {
            let since = Date().addingTimeInterval(-load.scope.range.duration)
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
            clearFailed = false
        } catch {
            clearFailed = true
        }
    }
}
