// The check round of the readiness list, and account saving. Checks never sign in or display Keychain prompts.
import AppKit
import Combine
import Darwin
import UserNotifications

/// A successful installer starts the app with one empty, user-owned handoff directory.
enum InstallationNotice {
    static func consume(in directory: String = AccountSettings.directory) -> Bool {
        rmdir(directory + "/installation-complete") == 0
    }
}

/// Local feedback for an explicit test. macOS reports whether it accepted the request.
enum TestNotificationState: Equatable {
    case sending
    case bannerAccepted
    case quietAccepted
    case acceptedWithChangedSettings
    case unavailable
    case failed

    var message: String {
        switch self {
        case .sending: return "Sending test…"
        case .bannerAccepted: return "macOS accepted the test. Look for a banner."
        case .quietAccepted: return "macOS accepted the test. Look in Notification Center."
        case .acceptedWithChangedSettings: return "macOS accepted the test. Alert settings changed during the test."
        case .unavailable: return "Test unavailable. Review notification settings."
        case .failed: return "macOS couldn’t schedule the test. Check System Settings → Notifications."
        }
    }
}

/// The places in Settings that show feedback of an action (`Feedback`).
enum FeedbackPlace: CaseIterable {
    /// Setup's Send Test Notification.
    case testNotification
    /// Setup's Automatic SMS switch, when its setting could not be saved.
    case automaticSMS
    /// Account's Save and Allow Keychain Access.
    case account
    /// Activity's Clear Activity.
    case activity
}

/// The readiness list's check round and the Setup and Account tabs' actions, shared by Settings and the menu.
/// The list itself is `readiness`, which Setup and the status panel both read.
final class SetupModel: ObservableObject {
    @Published private(set) var checks = ReadinessChecks()
    @Published private(set) var testNotification: TestNotificationState? {
        didSet { report(testNotification?.message, in: .testNotification) }
    }
    /// The feedback each place of Settings shows now. Leaving the tab ends it (`Feedback`).
    @Published private(set) var feedback: [FeedbackPlace: Feedback] = [:]
    @Published var activity: [String] = []
    @Published var tab = "setup" {
        didSet { if tab != oldValue { endFeedback() } }
    }
    /// Whether this launch follows an installation, read once from `InstallationNotice`, so Setup opens.
    var launchedAfterInstallation = false
    let controller: Controller
    var perform: (Fix) -> Void = { _ in }
    var showStatus: () -> Void = {}
    var remove: () -> Void = {}
    /// Called on the main thread when a whole check has finished.
    var checked: () -> Void = {}
    private(set) var checkedAt = Date.distantPast
    private var pending = 0
    private var refreshAgain = false
    private var notificationCheck = 0
    private var appliedNotificationCheck = 0
    private let probes: SetupChecks
    private let appVersion: String
    private let storePassword: (String, String) throws -> Void
    /// Allow Keychain Access for an account, with a password kept from an earlier attempt whose add failed.
    private let allowAccess: (String, String?) -> (outcome: KeychainAllowance, password: String?)
    /// A password whose item was removed to be replaced and could not be added again (`KeychainAllowance.notSaved`).
    /// Kept in memory until Auto KVPN quits, and added again at the next Allow Keychain Access, so nothing is lost.
    private var unsaved: (username: String, password: String)?
    private let sendTestAlert: (AlertAvailability, @escaping (Bool) -> Void) -> Void
    /// Saving and allowing the password may show the Keychain's dialog, after which Settings comes back.
    private let handOff: HandOff

    init(controller: Controller, checks: SetupChecks = SetupChecks(), appVersion: String = applicationVersion,
         storePassword: @escaping (String, String) throws -> Void = { try savePassword($0, username: $1) },
         allowAccess: @escaping (String, String?) -> (outcome: KeychainAllowance, password: String?) = {
             allowPasswordAccess(username: $0, kept: $1)
         },
         sendTestAlert: @escaping (AlertAvailability, @escaping (Bool) -> Void) -> Void = { _, completion in completion(false) },
         handOff: HandOff = .app) {
        self.controller = controller
        self.handOff = handOff
        probes = checks
        self.appVersion = appVersion
        self.storePassword = storePassword
        self.allowAccess = allowAccess
        self.sendTestAlert = sendTestAlert
    }

    /// The one readiness list, from the machine as it is now and the last check round.
    var readiness: Readiness {
        Readiness(machine: controller.machine, settings: controller.settings, checks: checks,
                  unsavedPassword: unsaved?.username == controller.settings.username, appVersion: appVersion, now: controller.clock)
    }

    var alertAvailability: AlertAvailability { checks.notifications }

    /// The first run, before an account is saved, and the first launch after each installation open
    /// Setup, which leads through the list to Connect.
    var opensAtLaunch: Bool { launchedAfterInstallation || controller.settings.username.isEmpty }

    /// The connection changed, so the views that read `controller.display` and `readiness` draw again.
    func connectionChanged() { objectWillChange.send() }

    func setEmailDelivery(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard controller.canChangeDelivery, enabled != controller.settings.emailDelivery else { return }
        controller.setEmailDelivery(enabled, defaults: defaults)
        refresh()
    }

    func sendTestNotification() {
        guard alertAvailability.canDeliver, testNotification != .sending else { return }
        testNotification = .sending
        checkNotifications { [weak self] availability in
            guard let self else { return }
            guard availability.canDeliver else {
                self.testNotification = .unavailable
                return
            }
            self.sendTestAlert(availability) { [weak self] accepted in
                guard let self else { return }
                if !accepted {
                    self.testNotification = .failed
                } else if self.alertAvailability != availability {
                    self.testNotification = .acceptedWithChangedSettings
                } else {
                    self.testNotification = availability == .quiet ? .quietAccepted : .bannerAccepted
                }
            }
        }
    }

