// Setup's check round and actions use synthetic responses. No Keychain, Messages, helper or notification
// access occurs.
import AppKit
import SwiftUI
import Testing
@testable import KVPNCore

struct SetupTests {
    /// A Setup model on a fixture whose helper answered one status poll, as the machine's own poll leaves it.
    static func model(_ fixture: ControllerFixture, checks: SetupChecks,
                      allowAccess: @escaping (String, String?) -> (outcome: KeychainAllowance, password: String?) = { _, _ in
                          (.lasting, "synthetic")
                      },
                      storePassword: @escaping (String, String) throws -> Void = { _, _ in },
                      sendTestAlert: @escaping (AlertAvailability, @escaping (Bool) -> Void) -> Void = { _, done in done(false) })
        -> SetupModel {
        fixture.controller.refresh()
        return SetupModel(controller: fixture.controller, checks: checks, appVersion: "test", storePassword: storePassword,
                          allowAccess: allowAccess, sendTestAlert: sendTestAlert, handOff: .none)
    }

    /// Whether the Account tab of `model` draws a password field.
    @MainActor private func showsPasswordField(_ model: SetupModel, editing: Bool = false) -> Bool {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let host = NSHostingView(rootView: AccountView(model: model, editing: editing).frame(width: SettingsLayout.width))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsLayout.width, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return all(host).contains { $0 is NSSecureTextField }
    }

    /// A saved account shows no field to fill in, readable or waiting for permission. The form is there with no
    /// account saved, and after Change Account or Password….
    @Test @MainActor func aSavedAccountShowsNoPasswordFieldUntilThePersonChoosesToChangeIt() {
        _ = NSApplication.shared
        func model(_ password: PasswordCheck) -> SetupModel {
            let model = Self.model(ControllerFixture(), checks: SetupChecks(
                password: { _ in password }, messages: { $0(.read(lastText: nil)) }, notifications: { $0(.enabled) }))
            model.refresh()
            return model
        }
        let saved = model(.readable)
        let locked = model(.unreadable(.denied(errSecInteractionNotAllowed)))
        #expect(locked.readiness.savedPasswordNeedsAccess)
        #expect(!showsPasswordField(saved))
        #expect(!showsPasswordField(locked))
        #expect(showsPasswordField(saved, editing: true))
        #expect(showsPasswordField(locked, editing: true))
        #expect(showsPasswordField(model(.missing)))
    }

    /// The change form belongs to the saved account it was opened for. With no account saved, or with another
    /// account saved, the form is the new account's, without Cancel, whatever was chosen before.
    @Test func theChangeFormBelongsToTheAccountItWasOpenedFor() {
        func readiness(_ password: PasswordCheck) -> Readiness {
            let model = Self.model(ControllerFixture(), checks: SetupChecks(
                password: { _ in password }, messages: { $0(.read(lastText: nil)) }, notifications: { $0(.enabled) }))
            model.refresh()
            return model.readiness
        }
        let student = Account(username: "student", realm: "KAIST Members")
        let other = Account(username: "other", realm: "KAIST Members")
        let readable = readiness(.readable)
        let locked = readiness(.unreadable(.denied(errSecInteractionNotAllowed)))
        #expect(AccountPage(readiness: readable, saved: student, changing: nil) == .saved(changing: false))
        #expect(AccountPage(readiness: readable, saved: student, changing: student) == .saved(changing: true))
        #expect(AccountPage(readiness: locked, saved: student, changing: student) == .locked(changing: true))
        #expect(AccountPage(readiness: readable, saved: student, changing: other) == .saved(changing: false))
        let removed = AccountPage(readiness: readiness(.missing), saved: Account(username: "", realm: "KAIST Members"),
                                  changing: student)
        #expect(removed == .new)
        #expect(removed.showsForm && !removed.changing)
        #expect(!AccountPage.saved(changing: false).showsForm && !AccountPage.locked(changing: false).showsForm)
        #expect(AccountPage.locked(changing: true).showsForm && AccountPage.locked(changing: true).changing)
    }

