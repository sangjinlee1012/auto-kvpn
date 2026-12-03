// Stable native menu ownership. Snapshot refresh never detaches or resizes a visible hosting view.
import AppKit
import SwiftUI

enum MenuCommand: Equatable {
    case fix(Fix)
    case enterCode
    case setup
    case retry
    case connect
    case disconnect
    case settings
    case help
    case about
    case quit
    case compareRoutes
}

private final class MenuInvocation: NSObject {
    let command: MenuCommand
    let generation: Int
    let finding: Finding?

    init(_ command: MenuCommand, snapshot: StatusSnapshot) {
        self.command = command
        generation = snapshot.actionGeneration
        finding = snapshot.finding
    }

    func isCurrent(_ snapshot: StatusSnapshot) -> Bool {
        switch command {
        case .fix(let fix):
            return generation == snapshot.actionGeneration && finding == snapshot.finding && snapshot.finding?.fix == fix
        case .enterCode:
            return generation == snapshot.actionGeneration && snapshot.awaitingCode
        case .retry:
            return generation == snapshot.actionGeneration && snapshot.requested && [.waiting, .actionRequired].contains(snapshot.connection)
        default: return true
        }
    }
}

private final class StatusMenuModel: ObservableObject {
    @Published var snapshot: StatusSnapshot
    @Published var height: CGFloat = 400
    @Published var period = HistoryPeriod.hour
    @Published var opening = 0

    init(_ snapshot: StatusSnapshot) { self.snapshot = snapshot }
}

/// The viewport remains the same size during tracking. Long errors and expanded details scroll inside it.
private struct StatusMenuView: View {
    @ObservedObject var model: StatusMenuModel
    let update: () -> Void
    let compare: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    StatusCard(snapshot: model.snapshot, period: $model.period, compare: compare).id("status-top")
                }.onReceive(model.$opening.dropFirst()) { _ in scroll.scrollTo("status-top", anchor: .top) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Snapshot \(ReadingFormat.time(model.snapshot.capturedAt, relativeTo: model.snapshot.capturedAt, seconds: true))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Update Info", action: update).controlSize(.small)
                        .help("Show the latest collected readings without closing the menu. This does not run extra network checks.")
                }
                Text("Updates when opened or refreshed · checks about every minute")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }.frame(width: 380, height: model.height)
    }
}

final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let readSnapshot: () -> StatusSnapshot
    private let prepareSnapshot: () -> Void
    private let perform: (MenuCommand) -> Void
    private let staleAction: () -> Void
    private let model: StatusMenuModel
    private var hosting: NSHostingView<StatusMenuView>!
    private let fixItem = NSMenuItem()
    private let codeItem = NSMenuItem()
    private let setupItem = NSMenuItem()
    private let retryItem = NSMenuItem()
    private let connectionItem = NSMenuItem()
    private(set) var isOpen = false

    var snapshot: StatusSnapshot { model.snapshot }

    init(readSnapshot: @escaping () -> StatusSnapshot, perform: @escaping (MenuCommand) -> Void,
         staleAction: @escaping () -> Void, prepareSnapshot: @escaping () -> Void = {}) {
        self.readSnapshot = readSnapshot
        self.prepareSnapshot = prepareSnapshot
        self.perform = perform
        self.staleAction = staleAction
        model = StatusMenuModel(readSnapshot())
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        hosting = NSHostingView(rootView: StatusMenuView(model: model, update: { [weak self] in self?.updateInfo() }, compare: { [weak self] in
            self?.perform(.compareRoutes)
            self?.updateInfo()
        }))
        let header = NSMenuItem()
        header.view = hosting
        menu.addItem(header)
        menu.addItem(.separator())
        for row in [fixItem, codeItem, setupItem, retryItem, connectionItem] { menu.addItem(row) }
        menu.addItem(.separator())
        add("Settings…", .settings, key: ",")
        add("Auto KVPN Help", .help)
        add("About Auto KVPN", .about)
        menu.addItem(.separator())
        add("Quit and Disconnect", .quit, key: "q")
        updateInfo()
        sizeBeforeOpening()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isOpen else { return }
        prepareSnapshot()
        model.opening += 1
        updateInfo()
        sizeBeforeOpening()
    }

    func menuWillOpen(_ menu: NSMenu) { isOpen = true }
    func menuDidClose(_ menu: NSMenu) { isOpen = false }

    /// Explicitly copy current readings and update existing native actions. No networking, reparenting or resizing.
    func updateInfo() {
        let snapshot = readSnapshot()
        model.snapshot = snapshot
        configure(fixItem, snapshot.finding?.fix?.title ?? "Resolve Issue", snapshot.finding?.fix.map(MenuCommand.fix), snapshot)
        configure(codeItem, Fix.enterCode.title, snapshot.awaitingCode && snapshot.finding?.fix != .enterCode ? .enterCode : nil, snapshot)
        configure(setupItem, "Finish Setup…", snapshot.setup != nil ? .setup : nil, snapshot)
        configure(retryItem, "Retry Now", snapshot.requested && [.waiting, .actionRequired].contains(snapshot.connection) ? .retry : nil, snapshot)
        configure(connectionItem, snapshot.needsDisconnect ? "Disconnect" : "Connect", snapshot.needsDisconnect ? .disconnect : .connect, snapshot)
        hosting?.needsLayout = true
        hosting?.needsDisplay = true
    }

    private func sizeBeforeOpening() {
        // AppKit does not support resizing custom menu views while the menu tracks the pointer.
        let preferred: CGFloat = snapshot.requested || snapshot.statistics.firstConnectedAt != nil ? 470 : 230
        let available = (NSScreen.main?.visibleFrame.height ?? 800) - 230
        model.height = min(preferred, max(180, available))
        hosting.frame = NSRect(x: 0, y: 0, width: 380, height: model.height)
        hosting.layoutSubtreeIfNeeded()
    }

    private func configure(_ row: NSMenuItem, _ title: String, _ command: MenuCommand?, _ snapshot: StatusSnapshot) {
        row.title = title
        row.target = self
        row.action = #selector(activate(_:))
        row.isHidden = command == nil
        row.isEnabled = command != nil
        row.representedObject = command.map { MenuInvocation($0, snapshot: snapshot) }
    }

    private func add(_ title: String, _ command: MenuCommand, key: String = "") {
        let row = NSMenuItem(title: title, action: #selector(activate(_:)), keyEquivalent: key)
        row.target = self
        row.representedObject = MenuInvocation(command, snapshot: snapshot)
        menu.addItem(row)
    }

    @objc private func activate(_ row: NSMenuItem) {
        guard let invocation = row.representedObject as? MenuInvocation else { return }
        guard invocation.isCurrent(readSnapshot()) else { staleAction(); return }
        // Connect and Disconnect keep the meaning of the label the person chose, even after a background change.
        perform(invocation.command)
    }
}
