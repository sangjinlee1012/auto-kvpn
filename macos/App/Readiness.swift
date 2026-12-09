// The one list of what Auto KVPN needs from this Mac and the iPhone (RDY-1). Setup shows every item with its
// state and fix, and the status panel shows its summary line (RDY-4). Both read one `Readiness` value, built
// from the machine and one check round, so they cannot disagree.
import Foundation

/// What a silent Keychain read of the saved KAIST password found. A missing password and one that needs
/// permission have different fixes, so they are told apart: typing the password in Account, or allowing access to
/// the saved one.
enum PasswordCheck: Equatable {
    case readable
    /// No password is saved for the account.
    case missing
    /// A password is saved, but it does not read without a dialog, for this reason.
    case unreadable(KeychainProblem)
}

/// The results of one check round outside the machine. Nil while that check has not answered.
struct ReadinessChecks: Equatable {
    /// Whether the saved KAIST password reads without a Keychain dialog.
    var password: PasswordCheck?
    /// One `kvpn_sms.py --check`. Nil also while Automatic SMS is off, because Messages is then not read.
    var messages: MessagesCheck?
    var notifications = AlertAvailability.checking
}

/// One `kvpn_sms.py --check`, read from its JSON. It reports a time only, never a text or a code (PRG-5).
enum MessagesCheck: Equatable {
    /// Messages was read. `lastText` is when the newest KVPN text of the one KVPN sender arrived, nil when no
    /// single KVPN sender sent a code in the last 30 days.
    case read(lastText: Date?)
    /// Messages cannot be read for this reason, or holds no texts at all (`noMessages`).
    case unreadable(SMSReason)
    /// The check did not run, or answered in a way this app does not know.
    case failed

    init(json value: [String: Any]) {
        if value["ready"] as? Bool == true {
            self = .read(lastText: (value["last_text_at"] as? Double).map(Date.init(timeIntervalSince1970:)))
            return
        }
        switch (value["reason"] as? String).flatMap(SMSReason.init(rawValue:)) {
        case .noSender?: self = .read(lastText: nil)
        case let reason?: self = .unreadable(reason)
        case nil: self = .failed
        }
    }
}

/// Every readiness item's state, with the summary and fix the panel's readiness line shows.
struct Readiness: Equatable {
    enum Item: CaseIterable {
        case helper
        case password
        case messagesAccess
        case codeDelivery
        case notifications
        case automaticSMS

        /// The items Setup lists at its first level, in order. Each item is listed once, here or as a part.
        static let listed: [Item] = [.helper, .password, .notifications, .automaticSMS]

        /// The items this one needs, which Setup shows under it while it is on. Automatic SMS is the one setting, and
        /// Messages access and SMS code delivery are what it needs, so they are not settings of their own.
        var parts: [Item] { self == .automaticSMS ? [.messagesAccess, .codeDelivery] : [] }

        /// The item's name in Setup. A name says what is checked, in the words of the status sentences, such as
        /// "KVPN text" for the SMS that carries KAIST's sign-in code.
        var title: String {
            switch self {
            case .helper: return "System helper"
            case .password: return "KAIST password"
            case .messagesAccess: return "Messages access"
            case .codeDelivery: return "SMS code delivery"
            case .notifications: return "Notifications"
            case .automaticSMS: return "Automatic SMS"
            }
        }

        /// What the item is and why Auto KVPN needs it, in one sentence, shown while it is checked.
        var purpose: String {
            switch self {
            case .helper: return "The system helper starts the tunnel and sets its routes."
            case .password: return "Each sign-in reads your KAIST password from the Keychain."
            case .messagesAccess: return "Full Disk Access lets Auto KVPN read the KVPN text with the code in Messages."
            case .codeDelivery: return "The KVPN text with each sign-in code must reach Messages on this Mac."
            case .notifications: return "An alert tells you when Auto KVPN needs you."
            case .automaticSMS: return "Each sign-in reads its code from Messages, so nobody has to type it."
            }
        }
    }

    /// What an item lacks: a short label for the summary line, the sentence Setup shows, and its fix.
    struct Shortfall: Equatable {
        /// "Notifications off", as in "1 problem: Notifications off".
        let label: String
        let detail: String
        /// The action that leads to the fix, or nil when only waiting or Check Again helps.
        let fix: Fix?
    }

