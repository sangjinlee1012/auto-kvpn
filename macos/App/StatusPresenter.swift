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

/// How a host frames the status view: the panel has a fixed width under the menu bar shield and the height of its
/// content, and the window can be made wider, which widens the history bar (STA-17).
enum StatusLayout: Equatable {
    case panel
    case window

    /// The panel's width, and the window's narrowest, in points.
    static let width: CGFloat = 420
    /// The status window's width when it first opens, in points.
    static let windowWidth: CGFloat = 460
    /// The window's shortest height, in points: the state, the history bar and the footer.
    static let windowMinHeight: CGFloat = 400
    /// The margin between the panel's or the window's edge and the status, in points, on the leading and trailing
    /// sides. A scroller sits inside it.
    static let margin: CGFloat = 20
    /// The room the panel leaves on the screen, in points: its arrow below the menu bar shield and a gap above the
    /// screen's bottom edge.
    static let panelScreenInset: CGFloat = 70
    /// The panel's tallest height on any screen is at least this, in points, so a very short screen still shows the
    /// state and the footer.
    static let panelShortestMaxHeight: CGFloat = 300
}

/// What the status view shows, shared by the panel and the window.
final class StatusModel: ObservableObject {
    @Published var snapshot: StatusSnapshot
    /// The panel's tallest height, from the screen it opens on. Below it the panel takes its content's height.
    /// The window's height is the person's.
    @Published var maxHeight = ScreenRoom.smallestVisibleHeight - StatusLayout.panelScreenInset
    @Published var period = HistoryPeriod.hour
    @Published var opening = 0
    @Published var showsRecentProblems = false
    /// The disclosure sections open and the history's selected time. The model holds them, not a view, so the
    /// panel and the window show the same, and they survive a refresh.
    @Published var openSections: Set<StatusSection> = []
    @Published var selectedTime: Date?

    init(_ snapshot: StatusSnapshot) { self.snapshot = snapshot }
}

/// The status: the card, then the update time and the Settings, Help and More actions controls.
struct StatusView: View {
    @ObservedObject var model: StatusModel
    @ObservedObject var preferences: DisplayPreferences
    let layout: StatusLayout
    let perform: (StatusCommand, StatusSnapshot) -> Void

    var body: some View {
        let shown = model.snapshot
        let content = VStack(spacing: 0) {
            // Each opening of the panel starts at the top. The window keeps its place when the panel opens.
            ScrollArea(margin: StatusLayout.margin, topRequest: layout == .panel ? model.opening : 0) {
                StatusCard(snapshot: shown, period: $model.period, showsRecentProblems: $model.showsRecentProblems,
                           openSections: $model.openSections, selectedTime: $model.selectedTime, perform: { perform($0, shown) })
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Updated \(ReadingFormat.time(shown.capturedAt, relativeTo: shown.capturedAt, seconds: true))")
                    Spacer()
                    Text("Statistics refresh every \(preferences.refreshInterval.rawValue) s")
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
            // The content's height up to what the screen leaves. The panel's hosting controller reports this size
            // as its preferred size, which the popover takes.
            content.frame(width: StatusLayout.width).frame(maxHeight: model.maxHeight)
        case .window:
            content.frame(minWidth: StatusLayout.width, maxWidth: .infinity, minHeight: StatusLayout.windowMinHeight,
                          maxHeight: .infinity)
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
        let panel = NSHostingController(rootView: view(.panel))
        // The popover follows the preferred size, which tracks the view's own size, so the panel always has the
        // height of its content within the screen (STA-17).
        panel.sizingOptions = [.preferredContentSize]
        popover.contentViewController = panel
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

    /// The panel's tallest height on a screen whose visible height is `visibleHeight`, in points.
    static func panelMaxHeight(visibleHeight: CGFloat) -> CGFloat {
        max(StatusLayout.panelShortestMaxHeight, visibleHeight - StatusLayout.panelScreenInset)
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
        let maxHeight = Self.panelMaxHeight(visibleHeight: window.screen?.visibleFrame.height ?? ScreenRoom.visibleHeight)
        if model.maxHeight != maxHeight { model.maxHeight = maxHeight }
        // The preferred size follows a layout, so the panel opens at its current content's size.
        popover.contentViewController?.view.layoutSubtreeIfNeeded()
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

    /// The status window, created once. It opens tall enough for its content with the sections closed, up to the
    /// screen's visible height (STA-17), can be resized and made wider, stays open behind other apps, and keeps the
    /// place and size the person gave it between launches.
    func makeWindow() -> NSWindow {
        if let window { return window }
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let room = NSWindow.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: StatusLayout.windowWidth,
                                                             height: ScreenRoom.visibleHeight), styleMask: style).height
        let size = NSSize(width: StatusLayout.windowWidth, height: min(room, windowContentHeight()))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: true)
        window.contentView = NSHostingView(rootView: view(.window))
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.title = model.snapshot.shield.label
        window.delegate = self
        window.center()
        // Restores the saved frame, if any, so the person's size wins, and saves each change.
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

    /// The height, in points, the status view needs at the window's first width to show everything without
    /// scrolling, as it is now, which is with its sections closed until the person opens one.
    func windowContentHeight() -> CGFloat {
        NSHostingView(rootView: view(.window).frame(width: StatusLayout.windowWidth).fixedSize(horizontal: false, vertical: true))
            .fittingSize.height
    }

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
