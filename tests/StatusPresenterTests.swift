// The status view in the panel and the window: one model, visible-only refresh and action semantics. Fixtures never
// start a VPN or read personal settings.
import AppKit
import SwiftUI
import Testing
@testable import KVPNCore

@MainActor @Suite(.serialized)
struct StatusPresenterTests {
    private func preferences() -> DisplayPreferences {
        DisplayPreferences(defaults: UserDefaults(suiteName: "AutoKVPN.StatusPresenterTests")!)
    }

    /// A snapshot of a machine that `prepare` brings into a state.
    private func snapshot(_ prepare: (inout MachineBench) -> Void = { _ in }) -> StatusSnapshot {
        var bench = MachineBench()
        prepare(&bench)
        return StatusSnapshot(display: bench.display, capturedAt: bench.now)
    }

    @Test func liveUpdatesKeepTheHostAndOnlyRefreshWhileVisible() async throws {
        _ = NSApplication.shared
        let preferences = preferences()
        preferences.refreshInterval = .twoSeconds
        defer { UserDefaults.standard.removePersistentDomain(forName: "AutoKVPN.StatusPresenterTests") }
        var current = snapshot()
        #expect(current.display.connection == .connecting)
        let panel = StatusPresenter(preferences: preferences, readSnapshot: { current }, perform: { _ in }, staleAction: {})
        let view = try #require(panel.popover.contentViewController?.view)
        #expect(panel.refreshTimerInterval == nil)
        panel.popoverWillShow(Notification(name: NSPopover.willShowNotification))
        #expect(panel.refreshTimerInterval == 2)
        current = snapshot { $0.awaitConsent(until: MachineBench.start.addingTimeInterval(120)) }
        panel.update()
        #expect(panel.snapshot.display.connection == .actionRequired)
        #expect(panel.popover.contentViewController?.view === view)
        // A timed reading update needs no connection event or manual refresh. Its two-second interval is checked
        // above. The wait suspends, so the main run loop turns and fires the timer.
        current.capturedAt = current.capturedAt.addingTimeInterval(10)
        #expect(try await eventually { panel.snapshot.capturedAt == current.capturedAt })
        preferences.refreshInterval = .thirtySeconds
        #expect(panel.refreshTimerInterval == 30)
        panel.popoverWillClose(Notification(name: NSPopover.willCloseNotification))
        #expect(panel.refreshTimerInterval == nil)
        current = snapshot { $0.connect() }
        panel.update()
        #expect(panel.snapshot.display.connection == .actionRequired)
        panel.popoverWillShow(Notification(name: NSPopover.willShowNotification))
        #expect(panel.snapshot.display.connection == .connected)
        panel.popoverWillClose(Notification(name: NSPopover.willCloseNotification))
    }

    /// The window hosts the same view as the panel: one model, so both show the same snapshot, and a click in
    /// either goes through the same check of what the person saw. The window can be made wider, keeps its place,
    /// stays open behind other apps, refreshes while visible, and its title shows the state.
    @Test func theWindowAndThePanelShowOneViewOfOneSnapshot() throws {
        _ = NSApplication.shared
        var current = snapshot()
        var commands: [StatusCommand] = []
        let presenter = StatusPresenter(preferences: preferences(), readSnapshot: { current },
                                        perform: { commands.append($0) }, staleAction: {})
        let window = presenter.makeWindow()
        let panelView = try #require((presenter.popover.contentViewController as? NSHostingController<StatusView>)?.rootView)
        let windowView = try #require((window.contentView as? NSHostingView<StatusView>)?.rootView)
        // One model, which also holds the period, the open sections and the history selection, so they are one.
        #expect(panelView.model === windowView.model)
        presenter.model.openSections = [.performance]
        presenter.model.selectedTime = current.capturedAt
        #expect(windowView.model.openSections == [.performance] && windowView.model.selectedTime == current.capturedAt)
        #expect(panelView.layout == .panel)
        #expect(windowView.layout == .window)
        #expect(window.styleMask.contains(.resizable))
        #expect(!window.hidesOnDeactivate)
        #expect(window.frameAutosaveName == StatusPresenter.windowFrameName)
        #expect(presenter.refreshTimerInterval == nil)
        presenter.windowDidShow()
        #expect(presenter.refreshTimerInterval != nil)
        current = snapshot { $0.awaitConsent(until: MachineBench.start.addingTimeInterval(120)) }
        presenter.update()
        #expect(window.title == "Auto KVPN: Action required")
        #expect(panelView.model.snapshot.display == current.display)
        let shown = windowView.model.snapshot
        let consent = try #require(shown.display.action(for: .replaceSession))
        windowView.perform(.act(consent), shown)
        panelView.perform(.act(consent), shown)
        #expect(commands == [.act(consent), .act(consent)])
        window.close()
        #expect(presenter.refreshTimerInterval == nil)
        #expect(commands.count == 2)
    }

