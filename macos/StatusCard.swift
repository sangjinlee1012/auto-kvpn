// Live connection presentation with separate status, history, performance and technical details.
import AppKit
import SwiftUI

/// A coherent read of the controller for one display update. Route comparison remains explicit.
struct StatusSnapshot {
    var connection = Connection.off
    var message = "Disconnected."
    var links: [PathLink: Bool] = [:]
    var address: String?
    var renewsAt: Date?
    var sessionStartedAt: Date?
    var routes: String?
    var network: String?
    var traffic: (received: UInt64, sent: UInt64)?
    var statistics = Statistics()
    var capturedAt = Date()
    var setup: SetupStatus?
    var installationComplete = false
    var finding: Finding?
    var codePrompt: UUID?
    var awaitingCode: Bool { codePrompt != nil }
    var confirmationExpiresAt: Date?
    var retryAt: Date?
    var retryAvailable = false
    var requested = false
    var needsDisconnect = false
    var actionGeneration = 0
    var comparingRoutes = false
    var comparisonMessage: String?
    var recentProblems = RecentProblems.loading

    var shield: ShieldStatus { ShieldStatus(connection: connection, missingSetup: setup?.requirement != nil) }
}

/// A shield can be updated without reading the visible panel's statistics.
struct ShieldStatus {
    let connection: Connection
    let missingSetup: Bool

    var needsSetup: Bool { connection != .actionRequired && missingSetup }
    private var displayedConnection: Connection { needsSetup ? .actionRequired : connection }
    var title: String { needsSetup ? "Setup required" : connection.title }
    var symbol: String { displayedConnection.symbol }
    var tint: Color { displayedConnection.tint }

    func menuBarImage(style: MenuBarIconStyle) -> NSImage? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Auto KVPN: \(title)") else { return nil }
        if style == .color, let color = displayedConnection.statusColor {
            // The filled shield and lock occupy separate symbol layers. Keep the lock legible on green.
            let palette: [NSColor] = displayedConnection == .connected ? [.black, color] : [color]
            if let colored = image.withSymbolConfiguration(.init(paletteColors: palette)) {
                colored.isTemplate = false
                return colored
            }
        }
        image.isTemplate = true
        return image
    }
}

