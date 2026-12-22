// Renders the app's real views offscreen to PNG files from fixed example values, for review without running the
// app, each in the light and the dark appearance. Nothing here starts the helper, the network, a sign-in or a
// timer: every view reads a value built here. Run it through scripts/render-views.sh, which names the output folder.
//
// The views are hosted in an offscreen NSHostingView and drawn with cacheDisplay, not SwiftUI's ImageRenderer,
// because ImageRenderer draws no AppKit-backed controls on macOS (buttons, menus, segmented pickers, switches and
// tab views), which are most of what a review must see. Each picture has the size the app gives the view: its
// content's own size, within the smallest screen the windows are laid out for. Scroll bars are drawn as with "Show
// scroll bars: Always", because an overlay scroller is not drawn offscreen, so a picture shows where a scroller
// sits beside the content.
import AppKit
@testable import KVPNCore
import SwiftUI

/// The moment every picture shows as now, 10:20 on 9 December 2026 in Seoul, given to the views as their clock: a
/// morning, so a session that renews seven hours later renews the same day. With the time zone and locale that
/// `main` sets, a picture drawn twice from the same views is the same file.
let now = Date(timeIntervalSince1970: 1_796_779_200)
let account = Account(username: "student", realm: "KAIST Members")
let times = SessionTimes(startedAt: now.addingTimeInterval(-3 * 3600), expiresAt: now.addingTimeInterval(7 * 3600))
let network = TunnelNetwork(interface: "utun7", address: "10.1.2.3", dns: ["192.0.2.53"], routes: .split)

/// A helper status of this build that holds `times`, connected or stopped.
func helperStatus(connected: Bool) -> HelperStatus {
    var status = HelperStatus(protocol: FormatVersions.helperProtocol, build: HelperBuild(version: applicationVersion, openConnect: "example"),
                              transport: .stopped, tunnel: nil, session: .none, network: .clean, lastStop: nil, hook: nil)
    if connected {
        status.transport = .connected(TransportID(startedAt: times.startedAt))
        status.tunnel = network
        status.session = .held(SessionTimes(startedAt: times.startedAt, expiresAt: times.expiresAt))
    }
    return status
}

/// A machine in `phase`, requested and holding the password, as the tests build one.
func machine(_ phase: Phase?, renewal: Bool = false) -> Machine {
    var machine = Machine(requested: phase != nil, account: account, build: applicationVersion, at: now)
    machine.helper.status = helperStatus(connected: phase.map { if case .connected = $0 { return true }; return false } ?? false)
    guard let phase else {
        // Off as after the helper's confirmation, not the Disconnecting a launch starts in.
        machine.connection = .off(Off())
        return machine
    }
    var request = Requested(phase: phase)
    request.credential = .held
    if renewal {
        request.renewal = RenewalRecord(row: UUID(), startedAt: now.addingTimeInterval(-20),
                                        evidence: RenewalEvidence(trigger: .scheduled, build: applicationVersion))
    }
    machine.connection = .requested(request)
    return machine
}

func signingIn(_ step: SignInStep, delivery: CodeDelivery = .automaticSMS) -> Phase {
    .signingIn(SignIn(id: WorkID(value: 7), startedAt: now.addingTimeInterval(-40), delivery: delivery,
                      deadline: now.addingTimeInterval(SignIn.attemptLength - 40), step: step))
}

let connected = Phase.connected(Connected(tunnel: TransportID(startedAt: times.startedAt), network: network,
                                          since: now.addingTimeInterval(-50 * 60), probe: KAISTProbe()))

/// Every readiness item ready, with `problem` in place of its item.
func readiness(_ problem: (Readiness.Item, Readiness.State)? = nil) -> Readiness {
    var states: [Readiness.Item: Readiness.State] = [
        .helper: .ready("Installed and running."), .password: .ready("student, KAIST Members."),
        .messagesAccess: .ready("Full Disk Access is on."), .codeDelivery: .ready("Last KVPN text received 9 h ago."),
        .notifications: .ready("Alerts on."), .verificationCode: .ready(CodeDelivery.automaticSMS.detail),
    ]
    if let problem { states[problem.0] = problem.1 }
    return Readiness(states: states)
}

