// Where the app shows itself: each Show Auto KVPN in choice, its persistence, and what changing it does.
import AppKit
import Testing
@testable import KVPNCore

struct AppPresenceTests {
    /// Each choice gives its activation policy, menu bar shield and window, and none hides both. The choice
    /// persists, an unknown stored value reads as Menu Bar, and changing it opens or closes the window at once.
    /// Checks STA-10 and STA-4.
    @Test func eachChoiceGivesItsPolicyShieldAndWindowAndPersists() throws {
        #expect(AppPresence.allCases.map(\.title) == ["Menu Bar", "Dock and Window", "Both"])
        #expect(AppPresence.allCases.map(\.activationPolicy) == [.accessory, .regular, .regular])
        #expect(AppPresence.allCases.map(\.showsStatusItem) == [true, false, true])
        #expect(AppPresence.allCases.map(\.showsDock) == [false, true, true])
        #expect(AppPresence.allCases.allSatisfy { $0.showsStatusItem || $0.showsDock })
        #expect(AppPresence.allCases.map(\.statusSurface) == [.panel, .window, .window])

        #expect(AppPresence.dockAndWindow.windowChange(from: .menuBar) == .show)
        #expect(AppPresence.both.windowChange(from: .menuBar) == .show)
        #expect(AppPresence.menuBar.windowChange(from: .both) == .close)
        #expect(AppPresence.menuBar.windowChange(from: .dockAndWindow) == .close)
        #expect(AppPresence.both.windowChange(from: .dockAndWindow) == .keep)
        #expect(AppPresence.menuBar.windowChange(from: .menuBar) == .keep)

        let name = "AutoKVPN.AppPresenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DisplayPreferences(defaults: defaults).presence == .menuBar)
        DisplayPreferences(defaults: defaults).presence = .dockAndWindow
        #expect(DisplayPreferences(defaults: defaults).presence == .dockAndWindow)
        // A value of a later version is read as the default and left in place until the person chooses.
        defaults.set("tray", forKey: "presence")
        #expect(DisplayPreferences(defaults: defaults).presence == .menuBar)
        #expect(defaults.string(forKey: "presence") == "tray")
    }

    /// Closing the window sends no command, so the connection stays requested. The Dock icon and reopening show
    /// the window. A Quit from the Dock asks first while the app is in the Dock, never at logout or after Quit
    /// and Disconnect, and the question is the one the requirement states.
    /// Checks STA-12.
    @MainActor @Test func closingIsNotQuittingAndQuitAsksFirst() {
        _ = NSApplication.shared
        var commands: [StatusCommand] = []
        let presenter = StatusPresenter(preferences: DisplayPreferences(defaults: UserDefaults(suiteName: "AutoKVPN.AppPresenceTests")!),
                                        readSnapshot: { StatusSnapshot(display: Display(DisplayTests.machine(.connected(DisplayTests.up)), at: DisplayTests.now)) },
                                        perform: { commands.append($0) }, staleAction: {})
        let window = presenter.makeWindow()
        presenter.windowDidShow()
        window.close()
        #expect(commands.isEmpty)
        #expect(!presenter.isOpen)

        #expect(AppPresence.allCases.map { $0.reopenShows(connectBlocked: false) } == [.panel, .window, .window])
        #expect(AppPresence.allCases.map { $0.reopenShows(connectBlocked: true) } == [.setup, .window, .window])

        for presence in AppPresence.allCases {
            #expect(presence.termination(quitChosen: true, systemEnding: false) == .terminate)
            #expect(presence.termination(quitChosen: false, systemEnding: true) == .terminate)
        }
        #expect(AppPresence.menuBar.termination(quitChosen: false, systemEnding: false) == .terminate)
        #expect(AppPresence.dockAndWindow.termination(quitChosen: false, systemEnding: false) == .ask)
        #expect(AppPresence.both.termination(quitChosen: false, systemEnding: false) == .ask)
        let question = AppPresence.quitConfirmation()
        #expect(question.messageText == "Quit Auto KVPN and disconnect KVPN?")
        #expect(question.buttons.map(\.title) == ["Cancel", "Quit and Disconnect"])
    }

    /// The Dock menu offers Connect or Disconnect, Renew Session… and Settings…, enabled only from the display's
    /// actions and the readiness the status view's Connect needs, each carrying what the menu showed.
    /// Checks STA-12 and STA-3.
    @Test func theDockMenuIsEnabledFromTheDisplay() {
        let times = DisplayTests.times
        let connected = Display(DisplayTests.machine(.connected(DisplayTests.up)), at: DisplayTests.now)
        #expect(DockMenuItem.items(connected, readiness: nil) == [
            DockMenuItem(title: "Disconnect", command: .act(.disconnect)),
            DockMenuItem(title: "Renew Session…", command: .act(.renewSession(times))),
            DockMenuItem(title: "Settings…", command: .settings)])
        let signingIn = Display(DisplayTests.machine(DisplayTests.signingIn(.started)), at: DisplayTests.now)
        #expect(DockMenuItem.items(signingIn, readiness: nil).map(\.command) == [.act(.disconnect), nil, .settings])
        var off = MachineBench(requested: false)
        off.answerPoll(.stopped)
        #expect(DockMenuItem.items(off.display, readiness: nil).map(\.command) == [.act(.connect), nil, .settings])
        let missing = Readiness.Shortfall(label: "KAIST account not saved", detail: "", fix: .account)
        let blocked = Readiness(states: [.helper: .ready(""), .password: .problem(missing)])
        #expect(DockMenuItem.items(off.display, readiness: blocked).first == DockMenuItem(title: "Connect", command: nil))
    }
}
