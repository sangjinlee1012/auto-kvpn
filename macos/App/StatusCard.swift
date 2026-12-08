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
    /// The readiness list Setup shows, of which the panel shows the summary line (RDY-4).
    var readiness: Readiness?
    var installationComplete = false
    var requested = false
    var recentProblems = RecentProblems.loading

    init(display: Display, capturedAt: Date = Date()) {
        self.display = display
        self.capturedAt = capturedAt
    }

    var shield: ShieldStatus { ShieldStatus(connection: display.connection, missingSetup: readiness?.connectBlocker != nil) }
}

/// A shield can be updated without reading the visible panel's statistics.
struct ShieldStatus {
    let connection: Connection
    let missingSetup: Bool

    /// Only Off can need Setup: a requested connection shows a missing helper or password as its own problem.
    var needsSetup: Bool { connection == .off && missingSetup }
    private var displayedConnection: Connection { needsSetup ? .actionRequired : connection }
    var title: String { needsSetup ? "Setup required" : connection.title }
    /// "Auto KVPN: Connected": the shield's accessibility label and the status window's title (STA-11).
    var label: String { "Auto KVPN: \(title)" }
    var symbol: String { displayedConnection.symbol }
    var tint: Color { displayedConnection.tint }

    func menuBarImage(style: StatusIconStyle) -> NSImage? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) else { return nil }
        if style == .color, let color = displayedConnection.statusColor {
            // The filled shield and lock occupy separate symbol layers. Both colors resolve for the menu bar's own
            // appearance when the shield is drawn, not the Appearance setting's (STA-14).
            let palette: [NSColor] = displayedConnection == .connected ? [Palette.Drawing.shieldLock, color] : [color]
            if let colored = image.withSymbolConfiguration(.init(paletteColors: palette)) {
                colored.isTemplate = false
                return colored
            }
        }
        image.isTemplate = true
        return image
    }

    /// The app icon with the state's shield on a round badge in its lower right corner (STA-1). The badge is
    /// white, so the shield keeps one look on any Dock background, and it is drawn in the light appearance whatever
    /// the Appearance setting (STA-14). Monochrome draws the shield in black.
    func dockImage(base: NSImage, style: StatusIconStyle) -> NSImage {
        let color = style == .color ? displayedConnection.statusColor : nil
        let palette: [NSColor] = color.map { displayedConnection == .connected ? [Palette.Drawing.shieldLock, $0] : [$0] }
            ?? [Palette.Drawing.dockMonochrome]
        let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 200, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: palette)))
        let size = NSSize(width: 512, height: 512)
        let image = NSImage(size: size, flipped: false) { bounds in
            base.draw(in: bounds)
            let badge = NSRect(x: bounds.width * 0.5, y: bounds.height * 0.02, width: bounds.width * 0.48, height: bounds.height * 0.48)
            // The Dock draws the icon again whenever it likes, so the appearance is set for each drawing.
            Palette.Drawing.dockAppearance.performAsCurrentDrawingAppearance {
                Palette.Drawing.dockBadge.setFill()
                NSBezierPath(ovalIn: badge).fill()
                Palette.Drawing.dockBadgeOutline.setStroke()
                let outline = NSBezierPath(ovalIn: badge.insetBy(dx: 2, dy: 2))
                outline.lineWidth = 4
                outline.stroke()
                if let symbol {
                    // Fit the symbol in 60 % of the badge, keeping its proportions.
                    let scale = min(badge.width * 0.6 / symbol.size.width, badge.height * 0.6 / symbol.size.height)
                    let drawn = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                    symbol.draw(in: NSRect(x: badge.midX - drawn.width / 2, y: badge.midY - drawn.height / 2,
                                           width: drawn.width, height: drawn.height))
                }
            }
            return true
        }
        image.accessibilityDescription = label
        return image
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
            traffic = Statistics.traffic(interface: interface)
        }
        requested = controller.settings.desired
    }
}

extension Connection {
    /// A filled lock shield means the latest KAIST probe through this tunnel succeeded.
    var symbol: String {
        switch self {
        case .off: return "shield"
        case .connecting: return "shield.lefthalf.filled"
        // An outlined lock: a session, not yet verified, replacing the one that ended.
        case .renewing: return "lock.shield"
        case .waiting: return "shield.slash"
        case .actionRequired: return "exclamationmark.shield"
        case .connected: return "lock.shield.fill"
        }
    }

    /// The state's color in the menu bar shield and on the Dock badge. The other states draw as a template.
    var statusColor: NSColor? {
        switch self {
        case .connected: return Palette.Drawing.connected
        case .actionRequired: return Palette.Drawing.attention
        case .waiting, .connecting, .renewing, .off: return nil
        }
    }

    /// The state's color in the status view's title.
    var tint: Color {
        switch self {
        case .connected: return Palette.connected
        case .actionRequired: return Palette.attention
        case .waiting, .connecting, .renewing, .off: return Palette.neutral
        }
    }
}

