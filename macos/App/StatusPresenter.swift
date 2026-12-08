// The one status view, shown in the menu bar panel, the status window, or both (STA-11). Both hosts show one
// model, so they cannot disagree, a click in either acts through one check of what the person saw (STA-3), and
// statistics refresh only while one of them is visible (STA-2).
import AppKit
import Combine
import SwiftUI

/// What a click in the status view asks for.
enum StatusCommand: Equatable {
    /// A control of `Display.actions`, carrying what the person saw.
    case act(Action)
    /// A fix that opens a setting or a page.
    case fix(Fix)
    /// The fix of one readiness item, as the readiness line offered it (RDY-4).
    case readinessFix(Readiness.Item, Fix)
    case openSetup
    case settings
    case activity
    case recentProblems
    case help
    case about
    case quit
}

/// How a host frames the status view: the panel has a fixed width under the menu bar shield, and the window
/// can be made wider, which widens the history bar.
enum StatusLayout: Equatable {
    case panel
    case window

    /// The panel's width, and the window's narrowest, in points.
    static let width: CGFloat = 420
    /// The margin between the panel's or the window's edge and the status, in points, on the leading and trailing
    /// sides. A scroller sits inside it.
    static let margin: CGFloat = 20
}

/// What the status view shows, shared by the panel and the window.
final class StatusModel: ObservableObject {
    static let compactHeight: CGFloat = 560
    static let actionHeight: CGFloat = 640

    @Published var snapshot: StatusSnapshot
    /// The panel's height. The window's height is the person's.
    @Published var height = compactHeight
    @Published var period = HistoryPeriod.hour
    @Published var opening = 0
    @Published var showsRecentProblems = false

    init(_ snapshot: StatusSnapshot) { self.snapshot = snapshot }
}

/// The status: the card, then the update time and the Settings, Help and More actions controls.
struct StatusView: View {
    @ObservedObject var model: StatusModel
    @ObservedObject var preferences: DisplayPreferences
    let layout: StatusLayout
    /// The disclosure sections open when the view first appears. The app opens none, and the view pictures open
    /// one to show its content.
    var openSections: Set<StatusSection> = []
    let perform: (StatusCommand, StatusSnapshot) -> Void

    var body: some View {
        let shown = model.snapshot
        let content = VStack(spacing: 0) {
            // Each opening of the panel starts at the top.
            ScrollArea(margin: StatusLayout.margin, topRequest: model.opening) {
                StatusCard(snapshot: shown, period: $model.period, showsRecentProblems: $model.showsRecentProblems,
                           openSections: openSections, perform: { perform($0, shown) })
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Updated \(ReadingFormat.time(shown.capturedAt, relativeTo: shown.capturedAt, seconds: true))")
                    Spacer()
                    Text("Statistics every \(preferences.refreshInterval.rawValue) s")
                }.textRole(.liveNote).foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Button("Settings…") { perform(.settings, shown) }.keyboardShortcut(",").action(.borderless)
                    Button("Help") { perform(.help, shown) }.action(.borderless)
                    Spacer()
                    // ⌘Q belongs to the main menu's Quit, which asks first (STA-12).
                    Menu {
                        Button("About Auto KVPN") { perform(.about, shown) }
                        Divider()
                        Button("Quit and Disconnect") { perform(.quit, shown) }
                    } label: { Image(systemName: "ellipsis") }
                    .action(.borderless).fixedSize().accessibilityLabel("More actions")
                }
            }.padding(16)
        }
        .transaction { $0.animation = nil }
        switch layout {
        case .panel:
            content.frame(width: StatusLayout.width, height: model.height)
        case .window:
            content.frame(minWidth: StatusLayout.width, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        }
    }
}

/// Shows the status view in the menu bar panel and the status window, and carries out their clicks.
final class StatusPresenter: NSObject, NSPopoverDelegate, NSWindowDelegate {
    let popover = NSPopover()
    /// Created when first shown. Closing only hides it, so it keeps its size and scroll position.
    private(set) var window: NSWindow?
    private let readSnapshot: () -> StatusSnapshot
    private let prepare: () -> Void
    private let perform: (StatusCommand) -> Void
    private let staleAction: () -> Void
    private let confirmRenewal: (NSAlert) -> Bool
    private let closed: () -> Void
    private let preferences: DisplayPreferences
    let model: StatusModel
    private var availableHeight = StatusModel.actionHeight
    private var timer: Timer?
    private var preferenceChange: AnyCancellable?
    private var confirmingRenewal = false
    private(set) var panelShown = false
    private(set) var windowShown = false

    /// The window keeps its place and size between launches under this name.
    static let windowFrameName = "StatusWindow"

