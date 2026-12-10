// The connection summary, actions and history of the status view, in the menu bar panel and the window.
import AppKit
import SwiftUI

/// A coherent read of the controller for one display update: the display, and the readings beside it.
struct StatusSnapshot {
    /// The state, sentence, problem, deadline and controls, as `Display` derives them.
    var display: Display
    var address: String?
    var renewsAt: Date?
    var routes: RouteScope?
    var network: String?
    var traffic: (received: UInt64, sent: UInt64)?
    var statistics = Statistics()
    var capturedAt = Date()
    /// The readiness list Setup shows, of which the panel shows the problems' summary.
    var readiness: Readiness?
    var installationComplete = false
    var requested = false
    var recentProblems = RecentProblems.loading

    init(display: Display, capturedAt: Date = Date()) {
        self.display = display
        self.capturedAt = capturedAt
    }

    var shield: ShieldStatus { ShieldStatus(display, missingSetup: readiness?.connectBlocker != nil) }

    /// The Setup item whose problem the connection's state already shows, with its fix in the action row: the
    /// blocker of Setup required, or the item of the state's problem, such as KAIST password for a renewal that
    /// needs Keychain access.
    var stateSetupItem: Readiness.Item? {
        shield.needsSetup ? readiness?.connectBlocker?.item : display.problem?.setupItem
    }

    /// Setup's group in the status, or nil when it would ask nothing: every item ready or still checking, or the
    /// one problem the connection's state already shows. Each cause appears once, where its fix is.
    var setupGroup: SetupGroup? {
        let problems = (readiness?.problems ?? []).filter { $0.item != stateSetupItem }
        return problems.isEmpty ? nil : SetupGroup(problems: problems)
    }
}

/// Setup's problems that the status shows in a group of their own: "Setup · 1 problem: <item>" or
/// "Setup · N problems", with a button.
struct SetupGroup {
    let problems: [(item: Readiness.Item, shortfall: Readiness.Shortfall)]

    /// What the group's button does.
    enum Action: Equatable {
        /// The one problem's fix.
        case fix(Readiness.Item, Fix)
        /// Several problems, or one without a fix.
        case openSetup
    }

    var summary: String { Readiness.count(problems) }

    var action: Action {
        if problems.count == 1, let fix = problems[0].shortfall.fix { return .fix(problems[0].item, fix) }
        return .openSetup
    }
}

extension StatusSnapshot {
    init(_ controller: Controller, at date: Date = Date()) {
        self.init(display: controller.display, capturedAt: date)
        let tunnel = controller.helperStatus?.tunnel
        address = tunnel.flatMap { $0.address.isEmpty ? nil : $0.address }
        renewsAt = controller.renewsAt
        routes = tunnel?.routes
        network = controller.path?.network?.service
        statistics = controller.statistics
        if display.connection == .connected, let interface = tunnel?.interface {
            traffic = controller.traffic(interface)
        }
        requested = controller.settings.desired
    }
}

/// A disclosure section of the status view, closed until the person opens it.
enum StatusSection: Hashable {
    case performance
    case connectionDetails
}