extension StatusSnapshot {
    init(_ controller: Controller, at date: Date = Date()) {
        self.init()
        capturedAt = date
        connection = controller.connection
        message = controller.message
        links = controller.links
        let tunnel = controller.tunnel
        address = (tunnel["address"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        renewsAt = controller.renewsAt
        if let start = tunnel["session_started_at"] as? Double, start > 0 { sessionStartedAt = Date(timeIntervalSince1970: start) }
        routes = tunnel["routes"] as? String
        network = controller.path?.network?.service
        statistics = controller.statistics
        if controller.connection == .connected, let interface = tunnel["interface"] as? String {
            traffic = Statistics.traffic(interface: interface)
        }
        finding = controller.finding
        codePrompt = controller.codePrompt
        confirmationExpiresAt = controller.confirmationExpiresAt
        retryAt = controller.connection == .waiting ? controller.nextAttempt : nil
        retryAvailable = controller.retryAvailable
        requested = controller.settings.desired
        needsDisconnect = controller.needsDisconnect
        actionGeneration = controller.actionGeneration
        comparingRoutes = controller.comparingRoutes
        comparisonMessage = controller.comparisonMessage
    }
}

extension Connection {
    /// A filled lock shield means the latest KAIST probe through this tunnel succeeded.
    var symbol: String {
        switch self {
        case .off: return "shield"
        case .connecting: return "shield.lefthalf.filled"
        case .waiting: return "shield.slash"
        case .actionRequired: return "exclamationmark.shield"
        case .connected: return "lock.shield.fill"
        }
    }

    var statusColor: NSColor? {
        switch self {
        case .connected: return .systemGreen
        case .actionRequired: return .systemOrange
        case .waiting, .connecting, .off: return nil
        }
    }

    var tint: Color { statusColor.map(Color.init(nsColor:)) ?? .secondary }
}

struct StatusCard: View {
    let snapshot: StatusSnapshot
    @Binding var period: HistoryPeriod
    @Binding var showsRecentProblems: Bool
    let perform: (StatusCommand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            connectionSection.padding(.bottom, 16)
            Divider()
            historySection.padding(.vertical, 16)
            Divider()
            StatusDisclosure(title: "Performance") {
                VStack(alignment: .leading, spacing: 16) {
                    RouteComparisonReading(snapshot: snapshot, period: period, compare: { perform(.compareRoutes) })
                    Divider()
                    ProbeReading(title: "VPN check", scope: "KAIST DNS through KVPN",
                                 summary: ProbeSummary(snapshot.statistics.kaist, at: snapshot.capturedAt, period: period))
                    ProbeReading(title: "Network check", scope: "Apple connectivity check outside KVPN",
                                 summary: ProbeSummary(snapshot.statistics.internet, at: snapshot.capturedAt, period: period))
                    Text("Low <100 ms · moderate 100–199 ms · high ≥200 ms")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Different checks. Their difference is not VPN slowdown. See Help for interpretation.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 12)
            Divider()
            StatusDisclosure(title: "Connection Details") {
                VStack(alignment: .leading, spacing: 10) {
                    detail("Network", snapshot.network ?? "Not checked")
                    detail("VPN address", snapshot.address ?? "Unavailable")
                    detail("First connection observed", snapshot.statistics.firstConnectedAt.map(milestone) ?? "None yet")
                    detail("Last session renewal", snapshot.statistics.lastRenewalAt.map(milestone) ?? "None observed")
                    detail("Recovered interruptions today", String(snapshot.statistics.interruptionsToday))
                    detail("Longest observed gap today", ReadingFormat.duration(snapshot.statistics.longestGapToday))
                    if let traffic = snapshot.traffic {
                        detail("VPN data received", ReadingFormat.bytes(traffic.received))
                        detail("VPN data sent", ReadingFormat.bytes(traffic.sent))
                        Text("Data totals belong to the current tunnel and restart when it is rebuilt.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Recovery times exclude sleep. History is observed app state, not continuous SSH availability.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.top, 12)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(snapshot.shield.title, systemImage: snapshot.shield.symbol)
                .font(.title3.weight(.semibold)).foregroundStyle(snapshot.shield.tint)
            if snapshot.installationComplete {
                Text("Installation complete").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                if snapshot.shield.needsSetup, let requirement = snapshot.setup?.requirement {
                    Text(requirement).font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if snapshot.connection == .connected {
                    if let expiry = snapshot.renewsAt {
                        Text(expiry > snapshot.capturedAt
                             ? "Renews in \(ReadingFormat.duration(expiry.timeIntervalSince(snapshot.capturedAt))) · at \(time(expiry))"
                             : "Renewal is due. The next controller check will handle it.")
                            .font(.callout)
                    }
                    Text(snapshot.routes == "full" ? "All IPv4 internet traffic uses KVPN."
                         : snapshot.routes == "split" ? "KVPN carries KAIST traffic only." : "Routing information is unavailable.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let since = snapshot.statistics.connectedSince {
                        Text("Connected for \(ReadingFormat.duration(snapshot.capturedAt.timeIntervalSince(since))).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let start = snapshot.sessionStartedAt, let end = snapshot.renewsAt, end > start {
                        ProgressView(value: min(1, max(0, snapshot.capturedAt.timeIntervalSince(start) / end.timeIntervalSince(start))))
                            .accessibilityLabel("Current session elapsed")
                    }
                } else {
                    Text(snapshot.installationComplete && snapshot.connection == .off ? "Choose Connect when you’re ready." : snapshot.message)
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    if snapshot.installationComplete && snapshot.connection == .connecting {
                        Text("This panel will show any confirmation you need to complete.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let retry = snapshot.retryAt {
                        Text(retry > snapshot.capturedAt
                             ? "Automatic retry in \(ReadingFormat.duration(retry.timeIntervalSince(snapshot.capturedAt)))"
                             : "Automatic retry is due. Checking the connection…")
                            .font(.callout.monospacedDigit()).fontWeight(.medium)
                    }
                    if let expiry = snapshot.confirmationExpiresAt {
                        // Update just this deadline while it is visible, independently of statistics.
                        TimelineView(.periodic(from: snapshot.capturedAt, by: 1)) { clock in
                            let now = clock.date
                            let time = ReadingFormat.time(expiry, relativeTo: now, seconds: true)
                            Text(expiry > now
                                 ? "Confirm by \(time) · \(ReadingFormat.countdown(expiry.timeIntervalSince(now))) left"
                                 : "Confirmation expired. Closing this sign-in…")
                                .font(.callout.monospacedDigit()).fontWeight(.medium)
                        }
                    }
                    if !snapshot.links.isEmpty { PathChain(links: snapshot.links) }
                }
            }
            connectionActions
            if let setup = snapshot.setup { setupSection(setup) }
        }
    }

    private var connectionActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let fix = snapshot.finding?.fix, fix == .replaceSession || fix == .restartReplacement {
                HStack(spacing: 12) {
                    fixButton(fix)
                    requestButtons
                }
            } else {
                if snapshot.shield.needsSetup, let action = snapshot.setup?.requiredAction {
                    Button(action.title) { perform(.setupAction(action.step)) }.buttonStyle(.borderedProminent)
                } else if let fix = snapshot.finding?.fix {
                    fixButton(fix)
                }
                if snapshot.awaitingCode && snapshot.finding?.fix != .enterCode {
                    Button(Fix.enterCode.title) { perform(.enterCode) }
                }
                HStack(spacing: 12) { requestButtons }
            }
        }.controlSize(.regular)
    }

    private func fixButton(_ fix: Fix) -> some View {
        Button(fix.title) { perform(.fix(fix)) }.buttonStyle(.borderedProminent)
    }

    @ViewBuilder private var requestButtons: some View {
        if snapshot.retryAvailable && !snapshot.shield.needsSetup { Button("Retry Now") { perform(.retry) } }
        if snapshot.needsDisconnect { Button("Disconnect") { perform(.disconnect) } }
        else if snapshot.setup?.ready ?? true {
            Button("Connect") { perform(.connect) }.buttonStyle(.borderedProminent)
        }
    }

    private func setupSection(_ setup: SetupStatus) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Setup").font(.caption.weight(.semibold))
            if setup.optionalActions.count <= 1 {
                setupRow("\(setup.automaticSMS) · \(setup.alerts)", action: setup.optionalActions.first)
            } else {
                setupRow(setup.automaticSMS, action: setup.action(for: .automaticSMS))
                setupRow(setup.alerts, action: setup.action(for: .alerts))
            }
        }
    }

    private func setupRow(_ text: String, action: SetupAction?) -> some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action { Button(action.title) { perform(.setupAction(action.step)) }.controlSize(.small) }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("History").font(.headline)
                Spacer()
                Button {
                    showsRecentProblems.toggle()
                    if showsRecentProblems { perform(.recentProblems) }
                } label: {
                    Label("Recent Problems", systemImage: showsRecentProblems ? "chevron.up" : "chevron.down")
                        .labelStyle(.titleAndIcon)
                }
                .accessibilityValue(showsRecentProblems ? "Expanded" : "Collapsed")
                Button("Activity…") { perform(.activity) }
            }.buttonStyle(.borderless)
            if showsRecentProblems { recentProblems }
            if snapshot.requested || snapshot.statistics.firstConnectedAt != nil { liveHistory }
        }
    }

    private var liveHistory: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("History period", selection: $period) {
                ForEach(HistoryPeriod.allCases) { value in Text(value.rawValue).tag(value) }
            }.pickerStyle(.segmented).labelsHidden()
            ConnectionTimeline(statistics: snapshot.statistics, at: snapshot.capturedAt, period: period)
            let recoveries = snapshot.statistics.recoveries(in: period, at: snapshot.capturedAt)
            let assisted = recoveries.filter(\.neededAttention).count
            ConnectionCountsRow(counts: ConnectionCounts(
                automaticRecoveries: recoveries.count - assisted,
                recoveriesAfterAction: assisted,
                completedRenewals: snapshot.statistics.renewalCount(in: period, at: snapshot.capturedAt)
            )).padding(.top, 4)
            if let recovery = recoveries.last {
                Text("Last recovery: \(ReadingFormat.duration(recovery.seconds)) · \(recovery.neededAttention ? "required action" : "automatic") at \(time(recovery.completedAt))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Monitoring since \(time(snapshot.statistics.monitoringSince)) · gaps have no data")
                .font(.caption).foregroundStyle(.secondary)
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
                        Text(entry.title).fontWeight(.medium)
                        Text("\(time(entry.startedAt)) · \(entry.result)").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func time(_ date: Date) -> String { ReadingFormat.time(date, relativeTo: snapshot.capturedAt) }

    private func milestone(_ date: Date) -> String {
        ReadingFormat.time(date, relativeTo: snapshot.capturedAt, includeDate: true)
    }

    private func detail(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.caption)
    }
}

/// The complete heading is a button, not just the small chevron. Expansion survives live updates.
private struct StatusDisclosure<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    Text(title).font(.headline)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded { content() }
        }
    }
}

