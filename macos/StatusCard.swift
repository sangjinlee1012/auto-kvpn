// A timestamped view of connection health, recent checks and session history.
import SwiftUI

/// A single read of the controller. Refresh and route comparison are explicit menu actions.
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
    var setup: String?
    var finding: Finding?
    var awaitingCode = false
    var requested = false
    var needsDisconnect = false
    var actionGeneration = 0
    var comparingRoutes = false
    var comparisonMessage: String?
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
        if let expiry = tunnel["expires_at"] as? Double, expiry > 0 { renewsAt = Date(timeIntervalSince1970: expiry) }
        if let start = tunnel["session_started_at"] as? Double, start > 0 { sessionStartedAt = Date(timeIntervalSince1970: start) }
        routes = tunnel["routes"] as? String
        network = controller.path?.network?.service
        statistics = controller.statistics
        if controller.connection == .connected, let interface = tunnel["interface"] as? String {
            traffic = Statistics.traffic(interface: interface)
        }
        finding = controller.finding
        awaitingCode = controller.awaitingCode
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

    var tint: Color {
        switch self {
        case .connected: return .green
        case .actionRequired: return .orange
        case .waiting, .connecting, .off: return .secondary
        }
    }
}

struct StatusCard: View {
    let snapshot: StatusSnapshot
    @Binding var period: HistoryPeriod
    let compare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: snapshot.connection.symbol).foregroundStyle(snapshot.connection.tint)
                Text(snapshot.connection.title)
            }.font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                if snapshot.connection == .connected {
                    if let expiry = snapshot.renewsAt {
                        Text(expiry > snapshot.capturedAt
                             ? "Renews in \(ReadingFormat.duration(expiry.timeIntervalSince(snapshot.capturedAt))) · at \(time(expiry))"
                             : "Renewal is due. The next controller check will handle it.")
                            .font(.callout)
                    }
                    Text(snapshot.routes == "full" ? "All IPv4 internet traffic uses KVPN."
                         : snapshot.routes == "split" ? "KVPN carries KAIST traffic only." : "Routing information is unavailable.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(snapshot.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if !snapshot.links.isEmpty { PathChain(links: snapshot.links) }
                }
                if let setup = snapshot.setup {
                    Label(setup + " Choose Finish Setup.", systemImage: "exclamationmark.circle.fill")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if snapshot.connection == .connected, let since = snapshot.statistics.connectedSince {
                    Text("Connected for \(ReadingFormat.duration(snapshot.capturedAt.timeIntervalSince(since))).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let start = snapshot.sessionStartedAt, let end = snapshot.renewsAt, end > start, snapshot.connection == .connected {
                    ProgressView(value: min(1, max(0, snapshot.capturedAt.timeIntervalSince(start) / end.timeIntervalSince(start))))
                        .accessibilityLabel("Current session elapsed")
                }
            }
            if snapshot.requested || snapshot.statistics.firstConnectedAt != nil {
                Divider()
                Picker("History period", selection: $period) {
                    ForEach(HistoryPeriod.allCases) { value in Text(value.rawValue).tag(value) }
                }.pickerStyle(.segmented)
                ConnectionTimeline(statistics: snapshot.statistics, at: snapshot.capturedAt, period: period)
                VStack(alignment: .leading, spacing: 4) {
                    let recoveries = snapshot.statistics.recoveries(in: period, at: snapshot.capturedAt)
                    let assisted = recoveries.filter(\.neededAttention).count
                    Text("Monitoring since \(time(snapshot.statistics.monitoringSince)) · gaps have no data")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(alignment: .top) {
                        metric("Automatic recoveries", recoveries.count - assisted)
                        Spacer()
                        metric("Session renewals", snapshot.statistics.renewalCount(in: period, at: snapshot.capturedAt))
                    }
                    if let recovery = recoveries.last {
                        Text("Last recovery: \(ReadingFormat.duration(recovery.seconds)) · \(recovery.neededAttention ? "required action" : "automatic") at \(time(recovery.completedAt))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if assisted > 0 {
                        Text(assisted == 1 ? "1 recovery required action." : "\(assisted) recoveries required action.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            DisclosureGroup("Performance") {
                VStack(alignment: .leading, spacing: 10) {
                    RouteComparisonReading(snapshot: snapshot, period: period, compare: compare)
                    Divider()
                    ProbeReading(title: "VPN check", scope: "KAIST DNS through KVPN",
                                 summary: ProbeSummary(snapshot.statistics.kaist, at: snapshot.capturedAt, period: period))
                    ProbeReading(title: "Network check", scope: "Apple connectivity check outside KVPN",
                                 summary: ProbeSummary(snapshot.statistics.internet, at: snapshot.capturedAt, period: period))
                    Text("Low <100 ms · moderate 100–199 ms · high ≥200 ms")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Different checks. Their difference is not VPN slowdown. See Help for interpretation.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.top, 8)
            }.font(.callout)
            DisclosureGroup("Connection Details") {
                VStack(alignment: .leading, spacing: 8) {
                    detail("Network", snapshot.network ?? "Not checked")
                    detail("VPN address", snapshot.address ?? "Unavailable")
                    detail("First connection observed", snapshot.statistics.firstConnectedAt.map(time) ?? "None yet")
                    detail("Last expiry renewal", snapshot.statistics.lastRenewalAt.map(time) ?? "None observed")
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
                }.padding(.top, 8)
            }.font(.callout)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ name: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(String(value)).font(.title2.monospacedDigit())
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func time(_ date: Date) -> String { ReadingFormat.time(date, relativeTo: snapshot.capturedAt) }

    private func detail(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.caption)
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

/// Recent observed states, not measured continuous uptime. Blank spans have no retained observation.
struct ConnectionTimeline: View {
    let statistics: Statistics
    let at: Date
    let period: HistoryPeriod

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connection history").font(.callout).fontWeight(.medium)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.3))
                    ForEach(Array(statistics.intervals(at: at, period: period).enumerated()), id: \.offset) { _, interval in
                        Rectangle().fill(color(interval.state))
                            .frame(width: max(1, geometry.size.width * interval.end.timeIntervalSince(interval.start) / period.seconds))
                            .offset(x: geometry.size.width * interval.start.timeIntervalSince(at.addingTimeInterval(-period.seconds)) / period.seconds)
                            .accessibilityLabel("\(label(interval.state)) from \(ReadingFormat.time(interval.start, relativeTo: at)) to \(ReadingFormat.time(interval.end, relativeTo: at))")
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 3))
            }.frame(height: 16)
            HStack {
                Text(ReadingFormat.time(at.addingTimeInterval(-period.seconds), relativeTo: at))
                Spacer()
                Text(ReadingFormat.time(at, relativeTo: at))
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                legend(.connected)
                legend(.recovering)
                legend(.needsAttention)
                legend(.inactive)
            }
        }
    }

    private func legend(_ state: ObservedState) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color(state)).frame(width: 5, height: 5)
            Text(label(state)).font(.caption2)
        }
    }

    private func color(_ state: ObservedState) -> Color {
        switch state {
        case .connected: return .green
        case .recovering: return .orange
        case .needsAttention: return .red
        case .inactive: return .secondary.opacity(0.5)
        }
    }

    private func label(_ state: ObservedState) -> String {
        switch state {
        case .connected: return "Connected"
        case .recovering: return "Recovering"
        case .needsAttention: return "Awaiting action"
        case .inactive: return "Off/asleep"
        }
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