struct StatusCard: View {
    let snapshot: StatusSnapshot
    @Binding var period: HistoryPeriod
    @Binding var showsRecentProblems: Bool
    let perform: (StatusCommand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            connectionSection.padding(.bottom, 12)
            Divider()
            historySection.padding(.vertical, 16)
            Divider()
            StatusDisclosure(title: "Performance") {
                PerformanceDetails(snapshot: snapshot, period: period) { perform(.act(.compareRoutes)) }
            }
            Divider()
            StatusDisclosure(title: "Connection Details") {
                ConnectionDetails(snapshot: snapshot)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(snapshot.shield.title, systemImage: snapshot.shield.symbol)
                    .font(.title3.weight(.semibold)).foregroundStyle(snapshot.shield.tint)
                Spacer()
                if disconnectInHeader { Button("Disconnect") { perform(.act(.disconnect)) } }
            }
            if snapshot.installationComplete {
                Text("Installation complete").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                if snapshot.shield.needsSetup, let blocker = snapshot.readiness?.connectBlocker {
                    Text(blocker.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if display.connection == .connected {
                    // A Keychain warning on the working tunnel is the password item's problem, in the readiness
                    // line below (D2).
                    if let expiry = snapshot.renewsAt {
                        renewalRow(expiry)
                    }
                    Text(snapshot.routes == .full ? "All IPv4 traffic through KVPN"
                         : snapshot.routes == .split ? "KAIST traffic only" : "Routing information unavailable")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(snapshot.installationComplete && display.connection == .off ? "Choose Connect when you’re ready." : display.sentence)
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    if snapshot.installationComplete && display.connection == .connecting {
                        Text("Any confirmation you need to complete appears here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let retry = display.retryAt {
                        Text(retry > snapshot.capturedAt
                             ? "Automatic retry in \(ReadingFormat.duration(retry.timeIntervalSince(snapshot.capturedAt)))"
                             : "Automatic retry is due. Checking the connection…")
                            .font(.callout.monospacedDigit()).fontWeight(.medium)
                    }
                    if let deadline = display.deadline {
                        // Update just this deadline while it is visible, independently of statistics.
                        TimelineView(.periodic(from: snapshot.capturedAt, by: 1)) { clock in
                            Text(deadline.countdown(at: clock.date))
                                .font(.callout.monospacedDigit()).fontWeight(.medium)
                        }
                    }
                    if !display.links.isEmpty { PathChain(links: display.links) }
                }
            }
            if !disconnectInHeader { connectionActions }
            if let readiness = snapshot.readiness { readinessLine(readiness) }
        }
    }

    private func renewalRow(_ expiry: Date) -> some View {
        HStack(spacing: 8) {
            Text(expiry > snapshot.capturedAt
                 ? "Renews at \(time(expiry)) · \(ReadingFormat.duration(expiry.timeIntervalSince(snapshot.capturedAt))) left"
                 : "Session expiry reached. Auto KVPN signs in again when KAIST closes it.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let times = display.renewableSession {
                Button("Renew Session…") { perform(.act(.renewSession(times))) }
                    .fixedSize()
            }
        }
    }

    private var display: Display { snapshot.display }

    private var disconnectInHeader: Bool {
        display.connection == .connected && !snapshot.shield.needsSetup && display.actions.contains(.disconnect)
    }

    private var connectionActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let fix = display.fix, fix == .replaceSession || fix == .restartReplacement {
                HStack(spacing: 12) {
                    fixButton(fix)
                    requestButtons
                }
            } else {
                if let fix = display.fix {
                    fixButton(fix)
                }
                // A typed code is offered beside a Messages fix too.
                if let prompt = display.codePrompt, display.fix != .enterCode {
                    Button(Fix.enterCode.title) { perform(.act(.enterCode(prompt))) }
                }
                HStack(spacing: 12) { requestButtons }
            }
        }.controlSize(.regular)
    }

    /// A fix that is a control of the machine sends its action, so it acts on the state the person saw.
    private func fixButton(_ fix: Fix) -> some View {
        Button(fix.title) { perform(display.action(for: fix).map(StatusCommand.act) ?? .fix(fix)) }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder private var requestButtons: some View {
        if display.actions.contains(.retryNow) && !snapshot.shield.needsSetup { Button("Retry Now") { perform(.act(.retryNow)) } }
        if display.actions.contains(.disconnect) { Button("Disconnect") { perform(.act(.disconnect)) } }
        else if display.actions.contains(.connect) && snapshot.readiness?.readyToConnect ?? true {
            Button("Connect") { perform(.act(.connect)) }.buttonStyle(.borderedProminent)
        }
    }

    /// RDY-4: one line, "Ready" or the problems, with the one problem's fix or Open Setup. Never a second list.
    private func readinessLine(_ readiness: Readiness) -> some View {
        HStack {
            Text(readiness.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            switch readiness.lineAction {
            case .fix(let item, let fix)?:
                Button(fix.title) { perform(.readinessFix(item, fix)) }
                    .controlSize(.small).buttonStyle(.borderedProminent)
            case .openSetup?:
                Button("Open Setup") { perform(.openSetup) }.controlSize(.small)
            case nil:
                EmptyView()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Readiness")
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
        .background(Palette.panelFill, in: RoundedRectangle(cornerRadius: 6))
    }

    private func time(_ date: Date) -> String { ReadingFormat.time(date, relativeTo: snapshot.capturedAt) }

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
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).frame(width: 10)
                        .accessibilityHidden(true)
                    Text(title).font(.headline)
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