    @Test func keychainAuthorizationRefreshesAccountReadinessWhileOtherChecksArePending() throws {
        let fixture = ControllerFixture()
        var authorized = false
        var messages: [(MessagesCheck) -> Void] = []
        let checks = SetupChecks(password: { _ in authorized ? .readable : .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { messages.append($0) },
                                 notifications: { $0(.enabled) })
        let model = Self.model(fixture, checks: checks, allowAccess: { _, _ in
            authorized = true
            return (.lasting, "synthetic")
        })
        model.refresh()
        #expect(!model.readiness.isReady(.password))
        model.allowKeychainAccess()
        #expect(model.readiness.isReady(.password))
        #expect(messages.count == 1)
        messages.removeFirst()(.read(lastText: nil))
        #expect(messages.count == 1)
        messages.removeFirst()(.read(lastText: nil))
        #expect(model.readiness.readyToConnect)
        #expect(fixture.authentication.starts == 0)
    }

    /// After the Keychain's dialog for Allow Keychain Access or Save, whether it was allowed or refused, the window
    /// that was key comes back to the front, so Settings shows the result instead of falling behind another app.
    @MainActor @Test func theKeychainDialogReturnsToTheWindowThatAsked() throws {
        _ = NSApplication.shared
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
                                backing: .buffered, defer: false)
        // Created in code, a window would otherwise release itself when closed, under ARC's own release.
        settings.isReleasedWhenClosed = false
        settings.orderFront(nil)
        defer { settings.close() }
        var broughtBack: [NSWindow] = []
        // The window counts as back from the second request on, as when macOS refuses the first.
        var later: [() -> Void] = []
        let handOff = HandOff(keyWindow: { settings }, bringBack: { broughtBack.append($0) },
                              isBack: { _ in broughtBack.count >= 2 }, after: { _, work in later.append(work) }, log: nil)
        let fixture = ControllerFixture()
        var refuse = false
        var duringDialog: [Int] = []
        fixture.controller.refresh()
        let model = SetupModel(controller: fixture.controller,
                               checks: SetupChecks(password: { _ in .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { $0(.read(lastText: nil)) },
                                                   notifications: { $0(.enabled) }),
                               appVersion: "test", storePassword: { _, _ in },
                               allowAccess: { _, _ in
                                   duringDialog.append(broughtBack.count)
                                   return refuse ? (.denied, nil) : (.lasting, "synthetic")
                               }, handOff: handOff)
        model.allowKeychainAccess()
        #expect(broughtBack == [settings])
        // Not back after the first request: the return is asked again, once, and no more when the window is back.
        #expect(later.count == HandOff.retryDelays.count)
        later.forEach { $0() }
        later = []
        #expect(broughtBack == [settings, settings])
        refuse = true
        #expect(model.allowKeychainAccess() == .denied)
        #expect(broughtBack == [settings, settings, settings])
        later.forEach { $0() }
        later = []
        #expect(broughtBack == [settings, settings, settings])
        try model.saveAccount(username: "synthetic", password: "test-password", realm: "KAIST Members")
        #expect(broughtBack.count == 4)
        // Each time the window came back only after the dialog ended.
        #expect(duringDialog == [0, 2])
        // A window that closed meanwhile, such as the panel, stays closed.
        settings.orderOut(nil)
        model.allowKeychainAccess()
        #expect(broughtBack.count == 4)
    }

    @Test func explicitKeychainAuthorizationUsesTheSavedAccountAndPreservesItsTunnel() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        var authorized = false
        let checks = SetupChecks(password: { _ in authorized ? .readable : .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { $0(.read(lastText: nil)) },
                                 notifications: { $0(.enabled) })
        let model = Self.model(fixture, checks: checks, allowAccess: { name, _ in
            #expect(name == "synthetic")
            authorized = true
            return (.lasting, "synthetic")
        })
        let before = fixture.requests
        model.refresh()
        model.allowKeychainAccess()
        #expect(model.readiness.readyToConnect)
        // Setup sends no helper request of its own.
        #expect(fixture.requests == before)
        #expect(fixture.controller.display.connection == .connected)
    }

    @Test func emailDeliverySkipsMessagesAndPreservesSMSSettings() throws {
        let fixture = ControllerFixture()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var reads = 0
        let checks = SetupChecks(password: { _ in .readable }, messages: { reads += 1; $0(.read(lastText: nil)) },
                                 notifications: { $0(.enabled) })
        let model = Self.model(fixture, checks: checks)
        fixture.controller.setEmailDelivery(true, defaults: defaults)
        model.refresh()
        #expect(defaults.bool(forKey: AccountSettings.emailKey))
        #expect(reads == 0)
        #expect(model.readiness.state(.messagesAccess) == .offByChoice)
        fixture.controller.setEmailDelivery(false, defaults: defaults)
        #expect(fixture.controller.settings.readsMessages)
        fixture.controller.setEmailDelivery(true, defaults: defaults)
        fixture.controller.connect()
        #expect(fixture.authentication.settings?.emailDelivery == true)
        #expect(fixture.authentication.settings?.readsMessages == false)
        fixture.controller.setEmailDelivery(false, defaults: defaults)
        #expect(fixture.controller.settings.emailDelivery)
    }

    @Test func automaticSMSOffIsSavedSkipsMessagesAndReachesTheNextSignIn() throws {
        let fixture = ControllerFixture()
        var messageChecks = 0
        let checks = SetupChecks(password: { _ in .readable }, messages: { messageChecks += 1; $0(.unreadable(.permission)) },
                                 notifications: { $0(.enabled) })
        let model = Self.model(fixture, checks: checks)
        model.refresh()
        #expect(messageChecks == 1)
        #expect(model.readiness.summary == "1 problem: Full Disk Access off")
        try model.setAutomaticSMS(false)
        #expect(!fixture.saved.automaticSMS)
        #expect(messageChecks == 1)
        #expect(model.readiness.summary == "Ready")
        #expect(model.readiness.state(.messagesAccess) == .offByChoice)
        fixture.controller.connect()
        #expect(fixture.authentication.settings?.automaticSMS == false)
    }

    /// An Automatic SMS setting that cannot be saved keeps the saved value and says why in its item and the
    /// diagnostic messages. The next save that succeeds ends the sentence.
    @Test func automaticSMSThatCannotBeSavedSaysWhy() throws {
        let fixture = ControllerFixture()
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) },
                                 notifications: { $0(.enabled) })
        let model = Self.model(fixture, checks: checks)
        fixture.saveError = KVPNError.message("Preferences could not be written.")
        #expect(throws: KVPNError.self) { try model.setAutomaticSMS(false) }
        #expect(fixture.controller.settings.automaticSMS)
        #expect(model.feedback[.automaticSMS]?.text == "Preferences could not be written.")
        #expect(fixture.controller.activity.last?.hasSuffix("Automatic SMS could not be turned off: Preferences could not be written.") == true)
        fixture.saveError = nil
        try model.setAutomaticSMS(false)
        #expect(!fixture.saved.automaticSMS)
        #expect(model.feedback[.automaticSMS] == nil)
    }

    @Test func deniedNotificationsDoNotBlockCompletedSetup() {
        let fixture = ControllerFixture()
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) },
                                 notifications: { $0(.off) })
        let model = Self.model(fixture, checks: checks)
        model.refresh()
        #expect(model.readiness.readyToConnect)
        #expect(model.readiness.connectBlocker == nil)
        #expect(model.readiness.fix(.notifications) == .notificationSettings)
    }

    @Test func notificationTestUsesTheCurrentDeliveryModeWithoutTouchingTheTunnel() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        var availability = AlertAvailability.enabled
        var submitted: [AlertAvailability] = []
        var complete: ((Bool) -> Void)?
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.failed) }, notifications: { $0(availability) })
        let model = Self.model(fixture, checks: checks, sendTestAlert: { style, completion in
            submitted.append(style)
            complete = completion
        })
        let requestsBeforeTest = fixture.requests
        model.refresh()
        availability = .quiet
        model.sendTestNotification()
        model.sendTestNotification()
        #expect(submitted == [.quiet])
        #expect(model.testNotification == .sending)
        #expect(model.alertAvailability == .quiet)
        complete?(true)
        #expect(model.testNotification == .quietAccepted)

        availability = .enabled
        model.sendTestNotification()
        #expect(submitted == [.quiet, .enabled])
        complete?(false)
        #expect(model.testNotification == .failed)

        model.sendTestNotification()
        availability = .off
        model.refresh()
        complete?(true)
        #expect(model.testNotification == .acceptedWithChangedSettings)

        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.requests == requestsBeforeTest)
        #expect(fixture.authentication.starts == 1)
    }

    /// Every place that reports what an action did ends its feedback by one rule (`Feedback`): the next action in
    /// the place replaces it, leaving the tab, closing Settings or opening the panel again ends it, and it ends
    /// `Feedback.lifetime` seconds after it appeared. The places: Setup's test notification and Automatic SMS,
    /// Account's Save and Allow Keychain Access, Activity's Clear Activity and the panel's comparison note.
    @Test func everyFeedbackEndsByOneRule() throws {
        let fixture = ControllerFixture()
        var refuse = false
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) }, notifications: { $0(.enabled) })
        let model = Self.model(fixture, checks: checks, allowAccess: { _, _ in refuse ? (.denied, nil) : (.lasting, "synthetic") },
                               sendTestAlert: { _, done in done(true) })
        model.refresh()
        model.sendTestNotification()
        model.allowKeychainAccess()
        // Clear Activity reports its failure through the same call from its view.
        model.report("Saved activity could not be cleared.", in: .activity)
        fixture.saveError = KVPNError.message("Preferences could not be written.")
        #expect(throws: KVPNError.self) { try model.setAutomaticSMS(false) }
        fixture.saveError = nil
        #expect(Set(model.feedback.keys) == Set(FeedbackPlace.allCases))
        #expect(model.feedback[.testNotification]?.text == "macOS accepted the test. Look for a banner.")
        #expect(model.feedback[.account]?.text == KeychainAllowance.lasting.sentence)
        let since = fixture.now
        for feedback in model.feedback.values {
            #expect(feedback.since == since)
            // The view draws the sentence first at a date at which it shows, so it is ever seen.
            #expect(feedback.isCurrent(at: feedback.dates[0]) && !feedback.isCurrent(at: feedback.dates[1]))
            #expect(feedback.isCurrent(at: since.addingTimeInterval(Feedback.lifetime - 1)))
            #expect(!feedback.isCurrent(at: since.addingTimeInterval(Feedback.lifetime)))
        }

        // The next action in the same place replaces its feedback, and its time starts again.
        fixture.now.addTimeInterval(30)
        refuse = true
        #expect(model.allowKeychainAccess() == .denied)
        #expect(model.feedback[.account] == Feedback(text: KeychainAllowance.denied.sentence, since: fixture.now))

        // Leaving the tab ends every place's feedback, and so does closing Settings.
        model.tab = "account"
        #expect(model.feedback.isEmpty)
        #expect(model.testNotification == nil)
        model.sendTestNotification()
        #expect(model.feedback[.testNotification] != nil)
        model.endFeedback()
        #expect(model.feedback.isEmpty)

        // The panel's comparison note ends after its lifetime, and when the panel opens again.
        fixture.controller.compareRoutes {}
        #expect(fixture.controller.display.comparisonNote?.text == "Connect before comparing the two routes.")
        fixture.now.addTimeInterval(Feedback.lifetime)
        #expect(fixture.controller.display.comparisonNote == nil)
        fixture.controller.compareRoutes {}
        #expect(fixture.controller.display.comparisonNote != nil)
        fixture.controller.refresh()
        #expect(fixture.controller.display.comparisonNote == nil)
    }

    @Test func notificationTestChecksPermissionAgainAndUpdatesSetup() throws {
        var readings: [(AlertAvailability) -> Void] = []
        var sent = false
        let checks = SetupChecks(password: { _ in .unreadable(.denied(errSecInteractionNotAllowed)) }, messages: { $0(.failed) }, notifications: { readings.append($0) })
        let model = SetupModel(controller: ControllerFixture(settings: AccountSettings()).controller, checks: checks,
                               sendTestAlert: { _, _ in sent = true })
        model.refresh()
        let answerEnabled = try #require(readings.last)
        answerEnabled(.enabled)
        model.refresh()
        let oldRefresh = try #require(readings.last)
        model.sendTestNotification()
        let answerOff = try #require(readings.last)
        answerOff(.off)
        oldRefresh(.enabled)
        #expect(!sent)
        #expect(model.alertAvailability == .off)
        #expect(model.testNotification == .unavailable)
    }

    @Test func installationNoticeIsConsumedOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("installation-complete")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        #expect(InstallationNotice.consume(in: directory.path))
        #expect(!InstallationNotice.consume(in: directory.path))
    }

    @Test func theFirstRunAndEachInstallationOpenSetup() {
        let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.failed) }, notifications: { $0(.enabled) })
        let firstRun = SetupModel(controller: ControllerFixture(settings: AccountSettings()).controller, checks: checks)
        #expect(firstRun.opensAtLaunch)
        let saved = SetupModel(controller: ControllerFixture(settings: AccountSettings(username: "example")).controller,
                               checks: checks)
        #expect(!saved.opensAtLaunch)
        saved.launchedAfterInstallation = true
        #expect(saved.opensAtLaunch)
    }

    @Test func repeatedChecksCoalesceWithoutMixingAsynchronousResults() {
        var messages: [(MessagesCheck) -> Void] = []
        var notifications: [(AlertAvailability) -> Void] = []
        let checks = SetupChecks(password: { _ in .readable }, messages: { messages.append($0) },
                                 notifications: { notifications.append($0) })
        let fixture = ControllerFixture()
        let model = Self.model(fixture, checks: checks)
        var finished = 0
        model.checked = { finished += 1 }
        model.refresh()
        model.refresh()
        model.refresh()
        #expect(messages.count == 1)
        messages[0](.unreadable(.database))
        #expect(finished == 0)
        notifications[0](.off)
        #expect(messages.count == 2)
        #expect(finished == 0)
        messages[1](.read(lastText: nil))
        notifications[1](.enabled)
        #expect(finished == 1)
        #expect(model.readiness.summary == "Ready")
    }

    @Test func firstAccountSaveReturnsToSetupWithoutStartingAuthentication() throws {
        let fixture = ControllerFixture()
        fixture.initial = AccountSettings()
        var savedUser = ""
        let checks = SetupChecks(password: { $0 == savedUser ? .readable : .missing }, messages: { $0(.read(lastText: nil)) },
                                 notifications: { $0(.notRequested) })
        let model = Self.model(fixture, checks: checks, storePassword: { _, name in savedUser = name })
        model.refresh()
        #expect(!model.readiness.readyToConnect)
        #expect(model.readiness.fix(.password) == .account)
        #expect(model.opensAtLaunch)
        model.tab = "account"
        try model.saveAccount(username: " example ", password: "test-password", realm: "KAIST Members")
        #expect(model.tab == "setup")
        #expect(model.readiness.readyToConnect)
        #expect(fixture.saved.username == "example")
        #expect(!fixture.saved.desired)
        #expect(fixture.authentication.starts == 0)
    }
}
