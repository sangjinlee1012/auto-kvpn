// What the person sees of the connection machine: the icon state, the sentence and the problem with its fix.
// Derived from the machine, never stored, so the display cannot disagree with the state.
import Foundation

/// The connection as the menu bar icon shows it. A person needs nothing finer at a glance.
enum Connection: String {
    /// No connection requested.
    case off
    /// Requested and on the way: checking the network, signing in, starting or rebuilding the tunnel.
    case connecting
    /// Recovery is pending. Auto KVPN keeps trying without requiring a user action.
    case waiting
    /// Requested, and only the person can fix what stops it. The menu offers the fix.
    case actionRequired = "needs-you"
    case connected

    var title: String {
        switch self {
        case .off: return "Off"
        case .connecting: return "Connecting"
        case .waiting: return "Waiting"
        case .actionRequired: return "Action required"
        case .connected: return "Connected"
        }
    }
}

/// Everything the panel, the menu, notifications and the command show for one machine.
struct Display: Equatable {
    let connection: Connection
    let sentence: String
    let problem: Problem?

    /// A problem with its own sentence: Action required when only the person can continue, else Waiting.
    init(_ problem: Problem) {
        self.init(problem.needsPerson ? .actionRequired : .waiting, problem.sentence, problem)
    }

    init(_ connection: Connection, _ sentence: String, _ problem: Problem? = nil) {
        self.connection = connection
        self.sentence = sentence
        self.problem = problem
    }
}

extension Machine {
    func display(at now: Date) -> Display {
        switch connection {
        case .off(let off):
            guard let problem = off.problem else { return Display(.off, "Disconnected.") }
            return Display(.actionRequired, problem.sentence, problem)
        case .disconnecting(let stopping):
            return disconnecting(stopping)
        case .requested(let request):
            return requested(request, at: now)
        }
    }

    private func disconnecting(_ stopping: Disconnecting) -> Display {
        if let problem = stopping.choiceProblem { return Display(.actionRequired, problem.sentence, problem) }
        if let condition = helper.status?.network, let failure = condition.failure {
            // The helper retries cleanup by itself, also after Disconnect.
            var automatic = false
            if case .cleanupPending = condition { automatic = failure.retryable }
            return Display(automatic ? .waiting : .actionRequired, failure.sentence, .network(failure))
        }
        if let problem = helper.problem {
            if case .helperIncompatible = problem {
                return Display(.actionRequired, "The app and system helper are incompatible, so shutdown cannot be confirmed. "
                               + "Run the installer to update both together.", problem)
            }
            return Display(.actionRequired, "The system helper does not answer, so it is not known whether the tunnel stopped.", problem)
        }
        if let refusal = stopping.refused { return Display(.actionRequired, Problem.helperRefused(refusal).sentence, .helperRefused(refusal)) }
        return Display(.off, "Disconnecting.")
    }

    private func requested(_ request: Requested, at now: Date) -> Display {
        switch request.phase {
        case .observing:
            return Display(.connecting, "Checking the network.")
        case .checkingPath(let check):
            return check.rechecking.map(Display.init) ?? Display(.connecting, "Checking the network.")
        case .readingPassword(let read):
            if let kept = read.keeping { return connected(kept, request, at: now) }
            return Display(.connecting, "Signing in to KAIST.")
        case .recovering(let recovery):
            switch recovery.cause {
            case .networkChanged: return Display(.connecting, "Rebuilding the tunnel over the current network.")
            case .kaistSilent:
                return Display(.connecting, "KAIST did not answer through the tunnel twice in a row. Rebuilding it.", .kaistSilent)
            case .transportInterrupted: return Display(.connecting, "VPN transport interrupted.")
            case .transportStarting: return Display(.connecting, "Starting VPN transport.")
            case .heldSession: return Display(.connecting, "Restoring the existing VPN session.")
            }
        case .closingSession:
            return Display(.connecting, "Closing the previous session before signing in.")
        case .signingIn(let signIn):
            switch signIn.step {
            case .started, .requestingSMS: return Display(.connecting, "Signing in to KAIST.")
            case .awaitingCode(let wait):
                guard case .manual(_, let reason) = wait.entry else {
                    return Display(.connecting, "Waiting for the KAIST text. You may need to confirm an existing session next.")
                }
                return Display(.signIn(.codeNeeded(unreadable: reason)))
            case .awaitingConsent: return Display(.signIn(.consentNeeded))
            case .finishing(after: .code): return Display(.connecting, "Verifying the SMS code.")
            case .finishing(after: .consent):
                return Display(.connecting, "Finishing the verified sign-in and replacing the other session. No new SMS is needed.")
            }
        case .startingTunnel:
            return Display(.connecting, "Starting the tunnel.")
        case .verifying:
            return Display(.connecting, "Tunnel configured. Checking KAIST through it.")
        case .connected(let up):
            return connected(up, request, at: now)
        case .waiting(let wait):
            return Display(wait.problem)
        case .paused(let pause):
            return Display(.actionRequired, pause.problem.sentence, pause.problem)
        case .needsKeychainPermission(let wait):
            let problem = Problem.keychain(wait.problem)
            return Display(.actionRequired, problem.sentence, problem)
        case .blocked(let blocked):
            return Display(blocked.problem)
        case .asleep:
            return Display(.asleep)
        }
    }

