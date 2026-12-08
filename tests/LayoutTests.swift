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

    /// The visible scroll views under `view` whose content fits but which still bounce under a trackpad or a wheel,
    /// which moves content that has nowhere to scroll.
    private func bouncingWhileFitting(in view: NSView) -> [NSScrollView] {
        var found: [NSScrollView] = []
        if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor, let document = scroll.documentView,
           document.frame.height <= scroll.contentView.bounds.height + rounding, scroll.verticalScrollElasticity != .none {
            found.append(scroll)
        }
        for subview in view.subviews { found += bouncingWhileFitting(in: subview) }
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
    @Test func eachSettingsTabFitsItsWindow() async throws {
        _ = NSApplication.shared
        var settings = AccountSettings(username: "synthetic")
        settings.desired = false
        let controller = Controller(settings: settings, observesSystem: false)
        // The tallest Setup: a problem with its fix, an item still checking, the test notification's button and
        // the installation note.
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.unreadable(.permission)) },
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
            // SwiftUI applies the change on the run loop, and the window then takes the tab's size. A suspension lets
            // the run loop turn without holding the main queue from other suites.
            try await Task.sleep(nanoseconds: 100_000_000)
            window.updateConstraintsIfNeeded()
            window.layoutIfNeeded()
            let tabs = try #require(tabView(in: content))
            let frame = tabs.convert(tabs.bounds, to: content)
            #expect(content.bounds.contains(frame), "The \(tab) tab view, \(frame), lies outside the window's content, \(content.bounds).")
            let cutOff = overflows(in: content).filter { $0 > rounding }
            #expect(cutOff.isEmpty, "The \(tab) tab scrolls by \(cutOff) points in a window of \(content.bounds.size).")
            #expect(bouncingWhileFitting(in: content).isEmpty, "The \(tab) tab fits but bounces when scrolled.")
            #expect(content.bounds.height <= SettingsLayout.maxContentHeight(visibleHeight: ScreenRoom.smallestVisibleHeight))
            heights[tab] = content.bounds.height
        }
        // The window takes each tab's own height, not one height for all.
        #expect(Set(heights.values).count == heights.count, "Tab heights: \(heights)")

        // Account at its tallest: a saved password that needs permission leads with Allow Keychain Access, and the
        // form follows under its own heading.
        let locked = SetupModel(controller: controller, checks: SetupChecks(
            password: { _ in .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { $0(.read(lastText: nil)) },
            notifications: { $0(.enabled) }), appVersion: applicationVersion)
        locked.refresh()
        locked.tab = "account"
        #expect(locked.readiness.savedPasswordNeedsAccess)
        let lockedWindow = SettingsLayout.makeWindow(model: locked, preferences: preferences("AutoKVPN.LayoutTests.Locked"),
                                                     activityStore: store, visibleHeight: ScreenRoom.smallestVisibleHeight)
        let lockedContent = try #require(lockedWindow.contentView)
        try await Task.sleep(nanoseconds: 100_000_000)
        lockedWindow.updateConstraintsIfNeeded()
        lockedWindow.layoutIfNeeded()
        let cutOff = overflows(in: lockedContent).filter { $0 > rounding }
        #expect(cutOff.isEmpty, "Account with Keychain access needed scrolls by \(cutOff) points.")
        #expect(lockedContent.bounds.height <= SettingsLayout.maxContentHeight(visibleHeight: ScreenRoom.smallestVisibleHeight))
        #expect(lockedContent.bounds.height > heights["account"] ?? .infinity)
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
            #expect(bouncingWhileFitting(in: panel.view).isEmpty, "\(name) fits but bounces when scrolled.")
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
            #expect(bouncingWhileFitting(in: content).isEmpty, "The window fits but bounces when scrolled.")
        }
        window.close()
    }

    /// The scroll view of the status view in `window`, which shows the card.
    private func statusScroll(in view: NSView) throws -> NSScrollView {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return try #require(all(view).lazy.compactMap { $0 as? NSScrollView }.first)
    }

    /// The screen height of the content's top edge in the status view's scroll view, scrolled out of view or not.
    /// Everything above what an action changes is fixed in the content, so it keeps its place on screen exactly when
    /// this does.
    private func contentTop(in view: NSView) throws -> CGFloat {
        let document = try #require(try statusScroll(in: view).documentView)
        let top = document.convert(NSPoint(x: 0, y: document.isFlipped ? 0 : document.bounds.maxY), to: nil)
        let window = try #require(view.window)
        return window.convertPoint(toScreen: top).y
    }

    /// The screen height of the top edge of each disclosure heading, Performance then Connection Details. SwiftUI draws
    /// a focus ring view over each focusable plain button, and the headings are the card's only ones that span its
    /// width.
    private func headingTops(in view: NSView) throws -> [CGFloat] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let document = try #require(try statusScroll(in: view).documentView)
        let width = document.bounds.width - StatusLayout.margin - max(StatusLayout.margin, ScrollArea<EmptyView>.scrollerWidth)
        let rings = all(document).filter { String(describing: type(of: $0)) == "_FocusRingView" && abs($0.frame.width - width) < 1 }
        try #require(rings.count == 2, "Disclosure headings found: \(rings.count)")
        let window = try #require(view.window)
        return rings.map { window.convertToScreen($0.convert($0.bounds, to: nil)).maxY }
    }

    /// Lets SwiftUI apply a change and the window or the stand-in panel take the height it asks for, which takes a
    /// few layouts: the content's, the window's, then the scroll view's.
    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<4 {
            try await Task.sleep(nanoseconds: 20_000_000)
            window.layoutIfNeeded()
        }
    }

    /// Scrolls the status view in `view` to `offset` points below its content's top, or to its end.
    private func scroll(_ view: NSView, to offset: CGFloat = .infinity) throws {
        let scroll = try statusScroll(in: view)
        let document = try #require(scroll.documentView)
        let end = document.frame.height - scroll.contentView.bounds.height
        #expect(end > 0, "The status view does not scroll.")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(offset, end)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// How far the status view in `view` is scrolled, in points.
    private func offset(in view: NSView) throws -> CGFloat {
        try statusScroll(in: view).contentView.bounds.minY
    }

    /// The height, in points, of the status view of a copy of `model` at `layout`'s width, with no limit of the
    /// screen: the content's whole height, measured apart from the host under test.
    private func contentHeight(of model: StatusModel, layout: StatusLayout) -> CGFloat {
        let copy = StatusModel(model.snapshot)
        copy.maxHeight = .infinity
        copy.windowMaxHeight = .infinity
        copy.openSections = model.openSections
        copy.showsRecentProblems = model.showsRecentProblems
        copy.period = model.period
        let view = StatusView(model: copy, preferences: preferences("AutoKVPN.LayoutTests.Measure"), layout: layout) { _, _ in }
        let width = layout == .panel ? StatusLayout.width : StatusLayout.windowWidth
        return NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)).fittingSize.height
    }

    /// The connected status with an hour of history and three recent problems, with the controls of every
    /// structural action: both disclosure headings, Recent Problems and the period.
    private func structuralState() throws -> StatusSnapshot {
        var shown = try #require(states().first { $0.0 == "connected with history" }).1
        shown.recentProblems = .available((1...3).map { index in
            ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(-Double(index) * 600), cause: .kaist,
                          outcome: .automaticRecovery, recoverySeconds: 40)
        })
        return shown
    }

    /// Opening and closing each section, showing and hiding Recent Problems and choosing another period, in the
    /// status window on a screen with room for it: the window takes its content's height each time, with its top
    /// edge in place, so the heading or control just clicked, and everything above it, stays where it was on screen.
    /// The window cannot be made taller or shorter by hand.
    /// Checks STA-17.
    @Test func theWindowFollowsItsContentWithItsTopEdgeInPlace() async throws {
        _ = NSApplication.shared
        let shown = try structuralState()
        let screen = NSRect(x: 0, y: 0, width: 1600, height: 3000)
        let presenter = StatusPresenter(preferences: preferences("AutoKVPN.LayoutTests.Room"), readSnapshot: { shown },
                                        perform: { _ in }, staleAction: {}, visibleFrame: { _ in screen })
        NSWindow.removeFrame(usingName: StatusPresenter.windowFrameName)
        let window = presenter.makeWindow()
        defer { window.close() }
        window.setFrameTopLeftPoint(NSPoint(x: 100, y: screen.maxY - 100))
        presenter.updateWindowRoom()
        let content = try #require(window.contentView)
        try await settle(window)
        let actions: [(String, Int?, () -> Void)] = [
            ("open Performance", 0, { presenter.model.openSections.insert(.performance) }),
            ("open Connection Details", 1, { presenter.model.openSections.insert(.connectionDetails) }),
            ("close Performance", 0, { presenter.model.openSections.remove(.performance) }),
            ("open Recent Problems", nil, { presenter.model.showsRecentProblems = true }),
            ("choose 24 h", nil, { presenter.model.period = .day }),
            ("hide Recent Problems", nil, { presenter.model.showsRecentProblems = false }),
            ("close Connection Details", 1, { presenter.model.openSections.remove(.connectionDetails) }),
        ]
        var heights: Set<CGFloat> = []
        for (name, heading, act) in actions {
            let top = window.frame.maxY
            let contentBefore = try contentTop(in: content)
            let headingBefore = try heading.map { try headingTops(in: content)[$0] }
            act()
            try await settle(window)
            #expect(window.frame.maxY == top, "\(name) moved the window's top edge.")
            #expect(try contentTop(in: content) == contentBefore, "\(name) moved the content.")
            if let heading, let headingBefore {
                #expect(try headingTops(in: content)[heading] == headingBefore, "\(name) moved its heading.")
            }
            #expect(abs(content.bounds.height - contentHeight(of: presenter.model, layout: .window)) <= rounding,
                    "\(name): the window is \(content.bounds.height) points high.")
            #expect(overflows(in: content).filter { $0 > rounding }.isEmpty, "\(name): the window scrolls.")
            #expect(window.contentMinSize.height == window.contentMaxSize.height || window.minSize.height == window.maxSize.height,
                    "\(name): the window's height can be changed by hand.")
            heights.insert(content.bounds.height)
        }
        // The actions changed the height, so the window did follow its content.
        #expect(heights.count > 3, "Window heights: \(heights)")
    }

    /// The status window on a screen too short for its content, and the panel at its tallest height: with a section
    /// open and the view scrolled down, closing a section or hiding Recent Problems keeps the clicked heading or control
    /// where it was on screen. The window or panel then shows the content from the scroll position to its end, with
    /// its top edge in place, and takes the content's height again as the person scrolls back to the top.
    /// Checks STA-17.
    @Test func closingWhileScrolledKeepsTheClickedControlInPlace() async throws {
        _ = NSApplication.shared
        let shown = try structuralState()
        let screen = NSRect(x: 0, y: 0, width: 1600, height: 600)
        let presenter = StatusPresenter(preferences: preferences("AutoKVPN.LayoutTests.Short"), readSnapshot: { shown },
                                        perform: { _ in }, staleAction: {}, visibleFrame: { _ in screen })
        NSWindow.removeFrame(usingName: StatusPresenter.windowFrameName)
        let window = presenter.makeWindow()
        defer { window.close() }
        window.setFrameTopLeftPoint(NSPoint(x: 100, y: screen.maxY))
        presenter.updateWindowRoom()
        let content = try #require(window.contentView)

        // The panel, in a stand-in for the popover that takes the panel's preferred size with its top edge in place,
        // as the popover does under the menu bar.
        presenter.model.maxHeight = 500
        let panel = try #require(presenter.popover.contentViewController)
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: StatusLayout.width, height: 500), styleMask: [.borderless],
                            backing: .buffered, defer: false)
        host.contentView = panel.view
        let panelTop = host.frame.maxY
        func followPanel() async throws {
            for _ in 0..<4 {
                try await Task.sleep(nanoseconds: 20_000_000)
                host.layoutIfNeeded()
                let size = panel.preferredContentSize
                host.setFrame(NSRect(x: 0, y: panelTop - size.height, width: size.width, height: size.height), display: false)
            }
        }

        let cases: [(String, Set<StatusSection>, Bool, CGFloat, Int?, () -> Void)] = [
            ("close Performance", [.performance], false, .infinity, 0, { presenter.model.openSections.remove(.performance) }),
            ("close Connection Details", [.performance, .connectionDetails], false, .infinity, 1,
             { presenter.model.openSections.remove(.connectionDetails) }),
            ("close Performance above Connection Details", [.performance, .connectionDetails], false, -40, 0,
             { presenter.model.openSections.remove(.performance) }),
            ("hide Recent Problems", [.performance], true, 60, nil, { presenter.model.showsRecentProblems = false }),
        ]
        for (name, open, problems, scrolled, heading, act) in cases {
            for inWindow in [true, false] {
                let place = inWindow ? "window" : "panel"
                let view: NSView = inWindow ? content : panel.view
                func follow() async throws { if inWindow { try await settle(window) } else { try await followPanel() } }
                presenter.model.openSections = open
                presenter.model.showsRecentProblems = problems
                try await follow()
                // A negative distance scrolls the heading to that far below the area's top, so it is in view.
                if scrolled < 0, let heading {
                    try scroll(view, to: try contentTop(in: view) - headingTops(in: view)[heading] + scrolled)
                } else {
                    try scroll(view, to: scrolled)
                }
                try await follow()
                let hostWindow = try #require(view.window)
                let top = hostWindow.frame.maxY
                let contentBefore = try contentTop(in: view)
                let headingBefore = try heading.map { try headingTops(in: view)[$0] }
                #expect(try offset(in: view) > 0, "\(name), \(place): not scrolled.")
                act()
                try await follow()
                #expect(hostWindow.frame.maxY == top, "\(name) moved the \(place)'s top edge.")
                #expect(try contentTop(in: view) == contentBefore, "\(name) moved the \(place)'s content.")
                if let heading, let headingBefore {
                    #expect(try headingTops(in: view)[heading] == headingBefore, "\(name) moved its heading in the \(place).")
                }
                // The content from the scroll position to its end, and never more than the room, to the window's
                // half point.
                let fitted = contentHeight(of: presenter.model, layout: inWindow ? .window : .panel)
                let room = inWindow ? presenter.model.windowMaxHeight : presenter.model.maxHeight
                let scrolledBy = try offset(in: view)
                #expect(abs(view.bounds.height - min(room, fitted - scrolledBy)) <= rounding,
                        "\(name), \(place): \(view.bounds.height) points, scrolled by \(scrolledBy) of \(fitted).")
                // Scrolled back to the top, the host takes its content's height again.
                try scroll(view, to: 0)
                try await follow()
                #expect(abs(view.bounds.height - min(room, fitted)) <= rounding,
                        "\(name), \(place), back at the top: \(view.bounds.height) points.")
            }
        }

        // Sections closed in the panel while the window is scrolled past all that is left keep no place in the
        // window, which shows its content to the end with no empty room below it.
        presenter.model.openSections = [.performance, .connectionDetails]
        presenter.model.showsRecentProblems = true
        try await settle(window)
        try scroll(content)
        try await settle(window)
        let scrolledPast = try offset(in: content)
        presenter.model.openSections = []
        presenter.model.showsRecentProblems = false
        #expect(contentHeight(of: presenter.model, layout: .window) < scrolledPast, "The window is not scrolled past what is left.")
        try await settle(window)
        let scroll = try statusScroll(in: content)
        let fitted = contentHeight(of: presenter.model, layout: .window)
        let scrolledBy = try offset(in: content)
        #expect(abs(content.bounds.height - min(presenter.model.windowMaxHeight, fitted - scrolledBy)) <= rounding,
                "Closed elsewhere: \(content.bounds.height) points, scrolled by \(scrolledBy) of \(fitted).")
        // The area shows content to its bottom edge: its height is no more than the card's from the scroll position.
        let card = fitted - (content.bounds.height - scroll.frame.height)
        #expect(scroll.contentView.bounds.height <= card - scrolledBy + rounding,
                "Closed elsewhere, empty room: an area of \(scroll.contentView.bounds.height) points for \(card - scrolledBy).")
    }

    /// The history's height, and so the panel's, is the same with nothing under the pointer, with the pointer on
    /// ticks of 1, 3 and 10 merged events, with each of them selected, with the pointer on one while another is
    /// selected, and with a time selected, in every period. Nothing else in the panel changes with the pointer or
    /// the selection, so the history's own height decides the panel's.
    /// Checks STA-18.
    @Test func hoverAndSelectionNeverChangeTheHistorysHeight() async throws {
        _ = NSApplication.shared
        let width = Double(StatusLayout.width - 2 * StatusLayout.margin)
        var heights: [String: CGFloat] = [:]
        for period in HistoryPeriod.allCases {
            // Ticks of 1, 3 and 10 events, at a quarter, a half and three quarters of the bar. Each tick's events
            // lie within a second of each other, so they merge at every period's width.
            let places = [(1, 0.25), (3, 0.5), (10, 0.75)]
            let groups = places.map { count, fraction in
                (0..<count).map { now.addingTimeInterval((fraction - 1) * period.seconds + Double($0) * period.seconds / 1e5) }
            }
            var statistics = Statistics(startedAt: now.addingTimeInterval(-period.seconds))
            statistics.recordMarks(groups.flatMap { $0.map { HistoryMark(time: $0, kind: .action(.retryNow)) } }, at: now)
            func timeline(pointer: Double? = nil, selected: Date? = nil) -> ConnectionTimeline {
                ConnectionTimeline(statistics: statistics, at: now, period: period, selectedTime: .constant(selected), pointerX: pointer)
            }
            var cases: [(String, ConnectionTimeline)] = [
                ("no pointer", timeline()),
                ("time selected", timeline(selected: now.addingTimeInterval(-period.seconds / 8))),
            ]
            for ((count, fraction), group) in zip(places, groups) {
                cases.append(("pointer on \(count)", timeline(pointer: width * fraction)))
                cases.append(("\(count) selected", timeline(selected: group.last)))
                cases.append(("pointer on \(count) over a selection", timeline(pointer: width * fraction, selected: groups[0].last)))
            }
            for (name, timeline) in cases {
                heights["\(period.rawValue), \(name)"] = await fittedHeight(timeline, width: width)
            }
        }
        #expect(Set(heights.values).count == 1, "History heights: \(heights)")
    }

    /// The height `view` takes at `width`, as a window or the panel sized by its content takes it, once it has
    /// appeared in a window, which places the history's ticks.
    private func fittedHeight<Content: View>(_ view: Content, width: CGFloat) async -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: width))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        // A suspension, not a nested run loop, so the main queue also serves other suites' work meanwhile: a test
        // that holds the main actor for seconds would starve their main-queue deliveries.
        try? await Task.sleep(nanoseconds: 50_000_000)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    /// What changes on its own within one connection state, a readiness check that answers with a fix, a first
    /// recovery, a selected time, a test notification's feedback and Account's result, never changes the size of
    /// the panel or a Settings tab.
    /// Checks STA-18.
    @Test func transientStatesKeepEachSurfacesSize() async throws {
        _ = NSApplication.shared
        let preferences = preferences("AutoKVPN.LayoutTests.Transient")
        let connected = try #require(states().first { $0.0 == "connected with history" }).1
        let notificationsOff = Readiness.Shortfall(label: "Notifications off",
            detail: "Allow notifications to get an alert when Auto KVPN needs your attention.", fix: .allowNotifications)
        var withProblem = connected
        withProblem.readiness = readiness((.notifications, .problem(notificationsOff)))
        var checking = connected
        checking.readiness = readiness((.notifications, .checking))
        var noRecovery = connected
        var calm = Statistics(startedAt: now.addingTimeInterval(-70 * 60))
        for minute in stride(from: -55.0, through: 0, by: 0.5) {
            calm.update(connected: true, requested: true, awake: true, needsAttention: false, at: now.addingTimeInterval(minute * 60))
        }
        noRecovery.statistics = calm
        let cases: [(String, StatusSnapshot, Date?)] = [
            ("ready", connected, nil), ("problem with fix", withProblem, nil), ("checking", checking, nil),
            ("no recovery", noRecovery, nil), ("time selected", connected, now.addingTimeInterval(-31 * 60)),
        ]
        var panel: [String: CGFloat] = [:]
        for (name, snapshot, selected) in cases {
            let model = StatusModel(snapshot)
            model.maxHeight = .infinity
            model.selectedTime = selected
            panel[name] = await fittedHeight(StatusView(model: model, preferences: preferences, layout: .panel) { _, _ in },
                                       width: StatusLayout.width)
        }
        #expect(Set(panel.values).count == 1, "Panel heights: \(panel)")

        var settings = AccountSettings(username: "synthetic")
        settings.desired = false
        let controller = Controller(settings: settings, observesSystem: false)
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) }, notifications: { $0(.enabled) })
        let model = SetupModel(controller: controller, checks: checks, appVersion: applicationVersion,
                               sendTestAlert: { _, completion in completion(false) })
        model.refresh()
        var setup: [String: CGFloat] = [:]
        setup["no test"] = await fittedHeight(SetupView(model: model), width: SettingsLayout.width)
        model.sendTestNotification()
        #expect(model.testNotification == .failed)
        setup["test failed"] = await fittedHeight(SetupView(model: model), width: SettingsLayout.width)
        #expect(Set(setup.values).count == 1, "Setup heights: \(setup)")

        let longError = "Keychain access was denied. Choose Allow Keychain Access again and choose Always Allow in the "
            + "dialog that macOS shows, or enter the password again."
        let locked = SetupModel(controller: controller, checks: SetupChecks(
            password: { _ in .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { $0(.read(lastText: nil)) },
            notifications: { $0(.enabled) }), appVersion: applicationVersion)
        locked.refresh()
        for (state, setup) in [("ready", model), ("Keychain access needed", locked)] {
            var account: [String: CGFloat] = [:]
            for (name, result) in [("no result", nil), ("saved", "Saved."), ("long error", longError)] {
                setup.report(result, in: .account)
                account[name] = await fittedHeight(AccountView(model: setup), width: SettingsLayout.width)
            }
            #expect(Set(account.values).count == 1, "Account heights, \(state): \(account)")
        }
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
            .messagesAccess: .ready("Full Disk Access is on."), .codeDelivery: .ready("Last KVPN text received 9 h ago."),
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