/// An hour of history: connected, a short recovery, a renewal, and the person's actions as ticks.
func history() -> Statistics {
    var statistics = Statistics(startedAt: now.addingTimeInterval(-70 * 60))
    func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }
    // One observation every 30 s, as the app's status poll gives: a gap of more than 90 s stays blank.
    for minute in stride(from: -55.0, through: 0, by: 0.5) {
        let recovering = (-55.0 ..< -54).contains(minute) || (-31.0 ..< -30).contains(minute)
        let canHelp = (-20.0 ..< -18).contains(minute)
        let needsAction = (-12.0 ..< -10).contains(minute)
        statistics.update(connected: !recovering && !canHelp && !needsAction, requested: true, awake: true,
                          mover: needsAction ? .person(.action) : canHelp ? .appOrPerson(.smsCode) : .app, at: at(minute))
    }
    statistics.recordMarks([
        HistoryMark(time: at(-55), kind: .action(.connect)),
        HistoryMark(time: at(-55), kind: .signInStarted(renewal: false)),
        HistoryMark(time: at(-31), kind: .problem(.kaistSilent)),
        HistoryMark(time: at(-12), kind: .signInStarted(renewal: true)),
        HistoryMark(time: at(-10), kind: .renewal(.scheduled, completedAfter: 58, neededAction: false)),
    ], at: now)
    for minute in stride(from: -50.0, through: 0, by: 1) {
        statistics.recordKAIST(12 + minute.truncatingRemainder(dividingBy: 5), at: at(minute))
        statistics.recordInternet(18 + minute.truncatingRemainder(dividingBy: 7), at: at(minute))
    }
    // Four route comparisons, so Performance shows the latest and the median over the period.
    for (minute, viaVPN, direct) in [(-40.0, 31.0, 12.0), (-25.0, 28.0, 11.0), (-9.0, 35.0, 13.0), (-2.0, 30.0, 12.0)] {
        statistics.recordComparison(RouteComparison(time: at(minute), destination: "143.248.1.177",
                                                    viaVPN: .success(viaVPN), direct: .success(direct)))
    }
    return statistics
}

/// A status snapshot of `machine`, with the readings the panel shows beside it.
func snapshot(_ machine: Machine, readiness: Readiness = readiness(), statistics: Statistics = Statistics(startedAt: now)) -> StatusSnapshot {
    var snapshot = StatusSnapshot(display: Display(machine, at: now), capturedAt: now)
    snapshot.readiness = readiness
    snapshot.statistics = statistics
    if case .requested = machine.connection { snapshot.requested = true }
    snapshot.recentProblems = .available([])
    if snapshot.display.connection == .connected {
        snapshot.address = network.address
        snapshot.renewsAt = times.expiresAt
        snapshot.routes = machine.tunnel?.network.routes ?? network.routes
        snapshot.network = "Wi-Fi"
        snapshot.traffic = (received: 48_200_000, sent: 3_100_000)
    }
    return snapshot
}

/// The appearances every picture is drawn in, with the suffix of its file name.
let appearances: [(suffix: String, name: NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

/// Draws `view` at `size` on a window's background in an offscreen window, once in each appearance, and writes
/// each as a PNG named `name-light.png` or `name-dark.png` in `folder`.
func render<Content: View>(_ view: Content, size: NSSize, named name: String, in folder: URL) throws {
    for (suffix, appearance) in appearances {
        try render(view, size: size, appearance: appearance, to: folder.appendingPathComponent("\(name)-\(suffix).png"))
    }
}

/// Draws `view` at its own size, as a window or the panel takes it, in each appearance.
func render<Content: View>(_ view: Content, named name: String, in folder: URL) throws {
    try render(view, size: NSHostingView(rootView: view).fittingSize, named: name, in: folder)
}

private func render<Content: View>(_ view: Content, size: NSSize, appearance: NSAppearance.Name, to url: URL) throws {
    // A window draws its background behind its views. The picture draws the view alone, so it draws the background too.
    let host = NSHostingView(rootView: view.background(Palette.windowBackground).environment(\.viewClock, .fixed(now)))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    // A view that reads its content when it appears, such as Activity's list, gets a moment to show it.
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw RenderFailure(url: url) }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw RenderFailure(url: url) }
    try data.write(to: url)
    print(url.path)
}