    enum State: Equatable {
        case checking
        case ready(String)
        /// Cannot be known while another item has a problem, such as SMS code delivery while Messages cannot be read.
        /// Not counted, because that other item already is.
        case unknown(String)
        case problem(Shortfall)
        /// The person turned Automatic SMS off, so this item is not needed and is not a problem.
        case offByChoice
    }

    /// What the panel offers beside the summary line (RDY-4).
    enum LineAction: Equatable {
        /// The one problem's fix.
        case fix(Item, Fix)
        /// Several problems, or one without a fix.
        case openSetup
    }

    /// Every item's state.
    let states: [Item: State]

    /// The password item's fix is Allow Keychain Access, so Account leads with it: it reads the saved password, or
    /// saves the one held in memory, and needs nothing typed.
    let savedPasswordNeedsAccess: Bool

    func state(_ item: Item) -> State { states[item] ?? .checking }

    /// The fix the item offers now.
    func fix(_ item: Item) -> Fix? {
        if case .problem(let shortfall) = state(item) { return shortfall.fix }
        return nil
    }

    /// The items with a problem, in list order.
    var problems: [(item: Item, shortfall: Shortfall)] {
        Item.allCases.compactMap { item in
            if case .problem(let shortfall) = state(item) { return (item, shortfall) }
            return nil
        }
    }

    /// "Ready", "1 problem: Notifications off", "3 problems", or "Checking" while an item has not answered.
    var summary: String {
        let found = problems
        switch found.count {
        case 0: return Item.allCases.contains { state($0) == .checking } ? "Checking" : "Ready"
        case 1: return "1 problem: \(found[0].shortfall.label)"
        default: return "\(found.count) problems"
        }
    }

    /// The fix button beside the summary when one problem has one, otherwise Open Setup. Nil without problems.
    var lineAction: LineAction? {
        let found = problems
        if found.count == 1, let fix = found[0].shortfall.fix { return .fix(found[0].item, fix) }
        return found.isEmpty ? nil : .openSetup
    }

    func isReady(_ item: Item) -> Bool {
        if case .ready = state(item) { return true }
        return false
    }

    /// Connect needs the helper and the password. The other items only decide whether the work is unattended.
    var readyToConnect: Bool { isReady(.helper) && isReady(.password) }

    /// The first problem that stops Connect, for the Setup-required shield.
    var connectBlocker: Shortfall? {
        problems.first { $0.item == .helper || $0.item == .password }?.shortfall
    }

    /// The sentence Setup shows under an item's title.
    func detail(_ item: Item) -> String {
        switch state(item) {
        case .checking: return "Checking. " + item.purpose
        case .ready(let detail), .unknown(let detail): return detail
        case .problem(let shortfall): return shortfall.detail
        case .offByChoice:
            return item == .automaticSMS ? "Off by choice. Each sign-in asks you to type the code from the KVPN text."
                : "Off by choice. Not needed while you type the codes."
        }
    }

    init(states: [Item: State], savedPasswordNeedsAccess: Bool = false) {
        self.states = states
        self.savedPasswordNeedsAccess = savedPasswordNeedsAccess
    }

    /// The one derivation of every item. `appVersion` is this app's version, which the helper must share.
    /// `unsavedPassword`: Auto KVPN holds the account's password in memory after adding it to the Keychain failed.
    init(machine: Machine, settings: AccountSettings, checks: ReadinessChecks, unsavedPassword: Bool = false,
         appVersion: String, now: Date) {
        var states: [Item: State] = [:]
        states[.helper] = Self.helper(machine.helper, appVersion: appVersion)
        let password = Self.password(machine, settings: settings, saved: checks.password, unsaved: unsavedPassword)
        states[.password] = password.state
        states[.notifications] = Self.notifications(checks.notifications)
        if settings.automaticSMS {
            states[.automaticSMS] = .ready("On. Each sign-in reads the code from Messages on this Mac.")
            states[.messagesAccess] = Self.messagesAccess(checks.messages)
            states[.codeDelivery] = Self.codeDelivery(checks.messages, requested: machine.requestedText, now: now)
        } else {
            states[.automaticSMS] = .offByChoice
            states[.messagesAccess] = .offByChoice
            states[.codeDelivery] = .offByChoice
        }
        self.states = states
        savedPasswordNeedsAccess = password.needsAccess
    }

