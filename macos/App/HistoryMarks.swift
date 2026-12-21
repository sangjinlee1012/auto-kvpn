// Event ticks on the history bar: what the person did, when a sign-in started, how each renewal ended
// and when a problem began. Each mark is derived from one transition of the machine, and nearby marks merge
// into one tick by a pure function of the drawn width.
import Foundation

/// One event on the history bar.
struct HistoryMark: Equatable {
    enum Kind: Equatable {
        /// A control the person chose that the machine accepted.
        case action(PersonAction)
        /// The sign-in worker started. A renewal's sign-in says so.
        case signInStarted(renewal: Bool)
        /// A renewal ended: completed once its new tunnel answered KAIST, else ended without one.
        case renewal(RenewalTrigger, completedAfter: TimeInterval?, neededAction: Bool)
        /// A problem began, as Activity records it.
        case problem(Problem)
    }

    let time: Date
    let kind: Kind

    /// "Renewal at expiry · completed in 58 s", as the history's selection line shows it.
    var title: String {
        switch kind {
        case .action(let action): return action.title
        case .signInStarted(let renewal): return renewal ? "Sign-in started for the renewal" : "Sign-in started"
        case .renewal(let trigger, let seconds, let neededAction):
            let name = trigger == .scheduled ? "Renewal at expiry" : "Requested renewal"
            guard let seconds else { return name + " · ended without a new tunnel" }
            return name + " · completed in \(ReadingFormat.duration(seconds))" + (neededAction ? " after your action" : "")
        case .problem(let problem): return "Problem · " + problem.activityCause.title
        }
    }

    /// What a mark's symbol stands for: one sign for each kind, so the history's symbol key lists every kind.
    enum Sign: CaseIterable {
        case action, signIn, renewal, problem

        /// The symbol drawn above the tick. Each sign has its own, so the ticks keep their meaning without color.
        var symbol: String {
            switch self {
            case .action: return "hand.tap"
            case .signIn: return "key"
            case .renewal: return "arrow.triangle.2.circlepath"
            case .problem: return "exclamationmark.triangle"
            }
        }

        /// The symbol's meaning in the history's symbol key.
        var title: String {
            switch self {
            case .action: return "You acted"
            case .signIn: return "Sign-in"
            case .renewal: return "Renewal"
            case .problem: return "Problem"
            }
        }
    }

    var sign: Sign {
        switch kind {
        case .action: return .action
        case .signInStarted: return .signIn
        case .renewal: return .renewal
        case .problem: return .problem
        }
    }

    var symbol: String { sign.symbol }

    /// The marks of one transition from `before` to `after` by `event`.
    static func marks(for event: Event, from before: Machine, to after: Machine, at now: Date) -> [HistoryMark] {
        var marks: [HistoryMark] = []
        // A control counts only when the machine accepted it.
        if let action = PersonAction(event, shown: Display(before, at: now)), after != before {
            marks.append(HistoryMark(time: now, kind: .action(action)))
        }
        if let signIn = after.signIn, signIn.id != before.signIn?.id {
            marks.append(HistoryMark(time: now, kind: .signInStarted(renewal: after.renewal != nil)))
        }
        if let renewal = before.renewal, after.renewal?.row != renewal.row {
            let seconds = after.tunnelUp && after.isRequested ? now.timeIntervalSince(renewal.startedAt) : nil
            marks.append(HistoryMark(time: now, kind: .renewal(renewal.trigger, completedAfter: seconds,
                                                               neededAction: renewal.neededAction)))
        }
        if let problem = after.markedProblem, problem != before.markedProblem {
            marks.append(HistoryMark(time: now, kind: .problem(problem)))
        }
        return marks
    }
}

/// The person's controls that a tick records.
enum PersonAction: Equatable {
    case connect, renewSession, replaceOtherSession, codeEntered, emailCodeRequested, accountSaved, keychainAllowed
    /// Retry Now, by the name the display showed, such as Request New Code or Sign In Again.
    case retry(String)
    /// Disconnect, by the end control's name the display showed, such as Cancel Sign-in.
    case end(EndControl)