struct RenderFailure: Error, CustomStringConvertible {
    let url: URL
    var description: String { "Could not draw \(url.lastPathComponent)." }
}

/// The status view of `snapshot` as `layout` frames it, on the smallest screen the panel is laid out for, with
/// `openSections` open.
func statusView(_ snapshot: StatusSnapshot, layout: StatusLayout, preferences: DisplayPreferences,
                openSections: Set<StatusSection> = [], selectedTime: Date? = nil) -> StatusView {
    let model = StatusModel(snapshot)
    model.maxHeight = StatusPresenter.panelMaxHeight(visibleHeight: ScreenRoom.smallestVisibleHeight)
    model.openSections = openSections
    model.selectedTime = selectedTime
    return StatusView(model: model, layout: layout) { _, _ in }
}

/// A controller that is never run, starting from `settings`. Every boundary it could reach is a stand-in that does
/// nothing: the helper, the path check, the KAIST probe, the route comparison, the Keychain, the preferences file and
/// the traffic counters.
func standInController(_ settings: AccountSettings) -> Controller {
    Controller(settings: settings, save: { _ in }, password: { _ in "" }, observesSystem: false,
               helperRequest: { _, _ in }, checkPath: { _ in }, probeKAIST: { _, _, _ in },
               compareRouteDelays: { _, _, _, _, _ in }, traffic: { _ in nil })
}

/// Setup and Account over `controller` with `checks`, whose Save and Allow Keychain Access never reach the Keychain.
/// Allow Keychain Access ends in `allowance`.
func standInSetup(_ controller: Controller, checks: SetupChecks, allowance: KeychainAllowance = .lasting) -> SetupModel {
    // A password is in hand after every outcome but a refused or failed read, as `allowPasswordAccess` returns it.
    let inHand: Bool
    switch allowance {
    case .lasting, .thisRunOnly, .notSaved: inHand = true
    case .denied, .cancelled, .missing, .unreadable, .failed: inHand = false
    }
    return SetupModel(controller: controller, checks: checks, appVersion: applicationVersion, storePassword: { _, _ in },
                      allowAccess: { _, _ in (allowance, inHand ? "synthetic-password" : nil) })
}

/// A saved Activity record of twenty entries over the last week, in a database at `path`, so the Activity tab
/// shows a list longer than its height.
func activityRecord(at path: String) throws -> ActivityStore {
    try? FileManager.default.removeItem(atPath: path)
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let database = try ActivityDatabase(path: path, now: now)
    let causes: [ActivityCause?] = [.internet, nil, .kaist, .server, nil]
    for index in 0..<20 {
        let started = now.addingTimeInterval(-Double(index) * 7 * 3600 - 600)
        let cause = causes[index % causes.count]
        let entry = ActivityEntry(id: UUID(), startedAt: started, cause: cause,
                                  outcome: cause == nil ? .renewed : .automaticRecovery, recoverySeconds: 40 + Double(index))
        try database.record(.add(entry), at: now)
        try database.record(.finish(entry.id, entry.outcome, entry.recoverySeconds, completedAt: started.addingTimeInterval(60)), at: now)
    }
    return ActivityStore(path: path)
}