    // MARK: The items

    private static func helper(_ link: HelperLink, appVersion: String) -> State {
        if let problem = link.problem {
            if case .helperIncompatible = problem {
                return .problem(Shortfall(label: "System helper incompatible", detail: problem.sentence, fix: .reinstall))
            }
            return .problem(Shortfall(label: "System helper not answering", detail: problem.sentence, fix: problem.fix))
        }
        guard let status = link.status else { return .checking }
        guard status.build.version == appVersion else {
            return .problem(Shortfall(label: "System helper of another version",
                detail: "The system helper is version \(status.build.version) and this app is \(appVersion). "
                    + "Run the installer to update both together.", fix: .reinstall))
        }
        return .ready("Installed and running. It starts the tunnel and sets its routes.")
    }

    /// A Keychain warning on a working tunnel is this item's problem, not a connection problem. Also says
    /// whether a saved password needs permission rather than typing. A password the connection holds in memory is
    /// ready only while the Keychain also reads it without a dialog, because the next launch reads it from there.
    private static func password(_ machine: Machine, settings: AccountSettings, saved: PasswordCheck?, unsaved: Bool)
        -> (state: State, needsAccess: Bool) {
        if let failure = settings.loadFailure {
            return (.problem(Shortfall(label: "Saved settings unreadable", detail: failure.sentence, fix: .account)), false)
        }
        guard !settings.username.isEmpty else {
            return (.problem(Shortfall(label: "KAIST account not saved", detail: "Save your KAIST ID and password.", fix: .account)), false)
        }
        let ready = State.ready("\(settings.username), \(settings.realm). Saved in your Keychain, and each sign-in reads it without asking.")
        var found = saved
        var readByConnection = false
        var held = false
        if case .requested(let request) = machine.connection {
            switch request.credential {
            case .held: held = true
            case .unavailable(let problem):
                found = problem == .missing ? .missing : .unreadable(problem)
                readByConnection = true
            case .notRead: break
            }
        }
        if unsaved, found == .missing || found == nil {
            return (.problem(Shortfall(label: "KAIST password not saved",
                detail: "Saving the KAIST password in your Keychain failed, so Auto KVPN keeps it in memory until it quits. "
                    + "Choose Allow Keychain Access… to save it again.", fix: .allowKeychainAccess)), true)
        }
        switch found {
        case .readable?: return (ready, false)
        case nil: return (held ? ready : .checking, false)
        case .missing?:
            if held {
                return (.problem(Shortfall(label: "KAIST password not saved",
                    detail: "No KAIST password is saved for \(settings.username). Auto KVPN keeps the one it read in memory "
                        + "until it quits. Enter it in Account to save it.", fix: .account)), false)
            }
            return (.problem(Shortfall(label: "KAIST password not saved",
                detail: "No KAIST password is saved for \(settings.username). Enter it in Account.", fix: .account)), false)
        case .unreadable(let problem)?:
            if held {
                return (.problem(Shortfall(label: "KAIST password kept for this run only",
                    detail: "macOS allowed one read, so Auto KVPN keeps the KAIST password in memory until it quits, and the "
                        + "next launch asks again. Choose Allow Keychain Access… to keep access.", fix: .allowKeychainAccess)), true)
            }
            // A read the connection itself tried names its cause, such as a reinstall. The check round's silent
            // read only knows that macOS would ask.
            let detail = !readByConnection && problem.fix == .allowKeychainAccess
                ? "Your KAIST password is saved, and macOS asks before Auto KVPN reads it. "
                + "Choose Allow Keychain Access…, then Allow in the macOS dialog." : Problem.keychain(problem).sentence
            // `KeychainProblem.fix` decides the one step, for the connection, this item and Account alike.
            return (.problem(Shortfall(label: "KAIST password not readable", detail: detail, fix: problem.fix)),
                    problem.fix == .allowKeychainAccess)
        }
    }