/// A probe's endpoint, last result and bounded history. Interpretation always refers to this check.
struct ProbeReading: View {
    let title: String
    let scope: String
    let summary: ProbeSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                Text(summary.interpretation)
            }.font(.callout)
            Text(scope).font(.caption).foregroundStyle(.secondary)
            if let latest = summary.latest {
                Text("Last: \(latest.milliseconds.map(ReadingFormat.delay) ?? "failed") · \(ReadingFormat.time(latest.time, relativeTo: summary.at, seconds: true))")
                    .font(.caption.monospacedDigit())
            }
            if !summary.samples.isEmpty {
                Text(history).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No checks collected in this period.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var history: String {
        let count = "\(summary.answered)/\(summary.samples.count) checks answered in \(summary.period.rawValue)"
        guard summary.answered >= 3, let median = summary.median else { return count }
        return "Typical \(ReadingFormat.delay(median)) · " + count
    }
}

/// The successful path and first failed link wrap together when the available width is small.
struct PathChain: View {
    let links: [PathLink: Bool]

    var body: some View {
        let shown = PathLink.allCases.prefix { links[$0] == true } + PathLink.allCases.filter { links[$0] == false }.prefix(1)
        Text(shown.map { (links[$0] == true ? "✓ " : "✕ ") + $0.title }.joined(separator: " › "))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A fair comparison needs a successful matched pair. Negative differences remain visible.
struct RouteComparisonReading: View {
    let snapshot: StatusSnapshot
    let period: HistoryPeriod
    let compare: () -> Void

    var body: some View {
        let samples = snapshot.statistics.routeComparisons(in: period, at: snapshot.capturedAt)
        let differences = samples.compactMap(\.extraMilliseconds)
        VStack(alignment: .leading, spacing: 4) {
            Text("Extra delay via KVPN").fontWeight(.medium)
            if let latest = samples.last {
                if let difference = latest.extraMilliseconds {
                    Text(Self.difference(difference)).font(.callout.monospacedDigit())
                } else {
                    Text(latest.viaVPN == nil ? "VPN check failed. Comparison unavailable."
                         : "Only the VPN check answered. Direct comparison unavailable.")
                        .font(.callout)
                }
                Text("Via KVPN: \(latest.viaVPN.map(ReadingFormat.delay) ?? "failed") · direct: \(latest.direct.map(ReadingFormat.delay) ?? "failed")")
                    .font(.caption.monospacedDigit())
                Text("Same DNS server: \(latest.destination) · \(ReadingFormat.time(latest.time, relativeTo: snapshot.capturedAt, seconds: true))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No comparisons in this period.").font(.caption).foregroundStyle(.secondary)
            }
            if differences.count >= 3, let typical = Statistics.median(differences) {
                Text("Typical: \(Self.difference(typical))").font(.caption)
            }
            if !samples.isEmpty {
                Text("\(differences.count)/\(samples.count) comparable pairs in \(period.rawValue).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(snapshot.comparingRoutes ? "Comparing…" : "Compare Routes", action: compare)
                .disabled(snapshot.comparingRoutes || snapshot.connection != .connected).controlSize(.small)
            if let message = snapshot.comparisonMessage { Text(message).font(.caption) }
            Text("Route delay only, not download speed. Direct access may be blocked.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    static func difference(_ milliseconds: Double) -> String {
        if milliseconds == 0 { return "Same measured delay" }
        return ReadingFormat.delay(abs(milliseconds)) + (milliseconds > 0 ? " more through KVPN" : " less through KVPN")
    }
}
