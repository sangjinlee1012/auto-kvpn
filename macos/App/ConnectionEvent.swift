// Everything that can change the connection machine (events) and everything it asks the outside world to do
// (effects). The runner turns each macOS callback and each effect's result into one event.
import Foundation

/// Everything that can change the machine. Each result of an effect carries the id of that effect.
enum Event: Equatable {
    // The person, the menu and the `auto-kvpn` command.

    /// The runner writes the saved choice first. The transition must know whether it was saved.
    case connect(ChoiceSave)
    case disconnect(ChoiceSave)

    /// Retry Now, and Sign In Again after an expired confirmation.
    case retryNow

    /// Send Code by Email: a new sign-in whose code KAIST sends by email, this once, in place of the sign-in whose
    /// text did not come.
    case sendCodeByEmail

    /// The code delivery chosen in Setup was saved. It applies from the next sign-in.
    case codeDeliverySaved(CodeDelivery)

    /// Renew Session, for the session the person saw.
    case renewSession(SessionTimes)

    /// Replace Other Session, for the sign-in the person saw.
    case replaceOtherSession(WorkID<SignInWork>)

    /// A typed code for the prompt the person saw. The code's description is redacted.
    case submitCode(WorkID<PromptWork>, SMSCode)

    /// Save in Account settings. A given password is already in the runner's memory, never in the event.
    case accountSaved(Account, passwordGiven: Bool)

    /// Allow Keychain Access succeeded with a macOS dialog. The password is in the runner's memory.
    case keychainAccessAllowed

    case compareRoutes

    /// Ask the helper for its status now, as when the panel opens.
    case refresh

    // Results of effects.

    case helperReplied(WorkID<HelperRequestWork>, HelperReply)
    case worker(WorkID<SignInWork>, WorkerMessage)
    case workerEnded(WorkID<SignInWork>)
    case pathReported(WorkID<PathCheckWork>, PathReport)
    case kaistProbed(WorkID<ProbeWork>, DNSCheck)
    case routesCompared(WorkID<ComparisonWork>, viaVPN: ProbeOutcome, direct: ProbeOutcome)
    case passwordRead(PasswordReadResult)

    // macOS.

    case networkChanged(NetworkPresence)
    case willSleep
    case didWake

    /// The runner's one timer fired. The current time comes with every event.
    case clock
}

/// Whether the runner could write the saved Connect or Disconnect choice, and the problem when it could not.
enum ChoiceSave: Equatable {
    case saved
    case failed(Problem)

    var problem: Problem? {
        if case .failed(let problem) = self { return problem }
        return nil
    }
}

/// The result of a silent Keychain read. The password stays in the runner's memory.
enum PasswordReadResult: Equatable {
    case read
    case failed(KeychainProblem)
}

/// One message of the sign-in worker, decoded from its JSON line (`WorkerMessage(worker:)`).
enum WorkerMessage: Equatable {
    /// The worker is about to request the code, by text or email. Delivery can succeed even when its reply is lost.
    case requestingCode

    /// KAIST answered the code request with this reply. A refusal follows as a failure.
    case codeRequested(CodeRequestReply)

    /// The code was requested. `automatic` says whether Messages supplies the code. `deadline` is when the
    /// worker stops accepting a code.
    case waitingForCode(automatic: Bool, unreadable: SMSReason?, deadline: Date?)

    /// The worker read the code from Messages and sends it. It never carries the code.
    case codeRead

    /// KAIST verified the code and asks whether to replace another session, until `deadline`.
    case consentNeeded(deadline: Date)

    case session(SignInSession)

    /// A session message with missing or malformed fields.
    case invalidSession

    case failed(SignInFailure)
}

/// The session a sign-in returned. Its cookie is a secret, so its description is redacted.
struct SignInSession: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let cookie: String

    /// Seconds of session KAIST reported at `authenticatedAt`.
    let lifetime: TimeInterval
    let authenticatedAt: Date

    var description: String { "SignInSession(cookie: <redacted>, lifetime: \(lifetime))" }
    var debugDescription: String { description }
}

/// Six digits from a KVPN text or email. A secret, so its description is redacted.
struct SMSCode: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let digits: String

    /// Nil unless the text is exactly six ASCII digits.
    init?(_ text: String) {
        guard text.utf8.count == 6, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        digits = text
    }

    var description: String { "SMSCode(<redacted>)" }
    var debugDescription: String { description }
}

/// Everything the machine asks the outside world to do. The runner executes effects in order and decides nothing.
enum Effect: Equatable {
    case sendHelper(WorkID<HelperRequestWork>, HelperRequest)

    /// The runner adds the password from its memory. The delivery is this sign-in's, which differs from the saved
    /// one after Send Code by Email.
    case startSignIn(WorkID<SignInWork>, Account, CodeDelivery, deadline: Date)
    case submitCode(WorkID<SignInWork>, SMSCode)
    case confirmReplacement(WorkID<SignInWork>)
    case cancelSignIn(WorkID<SignInWork>)

    /// A silent Keychain read into the runner's memory. The result returns as `passwordRead`.
    case readPassword(Account)
    case forgetPassword

    case checkPath(WorkID<PathCheckWork>)

    /// Drops queued path checks of earlier work (`PathChecker.invalidate`).
    case cancelPathChecks

    case probeKAIST(WorkID<ProbeWork>, KAISTQuestion)

    /// The same DNS request to `destination` through the tunnel and directly over `physicalInterface`, each
    /// within `seconds`.
    case compareRoutes(WorkID<ComparisonWork>, destination: String, tunnel: String, physicalInterface: String,
                       seconds: TimeInterval)

    /// A sample or outcome that the transition accepted, for live statistics.
    case measure(Measurement)

    /// A saved Activity change: a renewal row, its evidence or its outcome.
    case record(ActivityChange)
}

/// A reading for live statistics, from a transition the machine accepted.
enum Measurement: Equatable {
    case kaist(milliseconds: Double?)
    case internet(milliseconds: Double?)
    case comparison(RouteComparison)

    /// A renewal whose new tunnel answered KAIST.
    case renewal(RenewalTrigger)
}
