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
        let question = AppPresence.quitConfirmation(.disconnects)
        #expect(question.messageText == "Quit Auto KVPN and disconnect KVPN?")
        #expect(question.buttons.map(\.title) == ["Cancel", "Quit and Disconnect"])
        // The quit control and its question are named by what quitting ends.
        #expect(QuitCost.allCases.map(\.title) == ["Quit and Disconnect", "Quit and Cancel Sign-in", "Quit"])
        #expect(AppPresence.quitConfirmation(.cancelsSignIn).buttons.map(\.title) == ["Cancel", "Quit and Cancel Sign-in"])
        #expect(AppPresence.quitConfirmation(.nothing).messageText == "Quit Auto KVPN?")
    }

    /// The Dock menu offers the status's end control, named as there, or Connect, then Renew Session… and Settings…,
    /// enabled only from the display's actions and the readiness the status view's Connect needs, each carrying what
    /// the menu showed.
    /// Checks STA-12 and STA-3.
    @Test func theDockMenuIsEnabledFromTheDisplay() {
        let times = DisplayTests.times
        let connected = Display(DisplayTests.machine(.connected(DisplayTests.up)), at: DisplayTests.now)
        #expect(DockMenuItem.items(connected, readiness: nil) == [
            DockMenuItem(title: "Disconnect", command: .act(.end(.disconnect))),
            DockMenuItem(title: "Renew Session…", command: .act(.renewSession(times))),
            DockMenuItem(title: "Settings…", command: .settings)])
        let signingIn = Display(DisplayTests.machine(DisplayTests.signingIn(.requestingSMS(at: DisplayTests.now))), at: DisplayTests.now)
        #expect(DockMenuItem.items(signingIn, readiness: nil) == [
            DockMenuItem(title: "Cancel Sign-in", command: .act(.end(.cancelSignIn))),
            DockMenuItem(title: "Renew Session…", command: nil), DockMenuItem(title: "Settings…", command: .settings)])
        var off = MachineBench(requested: false)
        off.answerPoll(.stopped)
        #expect(DockMenuItem.items(off.display, readiness: nil).map(\.command) == [.act(.connect), nil, .settings])
        let missing = Readiness.Shortfall(label: "KAIST account not saved", detail: "", fix: .account)
        let blocked = Readiness(states: [.helper: .ready(""), .password: .problem(missing)])
        #expect(DockMenuItem.items(off.display, readiness: blocked).first == DockMenuItem(title: "Connect", command: nil))
    }

    /// A login launch in the Dock shows the window only when action is required or Setup has a problem. A
    /// launch the person asked for shows it, and the menu bar alone never opens one. The open mark is read once.
    /// Checks STA-13.
    @Test func aLoginLaunchShowsTheWindowOnlyWhenNeeded() throws {
        let ready = Readiness(states: Dictionary(uniqueKeysWithValues: Readiness.Item.allCases.map { ($0, .ready("")) }))
        let off = Readiness.Shortfall(label: "Notifications off", detail: "", fix: .allowNotifications)
        let problem = Readiness(states: ready.states.merging([.notifications: .problem(off)]) { $1 })
        let movers: [Mover] = [.settled, .app, .appOrPerson(.smsCode), .person(.action), .person(.reinstall)]
        for presence in [AppPresence.dockAndWindow, .both] {
            for mover in movers {
                var asks = false
                switch mover { case .appOrPerson, .person: asks = true; case .settled, .app: asks = false }
                #expect(presence.showsWindowAtLaunch(openedByPerson: false, mover: mover, readiness: ready) == asks,
                        "\(presence), \(mover)")
                #expect(presence.showsWindowAtLaunch(openedByPerson: false, mover: mover, readiness: problem))
                #expect(presence.showsWindowAtLaunch(openedByPerson: true, mover: mover, readiness: ready))
            }
        }
        for mover in [Mover.settled, .app, .appOrPerson(.smsCode), .person(.action)] {
            #expect(!AppPresence.menuBar.showsWindowAtLaunch(openedByPerson: true, mover: mover, readiness: problem))
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        #expect(!OpenRequest.consume(in: folder))
        OpenRequest.mark(in: folder)
        #expect(OpenRequest.consume(in: folder))
        #expect(!OpenRequest.consume(in: folder))
    }

    /// A copy launchd did not start leaves once launchctl starts or loads the login item. When both calls fail
    /// and no other copy serves, it runs by itself and its diagnostic keeps each call's status and reason.
    @Test func aRefusedHandOverRunsAloneAndSaysWhatLaunchctlAnswered() throws {
        var calls: [[String]] = []
        let started = try LaunchdHandOver.ask(domain: "gui/501", label: "item", plist: "/item.plist", launchctl: {
            calls.append($0)
            return $0[0] == "bootstrap" ? (0, "") : (113, "Could not find service")
        }, takeLock: { Issue.record("A started login item leaves without the lock."); return true })
        #expect(started == .leave)
        #expect(calls == [["kickstart", "gui/501/item"], ["bootstrap", "gui/501", "/item.plist"]])
        #expect(started.diagnostic == nil)

        let launchctl: ([String]) throws -> (Int32, String) = {
            if $0[0] == "kickstart" { throw KVPNError.message("No launchctl.") }
            return (5, "Bootstrap failed: 5: Input/output error\nTry re-running the command as root.")
        }
        let refused = try LaunchdHandOver.ask(domain: "gui/501", label: "item", plist: "/item.plist",
                                              launchctl: launchctl, takeLock: { true })
        #expect(refused == .refused(answers: ["launchctl kickstart could not run: No launchctl.",
                                              "launchctl bootstrap exited with status 5: Bootstrap failed: 5: Input/output error"]))
        #expect(refused.diagnostic?.hasSuffix("will not restart it after a crash or Quit & Reopen. launchctl kickstart could not run: No launchctl. launchctl bootstrap exited with status 5: Bootstrap failed: 5: Input/output error.") == true)
        // Another copy that took the lock meanwhile serves, so this one leaves.
        #expect(try LaunchdHandOver.ask(domain: "gui/501", label: "item", plist: "/item.plist",
                                        launchctl: launchctl, takeLock: { false }) == .leave)
    }
}