    var isOpen: Bool { panelShown || windowShown }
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
        model = StatusModel(readSnapshot())
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: view(.panel))
        preferenceChange = preferences.$refreshInterval.dropFirst().sink { [weak self] interval in
            self?.scheduleRefresh(interval)
        }
    }

    deinit { timer?.invalidate() }

    /// The one status view, framed for `layout`. Both hosts get it from here, with the same model and the same
    /// route for clicks.
    func view(_ layout: StatusLayout) -> StatusView {
        StatusView(model: model, preferences: preferences, layout: layout) { [weak self] command, snapshot in
            self?.activate(command, from: snapshot)
        }
    }

    // MARK: The panel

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
        model.showsRecentProblems = false
        model.opening += 1
        setShown(panel: true, window: windowShown)
    }

    func popoverWillClose(_ notification: Notification) {
        setShown(panel: false, window: windowShown)
    }

    // MARK: The window

    /// The status window, created once. It can be made wider, stays open behind other apps, and keeps its
    /// place between launches.
    func makeWindow() -> NSWindow {
        if let window { return window }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.contentView = NSHostingView(rootView: view(.window))
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.title = model.snapshot.shield.label
        window.delegate = self
        window.center()
        // Restores the saved frame, if any, and saves each change.
        window.setFrameAutosaveName(Self.windowFrameName)
        self.window = window
        return window
    }

    func showWindow() {
        let window = makeWindow()
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        windowDidShow()
    }

    /// Closing hides the window. The app and the connection keep running (STA-12).
    func closeWindow() { window?.performClose(nil) }

    /// The window became visible: it shows the current status and refreshes while visible.
    func windowDidShow() {
        guard !windowShown else { return }
        setShown(panel: panelShown, window: true)
    }

    func windowWillClose(_ notification: Notification) { setShown(panel: panelShown, window: false) }
    func windowDidMiniaturize(_ notification: Notification) { setShown(panel: panelShown, window: false) }
    func windowDidDeminiaturize(_ notification: Notification) { setShown(panel: panelShown, window: true) }

    // MARK: Updates

    /// One place for visibility: becoming visible reads the status and starts the refresh, and hiding both
    /// hosts stops it.
    private func setShown(panel: Bool, window: Bool) {
        let wasOpen = isOpen
        panelShown = panel
        windowShown = window
        if isOpen && !wasOpen {
            prepare()
            update()
            scheduleRefresh(preferences.refreshInterval)
        } else if isOpen {
            update()
        } else if wasOpen {
            timer?.invalidate()
            timer = nil
            closed()
        }
    }

    /// Push connection changes immediately. Timer ticks only copy readings, never request network work.
    func update() {
        guard isOpen else { return }
        let snapshot = readSnapshot()
        model.snapshot = snapshot
        window?.title = snapshot.shield.label
        sizePanel(for: snapshot)
    }

    /// The panel's height for `snapshot`: more room for instructions and recovery controls as soon as they
    /// appear.
    static func panelHeight(for snapshot: StatusSnapshot) -> CGFloat {
        let needsRoom = snapshot.shield.needsSetup || snapshot.display.connection == .actionRequired
            || (snapshot.display.connection != .connected && snapshot.display.problem != nil)
        return needsRoom ? StatusModel.actionHeight : StatusModel.compactHeight
    }

    /// Sizes the panel for `snapshot`, within the screen.
    private func sizePanel(for snapshot: StatusSnapshot) {
        let size = NSSize(width: StatusLayout.width, height: min(Self.panelHeight(for: snapshot), availableHeight))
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

    // MARK: Clicks

    /// A click retains its meaning if a background transition replaces its account or connection: a control acts
    /// only while the current display still offers the same action (STA-3).
    func activate(_ command: StatusCommand, from shown: StatusSnapshot) {
        let current = readSnapshot()
        let allowed: Bool
        switch command {
        case .act(.connect), .act(.disconnect), .act(.compareRoutes):
            // Always safe: the person's intent, or a request the machine coalesces.
            allowed = true
        case .act(.retryNow):
            allowed = shown.display.actions.contains(.retryNow) && current.display.actions.contains(.retryNow)
                && shown.display.problem == current.display.problem
        case .act(let action):
            allowed = shown.display.actions.contains(action) && current.display.actions.contains(action)
        case .fix(let fix):
            allowed = shown.display.problem == current.display.problem && current.display.fix == fix
        case .readinessFix(let item, let fix):
            allowed = shown.readiness?.fix(item) == fix && current.readiness?.fix(item) == fix
        default: allowed = true
        }
        guard allowed else { update(); staleAction(); return }
        switch command {
        case .act(.renewSession(let times)):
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
            guard readSnapshot().display.actions.contains(.renewSession(times)) else { update(); staleAction(); return }
        // The panel closes for what opens elsewhere. The window stays, as windows do.
        case .settings, .act(.enterCode), .help, .about, .quit, .activity, .fix, .openSetup: popover.performClose(nil)
        // macOS asks about notifications in its own dialog, and the panel shows the answer.
        case .readinessFix(_, let fix) where fix != .allowNotifications: popover.performClose(nil)
        default: break
        }
        perform(command)
        update()
    }
}
