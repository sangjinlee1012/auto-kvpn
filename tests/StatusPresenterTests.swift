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

    @Test func deliveryChoiceUpdatesBothHostsAndRejectsClicksDuringSignIn() throws {
        _ = NSApplication.shared
        let fixture = ControllerFixture()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) },
                                 notifications: { $0(.enabled) })
        let setup = SetupTests.model(fixture, checks: checks)
        var stale = 0
        let presenter = StatusPresenter(preferences: preferences(), readSnapshot: { StatusSnapshot(fixture.controller) },
            perform: { command in
                guard case .setEmailDelivery(let enabled) = command else {
                    Issue.record("Delivery must never send a connection command")
                    return
                }
                setup.setEmailDelivery(enabled, defaults: defaults)
            }, staleAction: { stale += 1 })
        presenter.popoverWillShow(Notification(name: NSPopover.willShowNotification))
        defer { presenter.popoverWillClose(Notification(name: NSPopover.willCloseNotification)) }
        let off = presenter.snapshot
        #expect(!off.emailDelivery && off.canChangeDelivery)
        fixture.controller.connect()
        presenter.activate(.setEmailDelivery(true), from: off)
        #expect(stale == 1 && !presenter.snapshot.canChangeDelivery)
        #expect(defaults.object(forKey: AccountSettings.emailKey) == nil)
        fixture.deliverSession()
        fixture.advance(2)
        presenter.update()
        let requests = fixture.requests
        let renewal = try #require(presenter.snapshot.renewsAt)
        presenter.activate(.setEmailDelivery(true), from: presenter.snapshot)
        #expect(presenter.snapshot.emailDelivery && setup.controller.settings.emailDelivery)
        #expect(defaults.bool(forKey: AccountSettings.emailKey))
        #expect(!setup.controller.settings.readsMessages)
        setup.setEmailDelivery(false, defaults: defaults)
        presenter.update()
        #expect(!presenter.snapshot.emailDelivery && setup.controller.settings.readsMessages)
        #expect(defaults.object(forKey: AccountSettings.emailKey) as? Bool == false)
        #expect(fixture.requests == requests && presenter.snapshot.renewsAt == renewal)
        #expect(presenter.snapshot.display.connection == .connected)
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
        let dialog = CodeDialog(deadline: Deadline(kind: .typedCode, date: DisplayTests.codeDeadline), now: DisplayTests.now)
        #expect(!(dialog.field is NSSecureTextField))
        #expect(dialog.alert.accessoryView === dialog.field)
        #expect(dialog.alert.informativeText.hasSuffix(dialog.deadline) && dialog.deadline.hasPrefix(" Enter by "))
        #expect(dialog.alert.buttons.map(\.title) == ["Submit", "Cancel"])
    }

    @Test func emailEntryAppearsOncePerPromptAndNeverForSMS() {
        let wait = DisplayTests.codeWait(.manual(unreadable: nil))
        let machine = DisplayTests.machine(DisplayTests.signingIn(.awaitingCode(wait)))
        let live = Display(machine, at: DisplayTests.now)
        var state = EmailPrompt()
        #expect(state.update(live, email: false) == false)
        #expect(state.update(live, email: true) == true)
        #expect(state.current == DisplayTests.promptID)
        #expect(state.update(live, email: true) == false)
        let expired = Display(machine, at: wait.deadline)
        #expect(state.update(expired, email: true) == true)
        #expect(state.current == nil)
        #expect(state.update(expired, email: true) == false)
        let next = CodeWait(deadline: wait.deadline, prompt: WorkID(value: 101), textDueAt: wait.textDueAt, entry: wait.entry)
        let another = Display(DisplayTests.machine(DisplayTests.signingIn(.awaitingCode(next))), at: DisplayTests.now)
        #expect(state.update(another, email: true) == true)
        #expect(state.current == next.prompt)
        #expect(state.update(live, email: true) == true)
        #expect(state.update(live, email: false) == true)
        #expect(state.current == nil)
    }

    @Test func emailEntryAcceptsOnlySixDigitsAndAnExplicitConfirmation() {
        _ = NSApplication.shared
        let deadline = Deadline(kind: .typedCode, date: Date().addingTimeInterval(225))
        var submits = 0
        let panel = EmailCodePanel(deadline: deadline) { code in
            submits += 1
            #expect(code == "012345")
        }
        #expect(panel.field.contentType == .oneTimeCode)
        #expect(panel.window.initialFirstResponder === panel.field)
        #expect(panel.window.isFloatingPanel && !panel.window.hidesOnDeactivate)
        #expect(!panel.verify.isEnabled)
        for invalid in ["", "01234", "0123456", "0A2345", "code 012345", "012345 123456", "１２３４５６"] {
            panel.field.stringValue = invalid
            panel.updateField()
            #expect(!panel.verify.isEnabled)
            panel.confirm()
        }
        panel.field.stringValue = " 012 345\n"
        panel.updateField()
        #expect(panel.verify.isEnabled)
        #expect(panel.field.stringValue == "012345")
        #expect(submits == 0)
        panel.confirm()
        #expect(panel.field.stringValue.isEmpty)
        panel.field.stringValue = "012345"
        panel.confirm()
        #expect(submits == 1)
    }

    @Test func nativeEmailFieldHandlesEscapeAndReturnOffscreen() throws {
        _ = NSApplication.shared
        var submissions = 0
        let panel = EmailCodePanel(deadline: Deadline(kind: .typedCode, date: Date().addingTimeInterval(180))) { code in
            if code == "012345" { submissions += 1 }
        }
        for action in [#selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.insertNewline(_:))] {
            _ = panel.window.makeFirstResponder(panel.field)
            let editor = try #require(panel.field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText("012 345", replacementRange: editor.selectedRange())
            #expect(panel.verify.isEnabled)
            #expect(submissions == 0)
            editor.doCommand(by: action)
            #expect(panel.field.stringValue.isEmpty)
        }
        #expect(submissions == 1)
        #expect(!panel.window.isVisible)
    }

    @Test func closingAndExpiryClearEmailEntryWithoutCancellingOrSubmitting() {
        _ = NSApplication.shared
        let deadline = Deadline(kind: .typedCode, date: Date().addingTimeInterval(90))
        let panel = EmailCodePanel(deadline: deadline) { _ in Issue.record("unrequested submission") }
        panel.field.stringValue = "012345"
        panel.updateField()
        panel.dismiss()
        #expect(!panel.verify.isEnabled && panel.field.stringValue.isEmpty)
        panel.field.stringValue = "012345"
        panel.updateField()
        #expect(panel.verify.isEnabled)
        panel.updateTime(at: deadline.date.addingTimeInterval(-1))
        #expect(panel.remaining.stringValue == "1 s left")
        panel.updateTime(at: deadline.date)
        #expect(!panel.verify.isEnabled && panel.field.stringValue.isEmpty)
        let expired = EmailCodePanel(deadline: Deadline(kind: .typedCode, date: .distantPast)) { _ in
            Issue.record("expired submission")
        }
        expired.field.stringValue = "012345"
        expired.confirm()
        #expect(expired.field.stringValue.isEmpty)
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
        #expect(blocked.menuMark?.name == "exclamationmark.shield.fill")
        #expect(connected.menuMark?.name == "lock.shield.fill")
        #expect(ShieldStatus(look: .off).menuMark?.name == "xmark.shield.fill")
        #expect(ShieldStatus(connection: .off, mover: .app, missingSetup: false).menuMark == nil)
        for look in [ShieldLook.actionRequired, .helpPossible, .waiting] {
            #expect(ShieldStatus(look: look).menuMark?.name == "exclamationmark.shield.fill")
        }
        for look in ShieldLook.allCases {
            let state = ShieldStatus(look: look)
            #expect(state.menuBarImage(style: .monochrome)?.isTemplate == true)
            #expect(state.menuBarImage(style: .color)?.isTemplate == (look == .connecting || look == .renewing))
        }
        #expect(connected.menuBarImage(style: .color)?.isTemplate == false)
        #expect(blocked.menuBarImage(style: .color)?.isTemplate == false)
        #expect(blocked.menuBarImage(style: .monochrome)?.isTemplate == true)
        #expect(ShieldStatus(look: .waiting).menuBarImage(style: .color)?.isTemplate == false)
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