    /// Report what an action in `place` did, replacing the place's earlier feedback. Nil ends it.
    func report(_ text: String?, in place: FeedbackPlace) {
        feedback[place] = text.map { Feedback(text: $0, since: controller.clock) }
    }

    /// The person left the places that show feedback: another tab, or the Settings window closed.
    func endFeedback() {
        // A test still being sent keeps its progress line, and its result reports when it comes.
        if testNotification != .sending { testNotification = nil }
        feedback = feedback.filter { $0.key == .testNotification && testNotification == .sending }
    }

    /// Saving a missing account returns to Setup so the person can choose to connect. Account's feedback says
    /// what happened, also when this throws.
    func saveAccount(username: String, password: String, realm: String) throws {
        do {
            if let failure = controller.settings.loadFailure { throw KVPNError.message(failure.sentence) }
            let returnToSetup = !readiness.isReady(.password) && !controller.settings.desired
            let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
            try handOff.returning { try storePassword(password, name) }
            if unsaved?.username == name { unsaved = nil }
            try controller.updateAccount(username: name, realm: realm, savedPassword: password)
            if returnToSetup { tab = "setup" }
            refresh()
            report("Saved.", in: .account)
        } catch {
            report(error.localizedDescription, in: .account)
            throw error
        }
    }

    /// Allow Keychain Access: macOS asks once, and the password then reads without a dialog (`allowPasswordAccess`).
    /// A requested connection continues with the password, also when access did not last. Account's feedback says the
    /// outcome in its one sentence.
    @discardableResult
    func allowKeychainAccess() -> KeychainAllowance {
        let name = controller.settings.username
        let kept = unsaved.flatMap { $0.username == name ? $0.password : nil }
        let (outcome, password) = handOff.returning { allowAccess(name, kept) }
        if case .notSaved = outcome, let password { unsaved = (name, password) } else if password != nil { unsaved = nil }
        if let password { controller.keychainAccessAllowed(password: password) }
        refresh()
        report(outcome.sentence, in: .account)
        return outcome
    }

    /// The Automatic SMS setting. Off: the next sign-in asks for a typed code, and Messages is not read. When it
    /// cannot be saved, the switch keeps the saved value, and the item's feedback and the diagnostic messages say
    /// why, also when this throws.
    func setAutomaticSMS(_ on: Bool) throws {
        do {
            try controller.setAutomaticSMS(on)
            report(nil, in: .automaticSMS)
            refresh()
        } catch {
            report(error.localizedDescription, in: .automaticSMS)
            controller.note("Automatic SMS could not be turned \(on ? "on" : "off"): \(error.localizedDescription)")
            throw error
        }
    }

    private func finishCheck() {
        guard pending > 0 else { return }
        pending -= 1
        if pending == 0 {
            if refreshAgain { refreshAgain = false; refresh(); return }
            checkedAt = Date()
            checked()
        }
    }

    /// One check round: the silent password check, one Messages check while Automatic SMS is on, and one
    /// notification-settings read. The helper's item comes from the machine's own status poll, so Setup sends
    /// no helper request.
    func refresh() {
        // Account feedback must use a fresh secret-read check even while unrelated checks finish.
        let name = controller.settings.username
        checks.password = name.isEmpty || controller.settings.loadFailure != nil ? .missing : probes.password(name)
        // Coalesce asynchronous requests without mixing results between rounds.
        guard pending == 0 else { refreshAgain = true; return }
        activity = controller.activity.reversed()
        let automatic = controller.settings.readsMessages
        if !automatic { checks.messages = nil }
        pending = automatic ? 2 : 1
        if automatic {
            probes.messages { [weak self] result in
                guard let self else { return }
                self.checks.messages = result
                self.finishCheck()
            }
        }
        checkNotifications { [weak self] _ in self?.finishCheck() }
    }

    /// A later permission reading can arrive before a Setup refresh already in flight.
    private func checkNotifications(_ completion: @escaping (AlertAvailability) -> Void) {
        notificationCheck += 1
        let check = notificationCheck
        probes.notifications { [weak self] availability in
            guard let self else { return }
            if check > self.appliedNotificationCheck {
                self.appliedNotificationCheck = check
                if self.checks.notifications != availability, self.testNotification != .sending {
                    self.testNotification = nil
                }
                self.checks.notifications = availability
            }
            completion(self.alertAvailability)
        }
    }
}

/// Read-only system boundaries of the check round. Every completion is delivered on the main thread.
struct SetupChecks {
    /// A silent Keychain read: whether the password reads without a dialog, and if not, why.
    var password: (String) -> PasswordCheck = { savedPasswordCheck(username: $0) }
    var messages: (@escaping (MessagesCheck) -> Void) -> Void = { completion in
        guard let resources = Bundle.main.resourcePath,
              let python = try? String(contentsOfFile: resources + "/python-path", encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) else {
            completion(.failed)
            return
        }
        DispatchQueue.global().async {
            let result = (try? execute(python, ["-I", resources + "/kvpn_sms.py", "--check"], timeout: 10))?.1 ?? ""
            let value = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any] ?? [:]
            DispatchQueue.main.async { completion(MessagesCheck(json: value)) }
        }
    }
    var notifications: (@escaping (AlertAvailability) -> Void) -> Void = { completion in
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let availability = AlertAvailability(authorization: settings.authorizationStatus,
                showsBanners: settings.alertSetting == .enabled && settings.alertStyle != .none,
                listsAlerts: settings.notificationCenterSetting == .enabled)
            DispatchQueue.main.async { completion(availability) }
        }
    }
}
