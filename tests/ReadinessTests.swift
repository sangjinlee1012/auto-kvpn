// The one readiness list, derived from synthetic machines and check rounds. No Keychain, Messages, helper or
// notification access occurs.
import Foundation
import Testing
@testable import KVPNCore

struct ReadinessTests {
    static let now = Date(timeIntervalSince1970: 100_000)

    /// A machine whose helper answered with `status`, as the status poll leaves it.
    static func machine(helper status: HelperStatus? = .stopped, requested: Bool = false) -> Machine {
        var machine = Machine(requested: requested, account: Account(username: "synthetic", realm: "KAIST Members"),
                              build: "test", at: now)
        machine.helper.status = status
        if status != nil { machine.helper.compatibility = .compatible }
        return machine
    }

    static let healthy = ReadinessChecks(password: .readable, messages: .read(lastText: now.addingTimeInterval(-9 * 3600)),
                                         notifications: .enabled)

    static func readiness(_ machine: Machine = machine(), settings: AccountSettings = AccountSettings(username: "synthetic"),
                          checks: ReadinessChecks = healthy, appVersion: String = "test") -> Readiness {
        Readiness(machine: machine, settings: settings, checks: checks, appVersion: appVersion, now: now)
    }

    /// Setup lists every item once: four at its first level, and Messages access and SMS code delivery as the parts
    /// of Verification code, the one setting they serve.
    @Test func setupListsEveryItemOnceWithTheSMSChecksUnderVerificationCode() {
        let listed = Readiness.Item.listed
        #expect(listed.map(\.title) == ["System helper", "KAIST password", "Notifications", "Verification code"])
        #expect(Readiness.Item.verificationCode.parts.map(\.title) == ["Messages access", "SMS code delivery"])
        let all = listed + listed.flatMap(\.parts)
        #expect(all.count == Readiness.Item.allCases.count && Set(all) == Set(Readiness.Item.allCases))
        #expect(listed.flatMap(\.parts).allSatisfy { $0.parts.isEmpty })
    }

