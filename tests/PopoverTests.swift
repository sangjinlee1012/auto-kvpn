// Live popover ownership, visible-only refresh and action semantics. Fixtures never start a VPN or read personal settings.
import AppKit
import Testing
@testable import KVPNCore

@MainActor @Suite(.serialized)
struct PopoverTests {
    private func preferences() -> DisplayPreferences {
        DisplayPreferences(defaults: UserDefaults(suiteName: "AutoKVPN.PopoverTests")!)
    }

    /// Checks PRG-8 and STA-2.
    @Test func liveUpdatesKeepTheHostAndOnlyRefreshWhileVisible() throws {
        _ = NSApplication.shared
        let preferences = preferences()
        preferences.refreshInterval = .twoSeconds
        defer { UserDefaults.standard.removePersistentDomain(forName: "AutoKVPN.PopoverTests") }
        var current = StatusSnapshot()
        current.connection = .connecting
        let panel = StatusPopover(preferences: preferences, readSnapshot: { current }, perform: { _ in }, staleAction: {})
        let view = try #require(panel.popover.contentViewController?.view)
        #expect(panel.refreshTimerInterval == nil)
        panel.popoverWillShow(Notification(name: NSPopover.willShowNotification))
        #expect(panel.refreshTimerInterval == 2)
        let ordinaryHeight = panel.popover.contentSize.height
        current.connection = .actionRequired
        current.message = "The code was accepted. Another session is active."
        panel.update()
        #expect(panel.snapshot.connection == .actionRequired)
        #expect(panel.popover.contentSize.height > ordinaryHeight)
        #expect(panel.popover.contentViewController?.view === view)
        // A timed reading update needs no connection event or manual refresh.
        current.capturedAt = current.capturedAt.addingTimeInterval(10)
        let end = Date().addingTimeInterval(2.5)
        while panel.snapshot.capturedAt != current.capturedAt && Date() < end {
            _ = RunLoop.main.run(mode: .default, before: end)
        }
        #expect(panel.snapshot.capturedAt == current.capturedAt)
        preferences.refreshInterval = .thirtySeconds
        #expect(panel.refreshTimerInterval == 30)
        panel.popoverWillClose(Notification(name: NSPopover.willCloseNotification))
        #expect(panel.refreshTimerInterval == nil)
        current.connection = .connected
        panel.update()
        #expect(panel.snapshot.connection == .actionRequired)
        panel.popoverWillShow(Notification(name: NSPopover.willShowNotification))
        #expect(panel.snapshot.connection == .connected)
        #expect(panel.popover.contentSize.height == ordinaryHeight)
        panel.popoverWillClose(Notification(name: NSPopover.willCloseNotification))
    }

    /// Checks STA-3.
    @Test func aDisplayedDisconnectNeverTurnsIntoConnect() {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        current.needsDisconnect = true
        var commands: [StatusCommand] = []
        let panel = StatusPopover(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) }, staleAction: {})
        let shown = panel.snapshot
        current.needsDisconnect = false
        panel.activate(.disconnect, from: shown)
        #expect(commands == [.disconnect])
    }

    /// Checks RNW-3.
    @Test func renewalCancelAndConsentApplyOnlyToTheDisplayedSession() {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        let context = SessionTimes(startedAt: Date(timeIntervalSince1970: 10), expiresAt: Date(timeIntervalSince1970: 36_010))
        current.renewal = context
        var commands: [StatusCommand] = []
        var confirmations = 0
        var stale = 0
        var accept = false
        var replaceWhileConfirming = false
        let panel = StatusPopover(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) },
                                  staleAction: { stale += 1 }, confirmRenewal: { alert in
            confirmations += 1
            #expect(alert.buttons.map(\.title) == ["Cancel", "Renew Session"])
            if replaceWhileConfirming {
                current.renewal = SessionTimes(startedAt: Date(timeIntervalSince1970: 11), expiresAt: Date(timeIntervalSince1970: 36_011))
            }
            return accept
        })
        let shown = panel.snapshot
        panel.activate(.renewSession(context), from: shown)
        #expect(confirmations == 1)
        #expect(commands.isEmpty)
        accept = true
        panel.activate(.renewSession(context), from: shown)
        #expect(commands == [.renewSession(context)])
        replaceWhileConfirming = true
        panel.activate(.renewSession(context), from: shown)
        #expect(commands == [.renewSession(context)])
        #expect(stale == 1)
        panel.activate(.renewSession(context), from: shown)
        #expect(confirmations == 3)
        #expect(stale == 2)
    }

    /// Checks STA-3.
    @Test func aRecoveryActionCannotActOnAReplacementContext() {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        current.problem = .signIn(.consentNeeded)
        current.consentSignIn = WorkID(value: 1)
        var commands: [StatusCommand] = []
        var stale = false
        let panel = StatusPopover(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) }, staleAction: { stale = true })
        let shown = panel.snapshot
        // A later sign-in asks the same question. Consent applies only to the verified sign-in shown (SGN-7).
        current.consentSignIn = WorkID(value: 2)
        panel.activate(.fix(.replaceSession), from: shown)
        #expect(commands.isEmpty)
        #expect(stale)
    }

    @Test func staleSetupActionsCannotOpenTheWrongSettings() {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        current.setup = SetupStatus(ready: true, requirement: nil, requiredAction: nil, automaticSMS: "Automatic SMS on",
                                    alerts: "Alerts off", optionalActions: [SetupAction(step: .alerts, title: "Enable Alerts…")])
        var commands: [StatusCommand] = []
        var stale = false
        let panel = StatusPopover(preferences: preferences(), readSnapshot: { current }, perform: { commands.append($0) },
                                  staleAction: { stale = true })
        let shown = panel.snapshot
        current.setup = SetupStatus(ready: true, requirement: nil, requiredAction: nil, automaticSMS: "Automatic SMS on",
                                    alerts: "Alerts on", optionalActions: [])
        panel.activate(.setupAction(.alerts), from: shown)
        #expect(commands.isEmpty)
        #expect(stale)
    }

    /// Checks STA-1.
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

        let connected = ShieldStatus(connection: .connected, missingSetup: false)
        let blocked = ShieldStatus(connection: .off, missingSetup: true)
        #expect(blocked.title == "Setup required")
        #expect(blocked.symbol != connected.symbol)
        #expect(connected.menuBarImage(style: .color)?.isTemplate == false)
        #expect(blocked.menuBarImage(style: .color)?.isTemplate == false)
        #expect(blocked.menuBarImage(style: .monochrome)?.isTemplate == true)
        #expect(ShieldStatus(connection: .waiting, missingSetup: false).menuBarImage(style: .color)?.isTemplate == true)
    }

    @Test func controllerDeadlinesRunDuringMenuTrackingAndCanBeCancelled() {
        _ = NSApplication.shared
        var fired = false
        let timer = Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in fired = true }
        let deadline = Date().addingTimeInterval(0.5)
        while !fired && Date() < deadline { _ = RunLoop.main.run(mode: .eventTracking, before: deadline) }
        timer.invalidate()
        #expect(fired)
        var cancelledFired = false
        let cancelled = Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in cancelledFired = true }
        cancelled.invalidate()
        _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.03))
        #expect(!cancelledFired)
    }
}