/// The status card. Its host gives it the margin at the leading and trailing sides, inside its scroll area.
struct StatusCard: View {
    let snapshot: StatusSnapshot
    @Binding var period: HistoryPeriod
    @Binding var showsRecentProblems: Bool
    /// The open sections and the history's selected time, held by the status model.
    @Binding var openSections: Set<StatusSection>
    @Binding var selectedTime: Date?
    let perform: (StatusCommand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            connectionSection.padding(.bottom, 12)
            if let group = snapshot.setupGroup {
                Divider()
                setupGroupView(group).padding(.vertical, 12)
            }
            Divider()
            historySection.padding(.vertical, 16)
            Divider()
            StatusDisclosure(title: "Performance", expanded: open(.performance)) {
                PerformanceDetails(snapshot: snapshot, period: period) { perform(.act(.compareRoutes)) }
            }
            Divider()
            StatusDisclosure(title: "Connection Details", expanded: open(.connectionDetails)) {
                ConnectionDetails(snapshot: snapshot)
            }
        }
        .padding(.vertical, 14)
    }

    /// Whether `section` is open, as a switch its heading turns.
    private func open(_ section: StatusSection) -> Binding<Bool> {
        Binding(get: { openSections.contains(section) },
                set: { if $0 { openSections.insert(section) } else { openSections.remove(section) } })
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(snapshot.shield.title, systemImage: snapshot.shield.symbol)
                .textRole(.stateTitle).foregroundStyle(snapshot.shield.tint)
            if snapshot.installationComplete {
                Text("Installation complete").textRole(.note).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                if snapshot.shield.needsSetup, let blocker = snapshot.readiness?.connectBlocker {
                    Text(blocker.shortfall.detail).textRole(.sentence).fixedSize(horizontal: false, vertical: true)
                } else if display.connection == .connected {
                    if let expiry = snapshot.renewsAt {
                        renewalLine(expiry)
                    }
                    // What the working tunnel will need, such as Keychain access for its renewal, in the state's own
                    // place, with its control in the action row below.
                    if let warning = display.warning {
                        Text(warning).textRole(.emphasis).foregroundStyle(Palette.attention)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(RouteScope.trafficLine(snapshot.routes))
                        .textRole(.note).foregroundStyle(.secondary)
                } else {
                    Text(snapshot.installationComplete && display.connection == .off ? "Choose Connect when you’re ready." : display.sentence)
                        .textRole(.sentence).fixedSize(horizontal: false, vertical: true)
                    if snapshot.installationComplete && display.connection == .connecting {
                        Text("Any confirmation you need to complete appears here.")
                            .textRole(.note).foregroundStyle(.secondary)
                    }
                    if let retry = display.retryAt {
                        Text(retry > snapshot.capturedAt
                             ? "Automatic retry in \(ReadingFormat.duration(retry.timeIntervalSince(snapshot.capturedAt)))"
                             : "Automatic retry is due. Checking the connection…")
                            .textRole(.emphasis)
                    }
                    if let deadline = display.deadline {
                        // Update just this deadline while it is visible, independently of statistics.
                        TimelineView(.periodic(from: snapshot.capturedAt, by: 1)) { clock in
                            Text(deadline.countdown(at: clock.date))
                                .textRole(.emphasis)
                        }
                    }
                    if !display.links.isEmpty { PathChain(links: display.links) }
                }
            }
            let row = snapshot.actionRow
            if !row.isEmpty { actionRow(row).padding(.vertical, 3) }
        }
    }

    private func renewalLine(_ expiry: Date) -> some View {
        Text(expiry > snapshot.capturedAt
             ? "Renews at \(time(expiry)) · \(ReadingFormat.duration(expiry.timeIntervalSince(snapshot.capturedAt))) left"
             : "Session expiry reached. Auto KVPN signs in again when KAIST closes it.")
            .textRole(.sentence)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var display: Display { snapshot.display }

    /// The one action row, in the order and with the emphasis `StatusSnapshot.actionRow` gives.
    private func actionRow(_ row: ConnectionActionRow) -> some View {
        ActionRowLayout(spacing: 10, hasTrailing: row.trailing != nil) {
            ForEach(row.leading + (row.trailing.map { [$0] } ?? []), id: \.title) { button in
                Button(button.title) { perform(button.command) }.action(button.prominent ? .prominent : .bordered)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connection actions")
    }

    /// Setup's problems as a group of their own, between the connection and History, with the one problem's fix or
    /// Open Setup. Never a second list. It names Setup, so the problem is not read as the connection's state. Its
    /// button is an inline action, as every side action of a row.
    private func setupGroupView(_ group: SetupGroup) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label {
                Text("Setup · \(group.summary)").textRole(.sentence).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.attention)
            }
            Spacer(minLength: 8)
            switch group.action {
            case .fix(let item, let fix):
                Button(fix.title) { perform(.readinessFix(item, fix)) }.inlineAction(.prominent)
            case .openSetup:
                Button("Open Setup") { perform(.openSetup) }.inlineAction()
            }
        }
        // A fix that appears when a check answers does not make the line taller.
        .reservesInlineActionHeight()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Readiness")
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("History").textRole(.sectionHeading)
                Spacer()
                Button {
                    showsRecentProblems.toggle()
                    if showsRecentProblems { perform(.recentProblems) }
                } label: {
                    Label("Recent Problems", systemImage: showsRecentProblems ? "chevron.up" : "chevron.down")
                        .labelStyle(.titleAndIcon)
                }
                .action(.borderless)
                .accessibilityValue(showsRecentProblems ? "Expanded" : "Collapsed")
                Button("Activity…") { perform(.activity) }.action(.borderless)
            }
            if showsRecentProblems { recentProblems }
            if snapshot.requested || snapshot.statistics.firstConnectedAt != nil { liveHistory }
        }
    }

    private var liveHistory: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("History period", selection: $period) {
                ForEach(HistoryPeriod.allCases) { value in Text(value.rawValue).tag(value) }
            }.pickerStyle(.segmented).labelsHidden()
            let recoveries = snapshot.statistics.recoveries(in: period, at: snapshot.capturedAt)
            let assisted = recoveries.filter(\.neededAttention).count
            // The period's totals sit under the control that sets the period, as in Activity, so choosing a period
            // shows them change. Then the bar, what a point of it shows, and last the key to read the bar.
            ConnectionCountsRow(counts: ConnectionCounts(
                automaticRecoveries: recoveries.count - assisted,
                recoveriesAfterAction: assisted,
                completedRenewals: snapshot.statistics.renewalCount(in: period, at: snapshot.capturedAt)
            ))
            // The period's summary shows in the history's selection area while nothing is pointed at or selected.
            ConnectionTimeline(statistics: snapshot.statistics, at: snapshot.capturedAt, period: period, selectedTime: $selectedTime,
                               summary: [
                                   recoveries.last.map { recovery in
                                       "Last recovery: \(ReadingFormat.duration(recovery.seconds)) · "
                                           + "\(recovery.neededAttention ? "after your action" : "automatic") at \(time(recovery.completedAt))"
                                   } ?? "No recovery in the \(period.span)",
                                   "Recorded since \(time(snapshot.statistics.monitoringSince)). Blank time has no record.",
                               ])
        }
    }

    private var recentProblems: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch snapshot.recentProblems {
            case .loading:
                Text("Reading saved activity…").foregroundStyle(.secondary)
            case .unavailable:
                Text("Saved activity is unavailable.").foregroundStyle(.secondary)
            case .available(let entries):
                if entries.isEmpty { Text("No recent problems recorded.").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).textRole(.itemTitle)
                        Text("\(time(entry.startedAt)) · \(entry.result)").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .textRole(.note)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ListFrame.inset)
        .listFrame()
    }

    private func time(_ date: Date) -> String { ReadingFormat.time(date, relativeTo: snapshot.capturedAt) }

}