    /// Each item's name says what is checked, and while it is checked its sentence says what it is and why the app
    /// needs it, so no item needs a help button.
    @Test func everyItemSaysWhatItIsInEveryState() {
        #expect(Readiness.Item.allCases.map(\.title) == ["System helper", "KAIST password", "Messages access",
                                                         "SMS code delivery", "Notifications", "Verification code"])
        let checking = Readiness(states: [:])
        for item in Readiness.Item.allCases {
            #expect(checking.detail(item) == "Checking. " + item.purpose)
        }
        #expect(Set(Readiness.Item.allCases.map(\.purpose)).count == Readiness.Item.allCases.count)
        #expect(checking.detail(.codeDelivery) == "Checking. The KVPN text with each sign-in code must reach Messages on this Mac.")
    }

    /// A password that is not saved asks to be typed, and a saved one that macOS will not hand over without
    /// asking leads Account with Allow Keychain Access, also when the connection's own read found it so.
    @Test func aMissingPasswordAndOneThatNeedsPermissionHaveTheirOwnFix() {
        let missing = Self.readiness(checks: ReadinessChecks(password: .missing, messages: nil, notifications: .enabled))
        #expect(missing.problems.first?.shortfall.label == "KAIST password not saved")
        #expect(missing.detail(.password) == "No KAIST password is saved for synthetic. Enter it in Account.")
        #expect(!missing.savedPasswordNeedsAccess)
        let locked = Self.readiness(checks: ReadinessChecks(password: .unreadable(.denied(errSecInteractionNotAllowed)),
                                                           messages: nil, notifications: .enabled))
        #expect(locked.problems.first?.shortfall.label == "KAIST password not readable")
        #expect(locked.detail(.password) == "Your KAIST password is saved, and macOS asks before Auto KVPN reads it. "
            + "Choose Allow Keychain Access…, then Allow in the macOS dialog.")
        #expect(locked.savedPasswordNeedsAccess)
        #expect(locked.fix(.password) == .allowKeychainAccess && missing.fix(.password) == .account)

        // A connection whose own read was refused names that cause, and leads with the same step.
        var machine = Self.machine(requested: true)
        var request = Requested(phase: .observing)
        request.credential = .unavailable(.denied(errSecAuthFailed))
        machine.connection = .requested(request)
        let refused = Self.readiness(machine, checks: Self.healthy)
        #expect(refused.detail(.password) == Problem.keychain(.denied(errSecAuthFailed)).sentence)
        #expect(refused.savedPasswordNeedsAccess)
        request.credential = .held
        machine.connection = .requested(request)
        #expect(!Self.readiness(machine, checks: ReadinessChecks(password: .missing, messages: nil, notifications: .enabled))
            .savedPasswordNeedsAccess)
    }

    /// A password the connection holds in memory is ready only while the Keychain reads it without a dialog too,
    /// because the next launch reads it from there. Otherwise the item says that the copy lasts until Auto KVPN quits.
    @Test func aPasswordHeldOnlyInMemoryIsNotReady() {
        var machine = Self.machine(requested: true)
        var request = Requested(phase: .observing)
        request.credential = .held
        machine.connection = .requested(request)
        #expect(Self.readiness(machine, checks: Self.healthy).isReady(.password))
        let oneRead = Self.readiness(machine, checks: ReadinessChecks(password: .unreadable(.denied(-25337)), messages: nil,
                                                                     notifications: .enabled))
        #expect(oneRead.problems.first?.shortfall.label == "KAIST password kept for this run only")
        #expect(oneRead.detail(.password).contains("in memory until it quits"))
        #expect(oneRead.savedPasswordNeedsAccess)
        #expect(!oneRead.readyToConnect)
        // Adding the password again failed after its item was removed: Auto KVPN holds it, and says so.
        let unsaved = Readiness(machine: Self.machine(), settings: AccountSettings(username: "synthetic"),
                                checks: ReadinessChecks(password: .missing, messages: nil, notifications: .enabled),
                                unsavedPassword: true, appVersion: "test", now: Self.now)
        #expect(unsaved.problems.first?.shortfall.label == "KAIST password not saved")
        #expect(unsaved.detail(.password).contains("keeps it in memory until it quits"))
        #expect(unsaved.savedPasswordNeedsAccess)
    }

    @Test func everyItemHasAStateAndEveryProblemCountsWithItsFix() {
        var unanswered = Self.machine(helper: nil)
        unanswered.helper.unanswered = HelperLink.unansweredLimit
        let worst = Self.readiness(unanswered, settings: AccountSettings(),
                                   checks: ReadinessChecks(password: .unreadable(.denied(errSecInteractionNotAllowed)), messages: .unreadable(.permission),
                                                           notifications: .off))
        #expect(Set(worst.states.keys) == Set(Readiness.Item.allCases))
        #expect(worst.problems.map(\.item) == [.helper, .password, .messagesAccess, .notifications])
        #expect(worst.fix(.helper) == .restartHelper)
        #expect(worst.fix(.password) == .account)
        #expect(worst.fix(.messagesAccess) == .fullDiskAccess)
        #expect(worst.fix(.notifications) == .notificationSettings)
        // SMS code delivery cannot be known while Messages cannot be read. Messages access already counts.
        guard case .unknown = worst.state(.codeDelivery) else { Issue.record("SMS code delivery claimed a state"); return }
        #expect(worst.summary == "4 problems")
        #expect(!worst.readyToConnect)

        let healthy = Self.readiness()
        #expect(healthy.problems.isEmpty)
        #expect(Readiness.Item.allCases.allSatisfy(healthy.isReady))
        #expect(healthy.readyToConnect)
    }

    @Test(arguments: [CodeDelivery.typedSMS, .typedEmail])
    func aTypedCodeIsAChoiceAndNotAProblem(delivery: CodeDelivery) {
        var settings = AccountSettings(username: "synthetic")
        settings.codeDelivery = delivery
        // Messages is not read for a typed code, so the round has no Messages check.
        let readiness = Self.readiness(settings: settings, checks: ReadinessChecks(password: .readable, messages: nil,
                                                                                   notifications: .enabled))
        for item in [Readiness.Item.messagesAccess, .codeDelivery] {
            #expect(readiness.state(item) == .offByChoice)
        }
        #expect(readiness.summary == "Ready")
        // The setting's own sentence says what each sign-in asks for.
        #expect(readiness.state(.verificationCode) == .ready(delivery.detail))
        #expect(readiness.detail(.verificationCode).contains(delivery.byEmail ? "KAIST's email" : "KVPN text"))
    }

    @Test func aHelperThatDoesNotAnswerOrDiffersNeverLooksReady() {
        var unanswered = Self.machine(helper: .stopped)
        unanswered.helper.unanswered = HelperLink.unansweredLimit
        var incompatible = Self.machine(helper: nil)
        incompatible.helper.compatibility = .incompatible(found: FormatVersion(major: 999, minor: 0))
        var otherBuild = HelperStatus.stopped
        otherBuild.build.version = "0.3.17"
        for (machine, fix) in [(unanswered, Fix.restartHelper), (incompatible, .reinstall),
                               (Self.machine(helper: otherBuild), .reinstall)] {
            let readiness = Self.readiness(machine)
            #expect(readiness.fix(.helper) == fix)
            #expect(readiness.connectBlocker != nil)
            #expect(!readiness.readyToConnect)
        }
        #expect(Self.readiness(Self.machine(helper: otherBuild)).detail(.helper)
                == "The system helper is version 0.3.17 and this app is test. " + Problem.reinstallStep)
        // Versions with build metadata: app and helper of one build match, of two builds of one tag do not.
        var tagged = HelperStatus.stopped
        tagged.build.version = "0.4.0+3.g1a2b3c4"
        #expect(Self.readiness(Self.machine(helper: tagged), appVersion: "0.4.0+3.g1a2b3c4").fix(.helper) == nil)
        #expect(Self.readiness(Self.machine(helper: tagged), appVersion: "0.4.0+4.g5d6e7f8").fix(.helper) == .reinstall)
        // Before the first status poll answers the item is still being checked, not ready.
        #expect(Self.readiness(Self.machine(helper: nil)).state(.helper) == .checking)
    }

    /// The Messages check reads codes and a time from `kvpn_sms.py --check`, never a sentence.
    @Test func eachMessagesCheckResultMapsToItsItem() {
        let read = MessagesCheck(json: ["ready": true, "reason": NSNull(), "last_text_at": 64_000.0])
        #expect(read == .read(lastText: Date(timeIntervalSince1970: 64_000)))
        #expect(MessagesCheck(json: ["ready": false, "reason": "no-sender"]) == .read(lastText: nil))
        #expect(MessagesCheck(json: ["ready": false, "reason": "permission"]) == .unreadable(.permission))
        #expect(MessagesCheck(json: ["ready": false, "reason": "unexpected"]) == .failed)
        #expect(MessagesCheck(json: [:]) == .failed)
        let cases: [(MessagesCheck, access: Fix?, accessReady: Bool, texts: String)] = [
            (.unreadable(.permission), .fullDiskAccess, false, "unknown"),
            (.unreadable(.database), nil, false, "unknown"),
            (.failed, nil, false, "unknown"),
            (.unreadable(.noMessages), nil, true, "problem"),
            (.read(lastText: nil), nil, true, "ready"),
        ]
        for (check, access, accessReady, texts) in cases {
            let readiness = Self.readiness(checks: ReadinessChecks(password: .readable, messages: check, notifications: .enabled))
            #expect(readiness.fix(.messagesAccess) == access)
            #expect(readiness.isReady(.messagesAccess) == accessReady)
            switch readiness.state(.codeDelivery) {
            case .unknown: #expect(texts == "unknown")
            case .problem(let shortfall):
                #expect(texts == "problem")
                #expect(shortfall.fix == .messages)
            case .ready: #expect(texts == "ready")
            default: Issue.record("unexpected SMS code delivery state for \(check)")
            }
            // Connect needs only the helper and the password.
            #expect(readiness.readyToConnect)
        }
    }

    @Test func anOldTextIsReadyAndOnlyAMissingRequestedTextFails() {
        // Nine hours between renewals is normal.
        #expect(Self.readiness().state(.codeDelivery) == .ready("KVPN texts reach Messages on this Mac. Last one arrived 9 h ago."))
        let threeDays = ReadinessChecks(password: .readable, messages: .read(lastText: Self.now.addingTimeInterval(-3 * 86_400)),
                                        notifications: .enabled)
        #expect(Self.readiness(checks: threeDays).state(.codeDelivery) == .ready("KVPN texts reach Messages on this Mac. Last one arrived 3 days ago."))

        // A requested text that did not come while Messages was read turns the item red.
        var missed = Self.machine()
        missed.requestedText = .missing(since: Self.now.addingTimeInterval(-60))
        let failed = Self.readiness(missed)
        #expect(failed.fix(.codeDelivery) == .messages)
        #expect(failed.summary == "1 problem: Requested KVPN text not received")
        // The text may be on the iPhone and not forwarded, or KAIST may not have sent it.
        #expect(failed.detail(.codeDelivery) == "The last requested KVPN text did not reach this Mac before the sign-in's "
            + "deadline. If it is on your iPhone, check Settings → Apps → Messages → Text Message Forwarding for this Mac. "
            + "If the KVPN text is not on your iPhone either, KAIST did not send it or it has not arrived yet.")
        // Messages access itself works.
        #expect(failed.isReady(.messagesAccess))

        // A later text, read by the next check or by the next sign-in, shows forwarding works again.
        let later = ReadinessChecks(password: .readable, messages: .read(lastText: Self.now.addingTimeInterval(-10)),
                                    notifications: .enabled)
        #expect(Self.readiness(missed, checks: later).isReady(.codeDelivery))
        // A typed code KAIST accepted after the text was due shows the text reached the iPhone and not this Mac.
        var typed = Self.machine()
        typed.requestedText = .typedInstead(since: Self.now.addingTimeInterval(-60))
        #expect(Self.readiness(typed).fix(.codeDelivery) == .messages)
        #expect(Self.readiness(typed).detail(.codeDelivery)
                == "This Mac did not receive that code. Check Text Message Forwarding on your iPhone.")
        #expect(Self.readiness(typed, checks: later).isReady(.codeDelivery))
        missed.requestedText = .arrived(Self.now.addingTimeInterval(-30))
        #expect(Self.readiness(missed, checks: ReadinessChecks(password: .readable, messages: .read(lastText: nil),
                                                               notifications: .enabled)).state(.codeDelivery)
                == .ready("KVPN texts reach Messages on this Mac. Last one arrived 30 s ago."))
    }

    /// A Keychain warning on a working tunnel shows Connected, and the password item carries the problem.
    @Test func aKeychainWarningOnAWorkingTunnelIsThePasswordItemsProblem() {
        var bench = MachineBench()
        bench.connect()
        guard case .requested(var request) = bench.machine.connection else { Issue.record("not requested"); return }
        request.credential = .unavailable(.denied(-25293))
        bench.machine.connection = .requested(request)
        #expect(bench.display.connection == .connected)
        let readiness = Readiness(machine: bench.machine, settings: AccountSettings(username: "synthetic"),
                                  checks: Self.healthy, appVersion: "test", now: bench.now)
        #expect(readiness.summary == "1 problem: KAIST password not readable")
        // The state already names the cause and offers its fix, so Setup's group does not repeat it.
        var shown = StatusSnapshot(display: bench.display)
        shown.readiness = readiness
        #expect(shown.setupGroup == nil)
        #expect(shown.actionRow.leading.first?.title == Fix.allowKeychainAccess.title)
        #expect(readiness.detail(.password) == Problem.keychain(.denied(-25293)).sentence)
    }

    /// Setup's group in a connected status, whose state names no Setup item.
    static func group(_ readiness: Readiness) -> SetupGroup? {
        var shown = StatusSnapshot(display: Display(DisplayTests.machine(.connected(DisplayTests.up)), at: DisplayTests.now))
        shown.readiness = readiness
        return shown.setupGroup
    }

    @Test func thePanelLineForNoneOneAndSeveralProblems() {
        let ready = Self.readiness()
        #expect(ready.summary == "Ready")
        #expect(Self.group(ready) == nil)

        let checking = Self.readiness(checks: ReadinessChecks(password: .readable, messages: nil, notifications: .enabled))
        #expect(checking.summary == "Checking")
        #expect(Self.group(checking) == nil)

        let notifications = Self.readiness(checks: ReadinessChecks(password: .readable, messages: Self.healthy.messages,
                                                                   notifications: .notRequested))
        #expect(notifications.summary == "1 problem: Notifications off")
        #expect(Self.group(notifications)?.action == .fix(.notifications, .allowNotifications))
        #expect(Fix.allowNotifications.title == "Allow Notifications")

        // One problem that no single click fixes leads to Setup.
        let busy = Self.readiness(checks: ReadinessChecks(password: .readable, messages: .unreadable(.database),
                                                          notifications: .enabled))
        #expect(busy.summary == "1 problem: Messages unreadable")
        #expect(Self.group(busy)?.action == .openSetup)

        let several = Self.readiness(checks: ReadinessChecks(password: .unreadable(.denied(errSecInteractionNotAllowed)), messages: .unreadable(.permission),
                                                             notifications: .off))
        #expect(several.summary == "3 problems")
        #expect(Self.group(several)?.action == .openSetup)
        #expect(Self.group(several)?.summary == "3 problems")
    }

    /// The status view shows Setup only when it has a problem: "Ready" and "Checking" ask nothing of the person.
    @Test func theStatusViewShowsSetupOnlyForProblems() {
        var shown = StatusSnapshot(display: Display(DisplayTests.machine(.connected(DisplayTests.up)), at: DisplayTests.now))
        shown.readiness = Self.readiness()
        #expect(shown.setupGroup == nil)
        shown.readiness = Self.readiness(checks: ReadinessChecks(password: .readable, messages: nil, notifications: .enabled))
        #expect(shown.setupGroup == nil)
        shown.readiness = Self.readiness(checks: ReadinessChecks(password: .readable, messages: Self.healthy.messages,
                                                                 notifications: .notRequested))
        #expect(shown.setupGroup?.summary == "1 problem: Notifications off")
        shown.readiness = nil
        #expect(shown.setupGroup == nil)
    }

    /// A cause the connection's state shows, with its fix in the action row, is not shown again in Setup's group,
    /// which keeps the other problems.
    @Test func aCauseTheStateShowsIsNotRepeatedInSetup() {
        // Helper stopped: the state and Setup's System helper read the same unanswered helper.
        var stopped = DisplayTests.machine(.blocked(Blocked(problem: .helperUnanswered)))
        stopped.helper.unanswered = HelperLink.unansweredLimit
        var shown = StatusSnapshot(display: Display(stopped, at: DisplayTests.now))
        let readiness = Self.readiness(stopped)
        #expect(readiness.problems.map(\.item).contains(.helper))
        shown.readiness = readiness
        #expect(shown.stateSetupItem == .helper)
        #expect(shown.setupGroup == nil)
        shown.readiness = Self.readiness(stopped, checks: ReadinessChecks(password: .readable, messages: Self.healthy.messages,
                                                                          notifications: .notRequested))
        #expect(shown.setupGroup?.summary == "1 problem: Notifications off")

        // Setup required: the state is the blocker, and the blocker's fix leads the action row.
        let missing = Readiness.Shortfall(label: "KAIST account not saved", detail: "Save your KAIST ID and password.",
                                          fix: .account)
        var off = Self.machine()
        off.connection = .off(Off())
        var setupRequired = StatusSnapshot(display: Display(off, at: Self.now))
        setupRequired.readiness = Readiness(states: [.password: .problem(missing)])
        #expect(setupRequired.shield.needsSetup)
        #expect(setupRequired.setupGroup == nil)
        #expect(setupRequired.actionRow.leading.first?.title == Fix.account.title)
    }
}