    /// The action of `event`, named as `shown`, the display before it, named the control.
    init?(_ event: Event, shown: Display) {
        switch event {
        case .connect: self = .connect
        // `auto-kvpn disconnect` and Disconnect while nothing is requested keep the command's name.
        case .disconnect: self = .end(shown.end ?? .disconnect)
        case .retryNow: self = .retry(shown.retryTitle ?? (shown.actions.contains(.signInAgain) ? Fix.restartReplacement.title : "Retry Now"))
        case .sendCodeByEmail: self = .emailCodeRequested
        case .renewSession: self = .renewSession
        case .replaceOtherSession: self = .replaceOtherSession
        case .submitCode: self = .codeEntered
        case .accountSaved: self = .accountSaved
        case .keychainAccessAllowed: self = .keychainAllowed
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .connect: return "You chose Connect"
        case .end(let control): return "You chose \(control.title)"
        case .retry(let name): return "You chose \(name)"
        case .renewSession: return "You chose Renew Session"
        case .replaceOtherSession: return "You chose Replace Other Session"
        case .codeEntered: return "You entered the verification code"
        case .emailCodeRequested: return "You chose Send Code by Email"
        case .accountSaved: return "You saved the account"
        case .keychainAllowed: return "You allowed Keychain access"
        }
    }
}

/// One drawn tick: the marks that fall within `HistoryTick.spacing` points of each other at the drawn width.
struct HistoryTick: Equatable {
    /// Ticks closer than this, in points, merge, so each stays separately clickable.
    static let spacing: Double = 8

    /// The tick's position from the bar's left edge, in points.
    let x: Double
    /// Oldest first.
    let marks: [HistoryMark]

    /// The symbol drawn: the one kind's symbol, or a count for merged marks of different kinds.
    var symbol: String {
        let symbols = Set(marks.map(\.symbol))
        return symbols.count == 1 ? marks[0].symbol : "\(min(marks.count, 50)).circle"
    }

    /// The ticks of the marks inside the period ending at `end`, drawn `width` points wide.
    static func ticks(_ marks: [HistoryMark], endingAt end: Date, period: HistoryPeriod, width: Double) -> [HistoryTick] {
        let start = end.addingTimeInterval(-period.seconds)
        let shown = marks.filter { $0.time > start && $0.time <= end }.sorted { $0.time < $1.time }
        var groups: [(first: Double, last: Double, marks: [HistoryMark])] = []
        for mark in shown {
            let x = width * mark.time.timeIntervalSince(start) / period.seconds
            if let group = groups.last, x - group.first < spacing {
                groups[groups.count - 1] = (group.first, x, group.marks + [mark])
            } else {
                groups.append((x, x, [mark]))
            }
        }
        return groups.map { HistoryTick(x: ($0.first + $0.last) / 2, marks: $0.marks) }
    }

    /// The tick within half the spacing of `x`, for a click or the pointer.
    static func tick(at x: Double, in ticks: [HistoryTick]) -> HistoryTick? {
        ticks.filter { abs($0.x - x) <= spacing / 2 }.min { abs($0.x - x) < abs($1.x - x) }
    }
}

extension Machine {
    fileprivate var isRequested: Bool {
        if case .requested = connection { return true }
        return false
    }

    fileprivate var renewal: RenewalRecord? {
        if case .requested(let request) = connection { return request.renewal }
        return nil
    }

    fileprivate var signIn: SignIn? {
        if case .signingIn(let signIn)? = requestedPhase { return signIn }
        return nil
    }

    /// The problem a tick marks: the one Activity records. A code wait and sleep are not problems on their own.
    fileprivate var markedProblem: Problem? {
        guard environment.awake, let problem = requestedPhase?.problem else { return nil }
        if case .signIn(.codeNeeded) = problem { return nil }
        if case .signIn(.textNotArrived) = problem { return nil }
        return problem == .asleep ? nil : problem
    }
}