extension RouteScope {
    /// The status's line that says which traffic uses the VPN, in what it means for the person. The tunnel carries
    /// IPv4 only, so with full routing a connection over IPv6 still goes outside it, which the line says.
    static func trafficLine(_ scope: RouteScope?) -> String {
        switch scope {
        case .split?: return "Only KAIST sites use the VPN"
        case .full?: return "All internet traffic uses the VPN, except over IPv6"
        case nil: return "Which traffic uses the VPN is not known yet"
        }
    }
}

/// One button of the connection section's action row: what it says, what a click asks for, and whether it is the
/// row's one prominent button.
struct ConnectionButton: Equatable {
    let title: String
    let command: StatusCommand
    let prominent: Bool
}

/// The connection section's one action row. The leading buttons read left to right, and the trailing
/// one, the end control, keeps the right edge in every state that offers it.
struct ConnectionActionRow: Equatable {
    var leading: [ConnectionButton] = []
    var trailing: ConnectionButton?

    var isEmpty: Bool { leading.isEmpty && trailing == nil }
}

extension StatusSnapshot {
    /// The one owner of which connection buttons the status view shows, in which order and with which emphasis
    ///: the state's fix, or in Setup required the blocker's fix, Enter Verification Code… beside another fix, Retry Now, Renew Session… and
    /// Connect, then the end control at the trailing edge, named by what ending costs. Only the fix, or Connect when
    /// there is no fix, is prominent.
    var actionRow: ConnectionActionRow {
        var row = ConnectionActionRow()
        let fix = display.fix
        if let fix {
            // A fix that is a control of the machine sends its action, so it acts on the state the person saw.
            row.leading.append(ConnectionButton(title: fix.title, command: display.action(for: fix).map(StatusCommand.act) ?? .fix(fix),
                                                prominent: true))
        } else if shield.needsSetup, let blocker = readiness?.connectBlocker, let blockerFix = blocker.shortfall.fix {
            // Setup required names its blocker as the state, so the blocker's fix is the state's fix.
            row.leading.append(ConnectionButton(title: blockerFix.title, command: .readinessFix(blocker.item, blockerFix),
                                                prominent: true))
        }
        // A typed code is offered beside a Messages fix too.
        if let prompt = display.codePrompt, fix != .enterCode {
            row.leading.append(ConnectionButton(title: Fix.enterCode.title, command: .act(.enterCode(prompt)), prominent: false))
        }
        if let retry = display.retryTitle, !shield.needsSetup {
            row.leading.append(ConnectionButton(title: retry, command: .act(.retryNow), prominent: false))
        }
        if let times = display.renewableSession {
            row.leading.append(ConnectionButton(title: "Renew Session…", command: .act(.renewSession(times)), prominent: false))
        }
        if display.offersConnect(ready: readiness?.readyToConnect ?? true) {
            row.leading.append(ConnectionButton(title: "Connect", command: .act(.connect), prominent: fix == nil))
        }
        if let end = display.end {
            row.trailing = ConnectionButton(title: end.title, command: .act(.end(end)), prominent: false)
        }
        return row
    }
}

