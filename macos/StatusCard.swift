// The card at the top of the menu: the state, where the path breaks, and how the connection performs.
import SwiftUI

/// Everything the card shows, copied from the controller when the menu updates.
struct StatusSnapshot {
    var connection: Connection
    var message: String
    var links: [PathLink: Bool]
    var address: String?
    var renewsAt: Date?
    /// "split" when only KAIST networks use the tunnel, "full" when all traffic does.
    var routes: String?
    var kaist: [DelaySample]
    var internet: [DelaySample]
    var traffic: (received: UInt64, sent: UInt64)?
    var interruptions: Int
    var longestGap: TimeInterval
    /// The first missing Setup step, if any.
    var setup: String? = nil
}

extension StatusSnapshot {
    init(_ controller: Controller) {
        connection = controller.connection
        message = controller.message
        links = controller.links
        let tunnel = controller.tunnel
        address = (tunnel["address"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let expiry = tunnel["expires_at"] as? Double, expiry > Date().timeIntervalSince1970 { renewsAt = Date(timeIntervalSince1970: expiry) }
        routes = tunnel["routes"] as? String
        kaist = controller.statistics.kaist
        internet = controller.statistics.internet
        if controller.connection == .connected, let interface = tunnel["interface"] as? String {
            traffic = Statistics.traffic(interface: interface)
        }
        interruptions = controller.statistics.interruptionsToday
        longestGap = controller.statistics.longestGapToday
    }
}

extension Connection {
    var title: String {
        switch self {
        case .off: return "Off"
        case .connecting: return "Connecting"
        case .waiting: return "Waiting"
        case .needsYou: return "Needs you"
        case .connected: return "Connected"
        }
    }

    /// The menu bar symbol. A filled lock shield is the only one that means traffic can reach KAIST.
    var symbol: String {
        switch self {
        case .off: return "shield"
        case .connecting: return "shield.lefthalf.filled"
        case .waiting: return "shield.slash"
        case .needsYou: return "exclamationmark.shield"
        case .connected: return "lock.shield.fill"
        }
    }

    var tint: Color {
        switch self {
        case .connected: return .green
        case .needsYou: return .orange
        case .waiting, .connecting: return .secondary
        case .off: return .secondary
        }
    }
}

struct StatusCard: View {
    let snapshot: StatusSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: snapshot.connection.symbol).foregroundStyle(snapshot.connection.tint).font(.title3)
                Text(snapshot.connection.title).font(.headline)
                Spacer()
                if snapshot.connection == .connected, let address = snapshot.address {
                    Text(address).font(.caption.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if snapshot.connection == .connected { connectedDetails } else { problemDetails }
            if let setup = snapshot.setup {
                Label(setup + " Choose Finish Setup.", systemImage: "exclamationmark.circle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 330, alignment: .leading)
    }

    @ViewBuilder private var problemDetails: some View {
        Text(snapshot.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if snapshot.connection != .off && !snapshot.links.isEmpty { PathChain(links: snapshot.links) }
    }

    @ViewBuilder private var connectedDetails: some View {
        if let renewsAt = snapshot.renewsAt {
            Text("Renews at \(Controller.clock.string(from: renewsAt)), when KAIST ends the session.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Text(snapshot.routes == "full" ? "All internet traffic goes through KAIST."
             : "Only KAIST traffic uses KVPN. Other internet traffic uses your current network.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 4) {
            DelayRow(label: "KAIST", samples: snapshot.kaist)
            DelayRow(label: "Internet", samples: snapshot.internet)
        }
        .padding(.top, 2)
        Text(summary).font(.caption).foregroundStyle(.secondary)
    }

    private var summary: String {
        var parts: [String] = []
        if let traffic = snapshot.traffic {
            let format = ByteCountFormatter()
            parts.append("\(format.string(fromByteCount: Int64(traffic.received))) in, \(format.string(fromByteCount: Int64(traffic.sent))) out")
        }
        switch snapshot.interruptions {
        case 0: parts.append("no interruptions today")
        case 1: parts.append("1 interruption today (\(Self.duration(snapshot.longestGap)))")
        default: parts.append("\(snapshot.interruptions) interruptions today, longest \(Self.duration(snapshot.longestGap))")
        }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func duration(_ seconds: TimeInterval) -> String {
        seconds < 90 ? "\(Int(seconds.rounded())) s" : "\(Int((seconds / 60).rounded())) min"
    }
}

/// The links up to the first broken one, so the person sees where the way to KAIST stops.
struct PathChain: View {
    let links: [PathLink: Bool]

    var body: some View {
        let shown = PathLink.allCases.prefix { links[$0] == true } + PathLink.allCases.filter { links[$0] == false }.prefix(1)
        HStack(spacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, link in
                if index > 0 { Image(systemName: "chevron.compact.right").font(.caption2).foregroundStyle(.tertiary) }
                Label(link.title, systemImage: links[link] == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(links[link] == true ? Color.secondary : Color.red)
            }
        }
    }
}

/// One delay series: a label, the last hour as a line, and the latest value.
struct DelayRow: View {
    let label: String
    let samples: [DelaySample]

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Sparkline(values: samples.map(\.milliseconds)).frame(height: 16)
            Text(latest).font(.caption.monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
    }

    private var latest: String {
        guard let last = samples.last else { return "–" }
        guard let value = last.milliseconds else { return "no reply" }
        return "\(Int(value.rounded())) ms"
    }
}

/// A small line of delays. A missing reply is a red tick at the bottom.
struct Sparkline: View {
    let values: [Double?]

    var body: some View {
        GeometryReader { geometry in
            let measured = values.compactMap { $0 }
            let top = max(measured.max() ?? 1, 1) * 1.15
            let step = geometry.size.width / CGFloat(max(Statistics.sampleLimit - 1, 1))
            // Right-aligned: the newest sample is at the right edge.
            let offset = CGFloat(Statistics.sampleLimit - values.count) * step
            ZStack(alignment: .bottomLeading) {
                Path { path in
                    var started = false
                    for (index, value) in values.enumerated() {
                        guard let value else { started = false; continue }
                        let point = CGPoint(x: offset + CGFloat(index) * step,
                                            y: geometry.size.height * (1 - CGFloat(value / top)))
                        if started { path.addLine(to: point) } else { path.move(to: point); started = true }
                    }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    if value == nil {
                        Rectangle().fill(Color.red).frame(width: 2, height: 4)
                            .offset(x: offset + CGFloat(index) * step - 1)
                    }
                }
            }
        }
    }
}
