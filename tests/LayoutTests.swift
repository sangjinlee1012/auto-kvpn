// The windows and the panel are sized by their content: every Settings tab with a natural height, and the status
// view in every state, show all their content without scrolling on the smallest screen they are laid out for.
// The views are hosted offscreen exactly as the app hosts them, and AppKit's own scroll views and tab view say
// whether anything is cut off. Fixtures never start a VPN or read personal settings.
import AppKit
import SwiftUI
import Testing
@testable import KVPNCore

@MainActor @Suite(.serialized)
struct LayoutTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let account = Account(username: "synthetic", realm: "KAIST Members")
    /// A point of rounding between a scroll view's content and its visible part is no overflow.
    private let rounding: CGFloat = 0.5

    /// Every scroll view under `view`, with how much taller its content is than its visible part, in points.
    private func overflows(in view: NSView) -> [CGFloat] {
        var found: [CGFloat] = []
        if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor, let document = scroll.documentView {
            found.append(document.frame.height - scroll.contentView.bounds.height)
        }
        for subview in view.subviews { found += overflows(in: subview) }
        return found
    }

    private func tabView(in view: NSView) -> NSTabView? {
        if let tabs = view as? NSTabView { return tabs }
        return view.subviews.lazy.compactMap { tabView(in: $0) }.first
    }

    private func preferences(_ name: String) -> DisplayPreferences {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return DisplayPreferences(defaults: defaults)
    }

    /// General, Setup and Account each give the Settings window their own height on the smallest screen, and the
    /// window shows the whole tab: its page does not scroll and the tab view, its tab bar included, lies inside the
    /// window's content.
    /// Checks STA-17.
    @Test func eachSettingsTabFitsItsWindow() throws {
        _ = NSApplication.shared
        var settings = AccountSettings(username: "synthetic")
        settings.desired = false
        let controller = Controller(settings: settings, observesSystem: false)
        // The tallest Setup: a problem with its fix, an item still checking, the test notification's button and
        // the installation note.
        let checks = SetupChecks(password: { _ in true }, messages: { $0(.unreadable(.permission)) },
                                 notifications: { $0(.enabled) })
        let model = SetupModel(controller: controller, checks: checks, appVersion: applicationVersion)
        model.installationComplete = true
        model.refresh()
        let store = ActivityStore(path: FileManager.default.temporaryDirectory
            .appendingPathComponent("LayoutTests-\(UUID().uuidString).sqlite3").path)
        let window = SettingsLayout.makeWindow(model: model, preferences: preferences("AutoKVPN.LayoutTests.Settings"),
                                               activityStore: store, visibleHeight: ScreenRoom.smallestVisibleHeight)
        let content = try #require(window.contentView)
        var heights: [String: CGFloat] = [:]
        for tab in ["general", "setup", "account"] {
            model.tab = tab
            // SwiftUI applies the change on the run loop, and the window then takes the tab's size.
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.updateConstraintsIfNeeded()
            window.layoutIfNeeded()
            let tabs = try #require(tabView(in: content))
            let frame = tabs.convert(tabs.bounds, to: content)
            #expect(content.bounds.contains(frame), "The \(tab) tab view, \(frame), lies outside the window's content, \(content.bounds).")
            let cutOff = overflows(in: content).filter { $0 > rounding }
            #expect(cutOff.isEmpty, "The \(tab) tab scrolls by \(cutOff) points in a window of \(content.bounds.size).")
            #expect(content.bounds.height <= SettingsLayout.maxContentHeight(visibleHeight: ScreenRoom.smallestVisibleHeight))
            heights[tab] = content.bounds.height
        }
        // The window takes each tab's own height, not one height for all.
        #expect(Set(heights.values).count == heights.count, "Tab heights: \(heights)")
    }

    /// The status panel in every state the view pictures show, with its sections closed, takes its content's height
    /// within the smallest screen and does not scroll. The status window opens tall enough for the same content.
    /// Checks STA-17.
    @Test func theStatusFitsThePanelAndTheWindowInEveryState() throws {
        _ = NSApplication.shared
        let preferences = preferences("AutoKVPN.LayoutTests.Status")
        var current = StatusSnapshot(display: Display(machine(nil), at: now), capturedAt: now)
        let presenter = StatusPresenter(preferences: preferences, readSnapshot: { current }, perform: { _ in }, staleAction: {})
        presenter.model.maxHeight = StatusPresenter.panelMaxHeight(visibleHeight: ScreenRoom.smallestVisibleHeight)
        let panel = try #require(presenter.popover.contentViewController)
        let host = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        host.contentView = panel.view
        for (name, shown) in states() {
            current = shown
            presenter.model.snapshot = shown
            panel.view.layoutSubtreeIfNeeded()
            // The size the popover takes, given to the view as the popover gives it.
            let size = panel.preferredContentSize
            #expect(size.width == StatusLayout.width)
            #expect(size.height < presenter.model.maxHeight, "\(name) needs the whole screen: \(size.height) points.")
            panel.view.setFrameSize(size)
            panel.view.layoutSubtreeIfNeeded()
            let cutOff = overflows(in: panel.view).filter { $0 > rounding }
            #expect(cutOff.isEmpty, "\(name) scrolls by \(cutOff) points in a panel of \(size).")
        }

        // The window of the tallest state, with no frame saved by an earlier run of the tests.
        current = try #require(states().first { $0.0 == "action required, widest row" }).1
        presenter.model.snapshot = current
        NSWindow.removeFrame(usingName: StatusPresenter.windowFrameName)
        let window = presenter.makeWindow()
        let content = try #require(window.contentView)
        let room = window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: 1, height: ScreenRoom.visibleHeight)).height
        #expect(content.bounds.height == min(room, presenter.windowContentHeight()))
        content.layoutSubtreeIfNeeded()
        if presenter.windowContentHeight() <= room {
            let cutOff = overflows(in: content).filter { $0 > rounding }
            #expect(cutOff.isEmpty, "The window scrolls by \(cutOff) points at \(content.bounds.size).")
        }
        window.close()
    }

    /// A machine in `phase`, requested and holding the password, or off without a phase.
    private func machine(_ phase: Phase?) -> Machine {
        var machine = Machine(requested: phase != nil, account: account, build: applicationVersion, at: now)
        guard let phase else {
            machine.connection = .off(Off())
            return machine
        }
        var request = Requested(phase: phase)
        request.credential = .held
        machine.connection = .requested(request)
        return machine
    }

    private func signingIn(_ step: SignInStep) -> Phase {
        .signingIn(SignIn(id: WorkID(value: 7), startedAt: now.addingTimeInterval(-40),
                          deadline: now.addingTimeInterval(SignIn.attemptLength - 40), step: step))
    }

    /// Every readiness item ready, with `problem` in place of its item.
    private func readiness(_ problem: (Readiness.Item, Readiness.State)? = nil) -> Readiness {
        var states: [Readiness.Item: Readiness.State] = [
            .helper: .ready("Installed and running."), .password: .ready("synthetic, KAIST Members."),
            .messagesAccess: .ready("Full Disk Access is on."), .kaistTexts: .ready("Last KVPN text received 9 h ago."),
            .notifications: .ready("Alerts on."), .automaticSMS: .ready("On."),
        ]
        if let problem { states[problem.0] = problem.1 }
        return Readiness(states: states)
    }

    /// The states of the view pictures: each with its readiness line, and the connected state with an hour of
    /// history, a recovery and marks, so every line of the history section shows.
    private func states() -> [(String, StatusSnapshot)] {
        let network = TunnelNetwork(interface: "utun7", address: "10.1.2.3", dns: ["192.0.2.53"], routes: .split)
        let connected = Phase.connected(Connected(tunnel: TransportID(startedAt: now.addingTimeInterval(-3600)), network: network,
                                                  since: now.addingTimeInterval(-50 * 60), probe: KAISTProbe()))
        let codeWait = { (entry: CodeEntry) in
            self.signingIn(.awaitingCode(CodeWait(deadline: self.now.addingTimeInterval(SignIn.attemptLength - 40),
                                                  prompt: WorkID(value: 8), textDueAt: self.now.addingTimeInterval(-10), entry: entry)))
        }
        var history = Statistics(startedAt: now.addingTimeInterval(-70 * 60))
        for minute in stride(from: -55.0, through: 0, by: 0.5) {
            let recovering = (-31.0 ..< -30).contains(minute)
            let needsAction = (-12.0 ..< -10).contains(minute)
            history.update(connected: !recovering && !needsAction, requested: true, awake: true, needsAttention: needsAction,
                           at: now.addingTimeInterval(minute * 60))
        }
        history.recordMarks([HistoryMark(time: now.addingTimeInterval(-31 * 60), kind: .problem(.kaistSilent))], at: now)
        let notificationsOff = Readiness.Shortfall(label: "Notifications off",
            detail: "Allow notifications to get an alert when Auto KVPN needs your attention.", fix: .allowNotifications)
        let passwordMissing = Readiness.Shortfall(label: "KAIST password", detail: "KAIST account not saved.", fix: .account)
        let cases: [(String, Machine, Readiness, Statistics)] = [
            ("off", machine(nil), readiness(), Statistics(startedAt: now)),
            ("setup required", machine(nil), readiness((.password, .problem(passwordMissing))), Statistics(startedAt: now)),
            ("connecting", machine(signingIn(.started)), readiness(), Statistics(startedAt: now)),
            ("waiting", machine(.waiting(Waiting(problem: .internetUnreachable(service: "Wi-Fi"), retryAt: now.addingTimeInterval(20)))),
             readiness(), Statistics(startedAt: now)),
            ("action required, late text", machine(codeWait(.automatic(late: true))), readiness(), Statistics(startedAt: now)),
            ("action required, widest row", machine(codeWait(.manual(unreadable: .permission))), readiness(), Statistics(startedAt: now)),
            ("replace session", machine(signingIn(.awaitingConsent(Consent(deadline: now.addingTimeInterval(200))))), readiness(),
             Statistics(startedAt: now)),
            ("connected, readiness problem", machine(connected), readiness((.notifications, .problem(notificationsOff))),
             Statistics(startedAt: now)),
            ("connected with history", machine(connected), readiness(), history),
        ]
        return cases.map { name, machine, readiness, statistics in
            var snapshot = StatusSnapshot(display: Display(machine, at: now), capturedAt: now)
            snapshot.readiness = readiness
            snapshot.statistics = statistics
            snapshot.recentProblems = .available([])
            if case .requested = machine.connection { snapshot.requested = true }
            if snapshot.display.connection == .connected {
                snapshot.address = network.address
                snapshot.renewsAt = now.addingTimeInterval(7 * 3600)
                snapshot.routes = network.routes
            }
            return (name, snapshot)
        }
    }
}