/// Lays out an action row: the leading buttons from the left edge, each at its full size, onto further lines when
/// they do not fit, and the last subview, when `hasTrailing`, at the right edge of the first line. A title is
/// never shortened and a button never clipped. Lines are `spacing` apart, as the buttons in a line are.
struct ActionRowLayout: Layout {
    let spacing: CGFloat
    let hasTrailing: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = width(proposal, sizes)
        return CGSize(width: width, height: frames(sizes, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (subview, frame) in zip(subviews, frames(sizes, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    /// The offered width, or the width of one line when none is offered.
    private func width(_ proposal: ProposedViewSize, _ sizes: [CGSize]) -> CGFloat {
        if let offered = proposal.width, offered.isFinite { return offered }
        return sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1))
    }

    /// Each subview's frame within `width`, every line's buttons centred on the line's middle.
    private func frames(_ sizes: [CGSize], width: CGFloat) -> [CGRect] {
        let leading = hasTrailing ? Array(sizes.dropLast()) : sizes
        let trailing = hasTrailing ? sizes.last : nil
        // The first line leaves room for the trailing button.
        let firstLineEnd = width - (trailing.map { $0.width + spacing } ?? 0)
        var lines: [[Int]] = [[]]
        var x: CGFloat = 0
        for (index, size) in leading.enumerated() {
            let end = lines.count == 1 ? firstLineEnd : width
            if x > 0 && x + size.width > end {
                lines.append([])
                x = 0
            }
            lines[lines.count - 1].append(index)
            x += size.width + spacing
        }
        var frames = [CGRect](repeating: .zero, count: sizes.count)
        var y: CGFloat = 0
        for (number, line) in lines.enumerated() {
            let height = (line.map { sizes[$0].height } + (number == 0 ? [trailing?.height ?? 0] : [])).max() ?? 0
            var x: CGFloat = 0
            for index in line {
                frames[index] = CGRect(x: x, y: y + (height - sizes[index].height) / 2, width: sizes[index].width, height: sizes[index].height)
                x += sizes[index].width + spacing
            }
            if number == 0, let trailing {
                frames[sizes.count - 1] = CGRect(x: width - trailing.width, y: (height - trailing.height) / 2,
                                                 width: trailing.width, height: trailing.height)
            }
            y += height + spacing
        }
        return frames
    }
}

/// The complete heading is a button, not just the small chevron. Whether it is open is held by the status model,
/// so it survives live updates and is the same in the panel and the window.
private struct StatusDisclosure<Content: View>: View {
    let title: String
    @Binding var expanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .textRole(.disclosureSymbol).frame(width: 10)
                        .accessibilityHidden(true)
                    Text(title).textRole(.sectionHeading)
                    Spacer()
                }.contentShape(Rectangle())
            }
            .disclosureHeading()
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded { content() }
        }
        .padding(.vertical, 12)
    }
}

/// The successful path and first failed link wrap together when the available width is small.
struct PathChain: View {
    let links: [PathLink: Bool]

    var body: some View {
        let shown = PathLink.allCases.prefix { links[$0] == true } + PathLink.allCases.filter { links[$0] == false }.prefix(1)
        Text(shown.map { (links[$0] == true ? "✓ " : "✕ ") + $0.title }.joined(separator: " › "))
            .textRole(.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