    /// A Keychain warning on a working tunnel stays Connected, with the warning and its fix (D2).
    private func connected(_ up: Connected, _ request: Requested, at now: Date) -> Display {
        var sentence = "Connected."
        if let expiry = helper.status?.session.times?.expiresAt {
            sentence += expiry > now ? " Renews at \(Self.clock.string(from: expiry))."
                : " Session expiry reached. Auto KVPN signs in again when KAIST closes it."
        }
        guard case .unavailable(let keychain) = request.credential else { return Display(.connected, sentence) }
        let problem = Problem.keychain(keychain)
        return Display(.connected, sentence + " " + problem.sentence, problem)
    }

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    // MARK: Controls and facts the panel reads

    /// The phase while a connection is requested.
    var requestedPhase: Phase? {
        guard case .requested(let request) = connection else { return nil }
        return request.phase
    }

    /// The manual code prompt the person may answer, until the code deadline.
    func codePrompt(at now: Date) -> WorkID<PromptWork>? {
        guard case .signingIn(let signIn)? = requestedPhase, case .awaitingCode(let wait) = signIn.step,
              case .manual(let prompt, _) = wait.entry, now < wait.deadline else { return nil }
        return prompt
    }

    /// The sign-in that waits for consent to replace another session, and until when (SGN-7).
    var consent: (signIn: WorkID<SignInWork>, deadline: Date)? {
        guard case .signingIn(let signIn)? = requestedPhase, case .awaitingConsent(let consent) = signIn.step else { return nil }
        return (signIn.id, consent.deadline)
    }

    /// The session Renew Session… replaces: connected, no renewal, and a password that can be read (RNW-3).
    var renewableSession: SessionTimes? {
        guard environment.awake, case .requested(let request) = connection, case .connected = request.phase,
              request.renewal == nil, case .held(let times)? = helper.status?.session else { return nil }
        if case .unavailable = request.credential { return nil }
        return times
    }

    /// Retry Now is offered while an automatic retry waits, a pause holds, or a block stops the connection.
    func retryAvailable(at now: Date) -> Bool {
        guard let phase = requestedPhase else { return false }
        switch phase {
        case .waiting, .paused, .blocked, .needsKeychainPermission:
            // An expired consent is retried by its own Sign In Again button.
            return display(at: now).problem?.fix != .restartReplacement
        case .checkingPath(let check):
            return check.rechecking != nil
        default:
            return false
        }
    }

    /// The time of the next automatic attempt while one is pending.
    var nextAttempt: Date? {
        switch requestedPhase {
        case .waiting(let wait)?: return wait.retryAt
        case .recovering(let recovery)?: return recovery.retryAt
        default: return nil
        }
    }

    /// The configured tunnel while KAIST is being checked through it, or answers.
    var tunnel: (network: TunnelNetwork, kaistAnswered: Bool)? {
        switch requestedPhase {
        case .verifying(let verifying)?: return (verifying.network, false)
        case .connected(let up)?: return (up.network, true)
        case .readingPassword(let read)?: return read.keeping.map { ($0.network, true) }
        default: return nil
        }
    }

    /// Whether the tunnel counts as up for history: connected, or kept while a renewal reads its password.
    var tunnelUp: Bool { tunnel?.kaistAnswered == true }
}