@main
struct RenderViews {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            FileHandle.standardError.write(Data("Usage: RenderViews <output folder>\n".utf8))
            exit(64)
        }
        // For this process only, so the developer's settings are not changed: scroll bars as with "Show scroll bars:
        // Always", and the language and region of the pictures, whatever the Mac's, as launch arguments would set
        // them. KAIST's time zone, before any date is formatted.
        UserDefaults.standard.setVolatileDomain(["AppleShowScrollBars": "Always", "AppleLocale": "en_US",
                                                 "AppleLanguages": ["en-US"]], forName: UserDefaults.argumentDomain)
        NSTimeZone.default = TimeZone(identifier: "Asia/Seoul")!
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Preferences of their own, so the developer's settings are neither read nor written.
        let suite = "AutoKVPN.RenderViews"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DisplayPreferences(defaults: defaults)

        let lateText = machine(signingIn(.awaitingCode(CodeWait(
            deadline: now.addingTimeInterval(SignIn.attemptLength - 40), prompt: WorkID(value: 8),
            textDueAt: now.addingTimeInterval(-10), entry: .automatic(late: true)))))
        let notificationsOff = Readiness.Shortfall(label: "Notifications off",
            detail: "Allow notifications to get an alert when Auto KVPN needs your attention.", fix: .allowNotifications)
        // The widest action row a state offers: a Messages fix, Enter Verification Code… and Disconnect.
        let typedWithoutMessages = machine(signingIn(.awaitingCode(CodeWait(
            deadline: now.addingTimeInterval(SignIn.attemptLength - 40), prompt: WorkID(value: 8),
            textDueAt: now.addingTimeInterval(-10), entry: .manual(unreadable: .permission)))))
        let passwordMissing = Readiness.Shortfall(label: "KAIST password", detail: "KAIST account not saved.", fix: .account)
        let consent = machine(signingIn(.awaitingConsent(Consent(deadline: now.addingTimeInterval(SignIn.attemptLength - 40)))))
        let offline = machine(.waiting(Waiting(problem: .internetUnreachable(service: "Wi-Fi"), retryAt: now.addingTimeInterval(20))))
        var keychainLost = machine(connected)
        if case .requested(var request) = keychainLost.connection {
            request.credential = .unavailable(.denied(-25337))
            keychainLost.connection = .requested(request)
        }
        // The code wait in its first 20 s, Connecting while Messages is read.
        let codeWait = machine(signingIn(.awaitingCode(CodeWait(
            deadline: now.addingTimeInterval(SignIn.attemptLength - 10), prompt: WorkID(value: 8),
            textDueAt: now.addingTimeInterval(10), entry: .automatic(late: false)))))
        // A helper that missed three status requests in a row, and one of another protocol version.
        var helperStopped = machine(.blocked(Blocked(problem: .helperUnanswered)))
        helperStopped.helper.unanswered = HelperLink.unansweredLimit
        var reinstall = machine(.blocked(Blocked(problem: .helperIncompatible(found: FormatVersion(major: 1, minor: 0)))))
        reinstall.helper.compatibility = .incompatible(found: FormatVersion(major: 1, minor: 0))
        var fullRoutes = machine(connected)
        if case .requested(var request) = fullRoutes.connection, case .connected(let up) = request.phase {
            var network = up.network
            network.routes = .full
            request.phase = .connected(Connected(tunnel: up.tunnel, network: network, since: up.since, probe: up.probe))
            fullRoutes.connection = .requested(request)
        }
        var disconnecting = machine(nil)
        disconnecting.connection = .disconnecting(Disconnecting(stop: WorkID(value: 4), choiceProblem: nil))
        let panels: [(String, StatusSnapshot)] = [
            ("status-off", snapshot(machine(nil))),
            // A stop the helper has not confirmed: its own headline, and Connect at once.
            ("status-disconnecting", snapshot(disconnecting)),
            ("status-setup-required", snapshot(machine(nil), readiness: readiness((.password, .problem(passwordMissing))))),
            ("status-connecting", snapshot(machine(signingIn(.started)))),
            ("status-waiting", snapshot(offline)),
            ("status-code-wait", snapshot(codeWait)),
            ("status-waiting-for-sms-code", snapshot(lateText)),
            // A sign-in that asked KAIST for an email: the code is typed, and no second email is offered.
            ("status-email-code", snapshot(machine(signingIn(.awaitingCode(CodeWait(
                deadline: now.addingTimeInterval(SignIn.attemptLength - 40), prompt: WorkID(value: 8),
                textDueAt: now.addingTimeInterval(-20), entry: .manual(unreadable: nil))), delivery: .typedEmail)))),
            ("status-helper-stopped", snapshot(helperStopped)),
            ("status-reinstall-needed", snapshot(reinstall)),
            ("status-action-required-widest-row", snapshot(typedWithoutMessages)),
            ("status-replace-session", snapshot(consent)),
            ("status-renewing", snapshot(machine(signingIn(.started), renewal: true))),
            ("status-connected-readiness-problem", snapshot(machine(connected), readiness: readiness((.notifications, .problem(notificationsOff))))),
            ("status-connected-history", snapshot(machine(connected), statistics: history())),
            // Full routing: the traffic line says that all internet traffic uses the VPN.
            ("status-connected-full-routes", snapshot(fullRoutes)),
            // A reinstall lost Keychain access while connected: the renewal it stops, and the control that shows macOS's
            // dialog at once. Setup's group does not show the password problem a second time.
            ("status-connected-keychain", snapshot(keychainLost, readiness: readiness((.password, .problem(Readiness.Shortfall(
                label: "KAIST password not readable", detail: "", fix: .allowKeychainAccess)))))),
            ("status-needs-keychain", snapshot(machine(.needsKeychainPermission(KeychainWait(problem: .denied(-25337), then: .signIn))))),
            // A sign-in that ended after its SMS request: Retry Now is named for the text it sends.
            ("status-paused", snapshot(machine(.paused(Pause(problem: .signIn(.codeTimedOut(unreadable: nil)), since: now))))),
        ]
        for (name, shown) in panels {
            try render(statusView(shown, layout: .panel, preferences: preferences), named: name, in: folder)
        }
        // The same panel with the merged mark of Connect and its sign-in selected, which shows the most lines under
        // the bar. It has the size of the panel without a selection.
        try render(statusView(snapshot(machine(connected), statistics: history()), layout: .panel, preferences: preferences,
                              selectedTime: now.addingTimeInterval(-55 * 60)),
                   named: "status-connected-history-selected", in: folder)
        // Performance open is taller than the smallest screen leaves, so the panel scrolls, with the scroller in
        // the panel's margin beside the readings.
        try render(statusView(snapshot(machine(connected), statistics: history()), layout: .panel, preferences: preferences,
                              openSections: [.performance]), named: "status-performance-scrolling", in: folder)
        // Performance alone, after a comparison whose tunnel side gave no answer: the reason is named.
        var failedComparison = history()
        failedComparison.recordComparison(RouteComparison(time: now.addingTimeInterval(-30), destination: "143.248.1.177",
                                                          viaVPN: .failure(.noAnswer(seconds: 5)), direct: .success(28)))
        let performance = PerformanceDetails(snapshot: snapshot(machine(connected), statistics: failedComparison), period: .hour,
                                             compare: {})
            .padding(20).frame(width: StatusLayout.width)
        try render(performance, named: "performance-comparison-failed", in: folder)
        // The window at 720 points, as tall as its content.
        try render(statusView(snapshot(machine(connected), statistics: history()), layout: .window, preferences: preferences)
            .frame(width: 720).fixedSize(horizontal: false, vertical: true), named: "window-connected-history-720", in: folder)

        // The history bar with a selected time, as after a click on the recovery, with Clear Selection beside it.
        // Each history picture is taller than the bar, which is drawn from its top, so the background fills it.
        let selected = ConnectionTimeline(statistics: history(), at: now, period: .hour, selectedTime: .constant(now.addingTimeInterval(-30.5 * 60)))
            .padding(20).frame(maxHeight: .infinity, alignment: .top)
        try render(selected, size: NSSize(width: StatusLayout.width, height: 180), named: "history-selection", in: folder)

        // The history bar with the pointer on the renewal's tick, 10 minutes before the end of the 20-point inset
        // bar: the tick highlighted and its events in the selection line.
        let barWidth = Double(StatusLayout.width) - 40
        let hovered = ConnectionTimeline(statistics: history(), at: now, period: .hour, selectedTime: .constant(nil), pointerX: barWidth * 50 / 60)
            .padding(20).frame(maxHeight: .infinity, alignment: .top)
        try render(hovered, size: NSSize(width: StatusLayout.width, height: 180), named: "history-hover", in: folder)

        // A selected mark of six events, 20 minutes before the end: folded, with the count line as the way to the
        // rest, and after choosing it, with every event and the line that folds them again.
        var busy = history()
        let burst = now.addingTimeInterval(-20 * 60)
        busy.recordMarks((0..<6).map { HistoryMark(time: burst.addingTimeInterval(Double($0)), kind: .action(.retry("Retry Now"))) }, at: now)
        for (name, all, height) in [("history-events-folded", false, 180.0), ("history-events-all", true, 240.0)] {
            let view = ConnectionTimeline(statistics: busy, at: now, period: .hour, selectedTime: .constant(burst.addingTimeInterval(5)),
                                          showsAllEvents: all)
                .padding(20).frame(maxHeight: .infinity, alignment: .top)
            try render(view, size: NSSize(width: StatusLayout.width, height: height), named: name, in: folder)
        }

        // The pointer on the merged mark of Connect and its sign-in, 55 minutes before the end, while the recovery is
        // selected: the lines show what a click on the mark would select, the state and both events.
        let hoveredOverSelection = ConnectionTimeline(statistics: history(), at: now, period: .hour,
                                                      selectedTime: .constant(now.addingTimeInterval(-30.5 * 60)),
                                                      pointerX: barWidth * 5 / 60)
            .padding(20).frame(maxHeight: .infinity, alignment: .top)
        try render(hoveredOverSelection, size: NSSize(width: StatusLayout.width, height: 180), named: "history-hover-merged",
                   in: folder)

        // Setup with mixed states: the helper still checking, Messages access a problem, SMS code delivery not known
        // while Messages cannot be read, and the rest ready. The controller observes nothing and is never run.
        var settings = AccountSettings(username: "student")
        settings.desired = false
        let controller = standInController(settings)
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.unreadable(.permission)) },
                                 notifications: { $0(.enabled) })
        let setup = standInSetup(controller, checks: checks)
        setup.refresh()
        // Each tab at the size the window takes for it on the smallest screen: the tab's own height, and Activity's
        // stated height, whose twenty entries scroll.
        let store = try activityRecord(at: folder.appendingPathComponent("example-activity/activity.sqlite3").path)
        let room = SettingsLayout.maxContentHeight(visibleHeight: ScreenRoom.smallestVisibleHeight)
        for tab in ["setup", "general", "account", "activity"] {
            setup.tab = tab
            try render(SettingsView(model: setup, preferences: preferences, activityStore: store, maxHeight: room),
                       named: "settings-\(tab)", in: folder)
        }
        // Setup with a typed SMS code: the two checks of the automatic code are not shown.
        var typed = AccountSettings(username: "student")
        typed.desired = false
        typed.codeDelivery = .typedSMS
        let typedSetup = standInSetup(standInController(typed),
                                      checks: SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) },
                                                          notifications: { $0(.enabled) }))
        typedSetup.refresh()
        typedSetup.tab = "setup"
        try render(SettingsView(model: typedSetup, preferences: preferences, activityStore: store, maxHeight: room),
                   named: "settings-setup-typed", in: folder)
        // Setup with the email code chosen.
        typed.codeDelivery = .typedEmail
        let emailSetup = standInSetup(standInController(typed),
                                      checks: SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) },
                                                          notifications: { $0(.enabled) }))
        emailSetup.refresh()
        emailSetup.tab = "setup"
        try render(SettingsView(model: emailSetup, preferences: preferences, activityStore: store, maxHeight: room),
                   named: "settings-setup-email", in: folder)
        // Account after Change Account or Password…: the form under its own heading, with Cancel and Save.
        try render(AccountView(model: setup, editing: true).padding(.horizontal, SettingsLayout.pageMargin)
                       .padding(.vertical, SettingsLayout.pageVerticalMargin).frame(width: SettingsLayout.width),
                   named: "settings-account-change", in: folder)
        // Account when the saved password needs permission, as after a reinstall: Allow Keychain Access leads, and the
        // button to change the account follows.
        let locked = standInSetup(controller, checks: SetupChecks(
            password: { _ in .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { $0(.unreadable(.permission)) },
            notifications: { $0(.enabled) }))
        locked.refresh()
        locked.tab = "account"
        try render(SettingsView(model: locked, preferences: preferences, activityStore: store, maxHeight: room),
                   named: "settings-account-keychain", in: folder)
        // Account after Allow Keychain Access, for each outcome: its one sentence, and the page the outcome leaves.
        let outcomes: [(String, KeychainAllowance)] = [
            ("lasting", .lasting), ("this-run-only", .thisRunOnly), ("not-saved", .notSaved(errSecNotAvailable)),
            ("denied", .denied), ("cancelled", .cancelled), ("missing", .missing), ("failed", .failed(errSecNotAvailable)),
        ]
        for (name, outcome) in outcomes {
            // What the silent check finds after each outcome: the item reads, is gone after a failed add, or still asks.
            let password: PasswordCheck
            switch outcome {
            case .lasting: password = .readable
            case .missing, .notSaved: password = .missing
            default: password = .unreadable(.denied(errSecInteractionNotAllowed))
            }
            let allowed = standInSetup(controller, checks: SetupChecks(password: { _ in password }, messages: { $0(.read(lastText: nil)) },
                                                                      notifications: { $0(.enabled) }), allowance: outcome)
            allowed.refresh()
            allowed.tab = "account"
            allowed.allowKeychainAccess()
            try render(AccountView(model: allowed).padding(.horizontal, SettingsLayout.pageMargin)
                           .padding(.vertical, SettingsLayout.pageVerticalMargin).frame(width: SettingsLayout.width),
                       named: "settings-account-allowed-\(name)", in: folder)
        }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("example-activity"))

        // The menu bar icon of every state, in color and monochrome, as the menu bar draws it in each appearance.
        let looks = StatusLook.allCases
        let icons = VStack(alignment: .leading, spacing: 12) {
            ForEach([StatusIconStyle.color, .monochrome]) { style in
                HStack(spacing: 16) {
                    ForEach(looks, id: \.self) { look in
                        if let image = StatusIcon(look: look).menuBarImage(style: style, sign: .chainAndPower) {
                            Image(nsImage: image)
                        }
                    }
                }
            }
        }.padding(12)
        try render(icons, named: "menu-bar-icons", in: folder)

        // Every choice of General's Connection Symbol, one per line, in color and monochrome.
        let signs = VStack(alignment: .leading, spacing: 10) {
            ForEach(ConnectionSign.allCases) { sign in
                HStack(spacing: 18) {
                    ForEach([StatusIconStyle.color, .monochrome]) { style in
                        ForEach([StatusLook.off, .connected], id: \.self) { look in
                            if let image = StatusIcon(look: look).menuBarImage(style: style, sign: sign) { Image(nsImage: image) }
                        }
                    }
                    Text(sign.title).textRole(.sentence)
                }
            }
        }.padding(12)
        try render(signs, named: "menu-bar-connection-symbols", in: folder)
        for sign in ConnectionSign.allCases {
            let shown = DisplayPreferences(defaults: UserDefaults(suiteName: "local.auto-kvpn.render-icons")!)
            shown.connectionSign = sign
            shown.iconStyle = sign == .chain ? .monochrome : .color
            try render(GeneralView(preferences: shown).padding(SettingsLayout.pageMargin).frame(width: SettingsLayout.width),
                       named: "settings-general-symbol-\(sign.rawValue)", in: folder)
            var status = snapshot(machine(connected))
            status.connectionSign = sign
            try render(statusView(status, layout: .panel, preferences: preferences), named: "status-symbol-\(sign.rawValue)", in: folder)
        }
        UserDefaults(suiteName: "local.auto-kvpn.render-icons")!.removePersistentDomain(forName: "local.auto-kvpn.render-icons")

        // The Dock icon's state badge on the app icon, in color and monochrome. The badge ignores the appearance.
        let icon = NSImage(contentsOfFile: "macos/App/AppIcon.icns") ?? NSImage(size: NSSize(width: 512, height: 512))
        for (name, look, style) in [("dock-connected-color", StatusLook.connected, StatusIconStyle.color),
                                    ("dock-waiting-for-you-color", .helpPossible, .color),
                                    ("dock-action-required-color", .actionRequired, .color),
                                    ("dock-action-required-monochrome", .actionRequired, .monochrome)] {
            let image = StatusIcon(look: look).dockImage(base: icon, style: style, sign: .chainAndPower)
            try render(Image(nsImage: image).resizable().frame(width: 256, height: 256), size: NSSize(width: 256, height: 256),
                       named: name, in: folder)
        }
    }
}