    @Test func aDisplayedDisconnectNeverTurnsIntoConnect() throws {
        _ = NSApplication.shared
        var current = snapshot()
        var commands: [StatusCommand] = []
        let panel = StatusPresenter(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) }, staleAction: {})
        let shown = panel.snapshot
        let end = try #require(shown.display.end)
        var off = MachineBench(requested: false)
        off.answerPoll(.stopped)
        current = StatusSnapshot(display: off.display)
        #expect(current.display.end == nil)
        panel.activate(.act(.end(end)), from: shown)
        #expect(commands == [.act(.end(end))])
    }

    @Test func renewalCancelAndConsentApplyOnlyToTheDisplayedSession() throws {
        _ = NSApplication.shared
        var current = snapshot { $0.connect() }
        let context = try #require(current.display.renewableSession)
        let replacement = snapshot { $0.connect(expiresAt: MachineBench.start.addingTimeInterval(36_001)) }
        var commands: [StatusCommand] = []
        var confirmations = 0
        var stale = 0
        var accept = false
        var behaviors: [NSPopover.Behavior] = []
        var panelBehavior: () -> NSPopover.Behavior = { .transient }
        var replaceWhileConfirming = false
        let panel = StatusPresenter(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) },
                                  staleAction: { stale += 1 }, confirmRenewal: { alert in
            confirmations += 1
            #expect(alert.buttons.map(\.title) == ["Cancel", "Renew Session"])
            // Every sign-in requests a code, so the confirmation says so, not that it may.
            #expect(alert.informativeText.hasSuffix("The new sign-in requests a new verification code."))
            // The panel does not close for its own confirmation.
            behaviors.append(panelBehavior())
            if replaceWhileConfirming { current = replacement }
            return accept
        })
        panelBehavior = { panel.popover.behavior }
        let shown = panel.snapshot
        panel.activate(.act(.renewSession(context)), from: shown)
        #expect(confirmations == 1)
        #expect(behaviors == [.applicationDefined] && panel.popover.behavior == .transient)
        #expect(commands.isEmpty)
        accept = true
        panel.activate(.act(.renewSession(context)), from: shown)
        #expect(commands == [.act(.renewSession(context))])
        replaceWhileConfirming = true
        panel.activate(.act(.renewSession(context)), from: shown)
        #expect(commands == [.act(.renewSession(context))])
        #expect(stale == 1)
        panel.activate(.act(.renewSession(context)), from: shown)
        #expect(confirmations == 3)
        #expect(stale == 2)
    }

    /// Allow Keychain Access from the panel shows macOS's dialog with the panel staying open behind it, so the person
    /// sees what it changed.
    @Test func allowKeychainAccessKeepsThePanelOpen() {
        _ = NSApplication.shared
        var bench = MachineBench()
        bench.connect()
        if case .requested(var request) = bench.machine.connection {
            request.credential = .unavailable(.denied(-25337))
            bench.machine.connection = .requested(request)
        }
        let shown = StatusSnapshot(display: bench.display)
        #expect(shown.display.fix == .allowKeychainAccess)
        var behaviors: [NSPopover.Behavior] = []
        var panel: StatusPresenter?
        panel = StatusPresenter(preferences: preferences(), readSnapshot: { shown }, perform: { _ in
            behaviors.append(panel?.popover.behavior ?? .transient)
        }, staleAction: {})
        panel?.activate(.fix(.allowKeychainAccess), from: shown)
        #expect(behaviors == [.applicationDefined] && panel?.popover.behavior == .transient)
    }

    /// The code dialog shows the code as typed, so a typo is seen before it costs a sign-in, and says until when it
    /// is accepted.
    @Test @MainActor func theCodeDialogShowsWhatIsTyped() {
        _ = NSApplication.shared
        let dialog = CodeDialog(byEmail: false, deadline: Deadline(kind: .typedCode, date: DisplayTests.codeDeadline), now: DisplayTests.now)
        #expect(dialog.alert.informativeText.contains("KVPN text"))
        // A sign-in that asked for an email names the email, and never a text.
        let email = CodeDialog(byEmail: true, deadline: nil, now: DisplayTests.now)
        #expect(email.alert.informativeText.contains("email") && !email.alert.informativeText.contains("text"))
        #expect(!(dialog.field is NSSecureTextField))
        #expect(dialog.alert.accessoryView === dialog.field)
        #expect(dialog.alert.informativeText.hasSuffix(dialog.deadline) && dialog.deadline.hasPrefix(" Enter by "))
        #expect(dialog.alert.buttons.map(\.title) == ["Submit", "Cancel"])
    }

    @Test func aRecoveryActionCannotActOnAReplacementContext() throws {
        _ = NSApplication.shared
        let deadline = MachineBench.start.addingTimeInterval(120)
        var current = snapshot { $0.awaitConsent(until: deadline) }
        var commands: [StatusCommand] = []
        var stale = false
        let panel = StatusPresenter(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) }, staleAction: { stale = true })
        let shown = panel.snapshot
        let action = try #require(shown.display.action(for: .replaceSession))
        // A later sign-in asks the same question. Consent applies only to the verified sign-in shown.
        current = snapshot { bench in
            let _: WorkID<SignInWork> = bench.machine.ids.next()
            bench.awaitConsent(until: deadline)
        }
        #expect(current.display.consentSignIn != shown.display.consentSignIn)
        panel.activate(.act(action), from: shown)
        #expect(commands.isEmpty)
        #expect(stale)
    }

    /// A readiness fix acts only while the item still offers it, so a stale click cannot open the wrong setting.
    @Test func staleReadinessFixesCannotOpenTheWrongSettings() {
        _ = NSApplication.shared
        var current = snapshot()
        let off = Readiness.Shortfall(label: "Notifications off", detail: "", fix: .allowNotifications)
        current.readiness = Readiness(states: [.notifications: .problem(off)])
        var commands: [StatusCommand] = []
        var stale = false
        let panel = StatusPresenter(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) },
                                  staleAction: { stale = true })
        let shown = panel.snapshot
        #expect(shown.setupGroup?.action == .fix(.notifications, .allowNotifications))
        current.readiness = Readiness(states: [.notifications: .ready("Alerts on.")])
        panel.activate(.readinessFix(.notifications, .allowNotifications), from: shown)
        #expect(commands.isEmpty)
        #expect(stale)
        current.readiness = shown.readiness
        panel.activate(.readinessFix(.notifications, .allowNotifications), from: shown)
        #expect(commands == [.readinessFix(.notifications, .allowNotifications)])
    }

    @Test func theIconPreferencePersistsAndKeepsAttentionDistinctWithoutColor() throws {
        _ = NSApplication.shared
        let suite = "AutoKVPN.IconPreferenceTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DisplayPreferences(defaults: defaults)
        #expect(preferences.iconStyle == .color)
        preferences.iconStyle = .monochrome
        #expect(DisplayPreferences(defaults: defaults).iconStyle == .monochrome)

        // The traffic line says what each routing means for the person.
        #expect(RouteScope.trafficLine(.split) == "Only KAIST sites use the VPN")
        #expect(RouteScope.trafficLine(.full) == "All internet traffic uses the VPN, except over IPv6")
        let connected = ShieldStatus(look: .connected)
        let blocked = ShieldStatus(connection: .off, mover: .settled, missingSetup: true)
        #expect(blocked.title == "Setup required")
        #expect(blocked.symbol != connected.symbol)
        #expect(connected.menuBarImage(style: .color)?.isTemplate == false)
        #expect(blocked.menuBarImage(style: .color)?.isTemplate == false)
        #expect(blocked.menuBarImage(style: .monochrome)?.isTemplate == true)
        #expect(ShieldStatus(look: .waiting).menuBarImage(style: .color)?.isTemplate == true)
        // Every look has its own symbol, except the middle kind, which shares Waiting's and differs by color.
        // Renewing is not a warning, so it keeps its meaning without color.
        let looks = ShieldLook.allCases.filter { $0 != .helpPossible }
        #expect(Set(looks.map(\.symbol)).count == looks.count)
        #expect(ShieldLook.helpPossible.statusColor != ShieldLook.actionRequired.statusColor)
        #expect(ShieldStatus(look: .helpPossible).menuBarImage(style: .color)?.isTemplate == false)
        // The look follows the mover, not the connection value alone.
        #expect(ShieldLook(connection: .waiting, mover: .appOrPerson(.smsCode)) == .helpPossible)
        #expect(ShieldLook(connection: .waiting, mover: .app) == .waiting)
        #expect(ShieldLook(connection: .actionRequired, mover: .person(.reinstall)) == .actionRequired)
        let renewing = ShieldStatus(look: .renewing)
        #expect(renewing.title == "Renewing")
        #expect(renewing.menuBarImage(style: .color)?.isTemplate == true)
        #expect(renewing.menuBarImage(style: .monochrome)?.isTemplate == true)
        // The Dock icon carries the same state and says it to VoiceOver.
        let dock = connected.dockImage(base: NSImage(size: NSSize(width: 512, height: 512)), style: .color)
        #expect(dock.accessibilityDescription == "Auto KVPN: Connected")
        #expect(blocked.dockImage(base: NSImage(), style: .monochrome).accessibilityDescription == "Auto KVPN: Setup required")
    }

    @Test func controllerDeadlinesRunDuringMenuTrackingAndCanBeCancelled() {
        _ = NSApplication.shared
        var fired = false
        let timer = Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in fired = true }
        // Short turns of the loop, because a turn that only fires a timer runs on to its limit.
        let deadline = Date().addingTimeInterval(eventDeadline)
        while !fired && Date() < deadline { _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.01)) }
        timer.invalidate()
        #expect(fired)
        var cancelledFired = false
        let cancelled = Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in cancelledFired = true }
        cancelled.invalidate()
        _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.03))
        #expect(!cancelledFired)
    }
}
