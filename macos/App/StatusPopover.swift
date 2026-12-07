// A live menu-bar popover with a persistent SwiftUI view and visible-only statistics refresh.
import AppKit
import Combine
import SwiftUI

enum StatusCommand: Equatable {
    case fix(Fix)
    case enterCode
    case setupAction(SetupStep)
    case retry
    case connect
    case disconnect
    case renewSession(SessionTimes)
    case settings
    case activity
    case recentProblems
    case help
    case about
    case quit
    case compareRoutes
}

private final class StatusPopoverModel: ObservableObject {
    static let compactHeight: CGFloat = 560
    static let actionHeight: CGFloat = 640

    @Published var snapshot: StatusSnapshot
    @Published var height = compactHeight
    @Published var period = HistoryPeriod.hour
    @Published var opening = 0
    @Published var showsRecentProblems = false

    init(_ snapshot: StatusSnapshot) { self.snapshot = snapshot }
}

private struct StatusPopoverView: View {
    @ObservedObject var model: StatusPopoverModel
    @ObservedObject var preferences: DisplayPreferences
    let perform: (StatusCommand, StatusSnapshot) -> Void

    var body: some View {
        let shown = model.snapshot
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    StatusCard(snapshot: shown, period: $model.period, showsRecentProblems: $model.showsRecentProblems,
                               perform: { perform($0, shown) }).id("status-top")
                }
                .onReceive(model.$opening.dropFirst()) { _ in scroll.scrollTo("status-top", anchor: .top) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Updated \(ReadingFormat.time(shown.capturedAt, relativeTo: shown.capturedAt, seconds: true))")
                    Spacer()
                    Text("Statistics every \(preferences.refreshInterval.rawValue) s")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Button("Settings…") { perform(.settings, shown) }.keyboardShortcut(",")
                    Button("Help") { perform(.help, shown) }
                    Spacer()
                    Menu {
                        Button("About Auto KVPN") { perform(.about, shown) }
                        Divider()
                        Button("Quit and Disconnect") { perform(.quit, shown) }.keyboardShortcut("q")
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("More actions")
                }.buttonStyle(.borderless)
            }.padding(16)
        }
        .frame(width: 420, height: model.height)
        .transaction { $0.animation = nil }
    }
}

final class StatusPopover: NSObject, NSPopoverDelegate {
    let popover = NSPopover()
    private let readSnapshot: () -> StatusSnapshot
    private let prepare: () -> Void
    private let perform: (StatusCommand) -> Void
    private let staleAction: () -> Void
    private let confirmRenewal: (NSAlert) -> Bool
    private let closed: () -> Void
    private let preferences: DisplayPreferences
    private let model: StatusPopoverModel
    private var availableHeight = StatusPopoverModel.actionHeight
    private var timer: Timer?
    private var preferenceChange: AnyCancellable?
    private var confirmingRenewal = false
    private(set) var isOpen = false

    var snapshot: StatusSnapshot { model.snapshot }
    var refreshTimerInterval: TimeInterval? { timer?.timeInterval }