    private static func messagesAccess(_ check: MessagesCheck?) -> State {
        switch check {
        case nil: return .checking
        case .read?, .unreadable(.noMessages)?, .unreadable(.noSender)?:
            return .ready("Full Disk Access is on, so Auto KVPN can read the KVPN text with the code in Messages.")
        case .unreadable(.permission)?:
            return .problem(Shortfall(label: "Full Disk Access off",
                detail: "macOS does not let Auto KVPN read Messages. Turn on Auto KVPN in Full Disk Access.", fix: .fullDiskAccess))
        case .unreadable(.database)?:
            return .problem(Shortfall(label: "Messages unreadable",
                detail: "Messages is busy or could not be read. Choose Check Again.", fix: nil))
        case .failed?:
            return .problem(Shortfall(label: "Messages not checked",
                detail: "Messages could not be checked. Reinstall Auto KVPN if Check Again keeps failing.", fix: nil))
        }
    }

    /// RDY-2: an old last text is normal between renewals. The item fails when a requested text did not arrive
    /// while Messages was read, which forwarding or KAIST may cause, and while Messages holds no texts at all,
    /// which only Text Message Forwarding fixes.
    private static func codeDelivery(_ check: MessagesCheck?, requested: RequestedText?, now: Date) -> State {
        var lastText: Date?
        if case .read(let checked)? = check { lastText = checked }
        if case .arrived(let arrived)? = requested { lastText = max(lastText ?? arrived, arrived) }
        // A text that arrived after the missed one shows that forwarding works again.
        if case .typedInstead(let since)? = requested, lastText.map({ $0 <= since }) ?? true {
            return .problem(Shortfall(label: "Requested KVPN text not received",
                detail: "This Mac did not receive that code. Check Text Message Forwarding on your iPhone.", fix: .messages))
        }
        if case .missing(let since)? = requested, lastText.map({ $0 <= since }) ?? true {
            return .problem(Shortfall(label: "Requested KVPN text not received",
                detail: "The last requested KVPN text did not reach this Mac before the sign-in's deadline. If it is on your "
                    + "iPhone, check Settings → Apps → Messages → Text Message Forwarding for this Mac."
                    + SignInFailure.missingOnIPhoneToo, fix: .messages))
        }
        switch check {
        case nil:
            return lastText.map { .ready(delivered($0, now: now)) } ?? .checking
        case .unreadable(.noMessages)?:
            return .problem(Shortfall(label: "No texts on this Mac",
                detail: "Messages on this Mac has no texts. On your iPhone, turn on Settings → Apps → Messages → Text "
                    + "Message Forwarding for this Mac.", fix: .messages))
        case .unreadable(.permission)?, .unreadable(.database)?, .failed?:
            return .unknown("Whether KVPN texts reach this Mac is not known while Messages cannot be read.")
        case .read?, .unreadable(.noSender)?:
            guard let lastText else {
                return .ready("No KVPN text on this Mac in the last 30 days. Type the next code by hand, and later codes "
                    + "are read automatically.")
            }
            return .ready(delivered(lastText, now: now))
        }
    }

    /// RDY-2: the ready sentence, by the newest KVPN text's age.
    private static func delivered(_ lastText: Date, now: Date) -> String {
        "KVPN texts reach Messages on this Mac. Last one arrived \(ReadingFormat.age(now.timeIntervalSince(lastText))) ago."
    }

    private static func notifications(_ availability: AlertAvailability) -> State {
        switch availability {
        case .checking: return .checking
        case .enabled: return .ready("Alerts on. macOS shows an alert when Auto KVPN needs your attention.")
        case .quiet: return .ready("Allowed. macOS lists alerts quietly in Notification Center, without a banner.")
        case .notRequested:
            return .problem(Shortfall(label: "Notifications off",
                detail: "Allow notifications to get an alert when Auto KVPN needs your attention.", fix: .allowNotifications))
        case .off:
            return .problem(Shortfall(label: "Notifications off",
                detail: "Auto KVPN alerts are off in macOS, so nothing tells you when it needs your attention.",
                fix: .notificationSettings))
        }
    }
}