    init(preferences: DisplayPreferences, readSnapshot: @escaping () -> StatusSnapshot,
         perform: @escaping (StatusCommand) -> Void, staleAction: @escaping () -> Void,
         confirmRenewal: @escaping (NSAlert) -> Bool = { alert in
             NSApp.activate(ignoringOtherApps: true)
             return alert.runModal() == .alertSecondButtonReturn
         },
         prepare: @escaping () -> Void = {}, closed: @escaping () -> Void = {}) {
        self.preferences = preferences
        self.readSnapshot = readSnapshot
        self.prepare = prepare
        self.perform = perform
        self.staleAction = staleAction
        self.confirmRenewal = confirmRenewal
        self.closed = closed
        model = StatusPopoverModel(readSnapshot())
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: StatusPopoverView(model: model, preferences: preferences) { [weak self] command, snapshot in
            self?.activate(command, from: snapshot)
        })
        preferenceChange = preferences.$refreshInterval.dropFirst().sink { [weak self] interval in
            self?.scheduleRefresh(interval)
        }
    }

    deinit { timer?.invalidate() }

    func toggle(from button: NSView) {
        if popover.isShown { popover.performClose(nil); return }
        _ = show(from: button)
    }

    /// Bring the current status forward without closing a panel that is already open.
    func show(from button: NSView) -> Bool {
        guard let window = button.window else { return false }
        if popover.isShown {
            popover.contentViewController?.view.window?.makeKey()
            return true
        }
        availableHeight = max(300, (window.screen?.visibleFrame.height ?? 800) - 70)
        sizePanel(for: model.snapshot)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        return popover.isShown
    }

    func popoverWillShow(_ notification: Notification) {
        isOpen = true
        model.showsRecentProblems = false
        prepare()
        update()
        model.opening += 1
        scheduleRefresh(preferences.refreshInterval)
    }

    func popoverWillClose(_ notification: Notification) {
        isOpen = false
        timer?.invalidate()
        timer = nil
        closed()
    }

    /// Push connection changes immediately. Timer ticks only copy readings, never request network work.
    func update() {
        guard isOpen else { return }
        let snapshot = readSnapshot()
        model.snapshot = snapshot
        sizePanel(for: snapshot)
    }

    /// Give instructions and recovery controls more room as soon as they appear.
    private func sizePanel(for snapshot: StatusSnapshot) {
        let needsRoom = snapshot.shield.needsSetup || snapshot.connection == .actionRequired
            || (snapshot.connection != .connected && snapshot.problem != nil)
        let preferred = needsRoom ? StatusPopoverModel.actionHeight : StatusPopoverModel.compactHeight
        let size = NSSize(width: 420, height: min(preferred, availableHeight))
        if model.height != size.height { model.height = size.height }
        if popover.contentSize != size { popover.contentSize = size }
    }

    private func scheduleRefresh(_ interval: DisplayRefreshInterval) {
        timer?.invalidate()
        timer = nil
        guard isOpen else { return }
        timer = Controller.scheduleTimer(interval: TimeInterval(interval.rawValue), repeats: true) { [weak self] _ in self?.update() }
        timer?.tolerance = 0.2
    }

    /// A click retains its meaning if a background transition replaces its account or connection.
    func activate(_ command: StatusCommand, from shown: StatusSnapshot) {
        let current = readSnapshot()
        // Each action carries what the person saw: the problem, the code prompt, the verified sign-in or the session.
        let sameCodePrompt = current.codePrompt != nil && shown.codePrompt == current.codePrompt
        let allowed: Bool
        switch command {
        case .fix(let fix):
            allowed = shown.problem == current.problem && current.problem?.fix == fix
                && (fix != .enterCode || sameCodePrompt)
                && (fix != .replaceSession || (current.consentSignIn != nil && shown.consentSignIn == current.consentSignIn))
        case .enterCode: allowed = sameCodePrompt
        case .retry: allowed = shown.retryAvailable && current.retryAvailable && shown.problem == current.problem
        case .renewSession(let times):
            allowed = shown.renewal == times && current.renewal == times
        case .setupAction(let step):
            allowed = shown.setup?.action(for: step) != nil
                && shown.setup?.action(for: step) == current.setup?.action(for: step)
        default: allowed = true
        }
        guard allowed else { update(); staleAction(); return }
        switch command {
        case .renewSession(let times):
            guard confirmingRenewal == false else { return }
            confirmingRenewal = true
            defer { confirmingRenewal = false }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Renew KVPN Session?"
            alert.informativeText = "Starts a new session now. SSH connections and transfers through KVPN may be interrupted. "
                + "KAIST may request a new verification code."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Renew Session")
            guard confirmRenewal(alert) else { return }
            guard readSnapshot().renewal == times else { update(); staleAction(); return }
        case .settings, .enterCode, .help, .about, .quit, .activity: popover.performClose(nil)
        case .setupAction(let step) where step != .alerts: popover.performClose(nil)
        case .fix(let fix) where fix != .replaceSession && fix != .restartReplacement: popover.performClose(nil)
        default: break
        }
        perform(command)
        update()
    }
}
