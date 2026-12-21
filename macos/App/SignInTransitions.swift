// The connection machine's sign-in rows: reading the password, starting the worker, the SMS code, the consent
// to replace another session, and the session KAIST returns. A renewal begins here as well.
import Foundation

extension Machine {
    // MARK: Starting a sign-in

    /// Start the worker when the password is in memory. Called right after a path check, so no SMS
    /// is requested while the KVPN server cannot be reached.
    mutating func beginSignIn(at now: Date) -> [Effect] {
        guard !account.username.isEmpty else {
            phase = .blocked(Blocked(problem: .noAccount))
            return []
        }
        switch request.credential {
        case .notRead:
            phase = .readingPassword(PasswordRead(then: .signIn, keeping: nil))
            return [.readPassword(account)]
        case .unavailable(let problem):
            phase = .needsKeychainPermission(KeychainWait(problem: problem, then: .signIn))
            return []
        case .held:
            let id: WorkID<SignInWork> = ids.next()
            let deadline = now.addingTimeInterval(SignIn.attemptLength)
            // Send Code by Email holds for the one sign-in that starts next.
            let delivery = request.emailOnce ? CodeDelivery.typedEmail : codeDelivery
            request.emailOnce = false
            phase = .signingIn(SignIn(id: id, startedAt: now, delivery: delivery, deadline: deadline, step: .started))
            request.codeRequest = nil
            return milestone(.credentialsReady, at: now) + milestone(.signInStarted, at: now)
                + [.startSignIn(id, account, delivery, deadline: deadline)]
        }
    }

    /// Continue once the password is in memory after a wait for the person. A sign-in checks the path
    /// again first, because the wait may have been long.
    mutating func afterPassword(_ then: AfterPassword, at now: Date) -> [Effect] {
        switch then {
        case .signIn:
            return checkPath(rechecking: nil)
        case .closeForRenewal:
            let effects = cancelWork() + milestone(.credentialsReady, at: now)
            let id: WorkID<HelperRequestWork> = ids.next()
            phase = .closingSession(Closing(reason: .requestedRenewal, stop: id))
            return effects + [.sendHelper(id, .stop)]
        }
    }

    mutating func readingPassword(_ read: PasswordRead, _ event: Event, at now: Date) -> [Effect] {
        guard case .passwordRead(let result) = event else { return [] }
        switch result {
        case .read:
            request.credential = .held
            return read.then == .signIn ? beginSignIn(at: now) : afterPassword(read.then, at: now)
        case .failed(let problem):
            request.credential = .unavailable(problem)
            guard let kept = read.keeping else {
                phase = .needsKeychainPermission(KeychainWait(problem: problem, then: read.then))
                return []
            }
            // A requested renewal keeps the working tunnel when its password cannot be read. The
            // renewal waits for Save or Allow Keychain Access, and it needed the person.
            var up = kept
            up.probe = KAISTProbe(nextAt: now)
            phase = .connected(up)
            guard var renewal = request.renewal else { return [] }
            var effects: [Effect] = []
            if !renewal.neededAction {
                renewal.neededAction = true
                effects.append(.record(.renewalNeedsAction(renewal.row)))
            }
            if renewal.evidence.note(Problem.keychain(problem).renewalIssue, at: now) {
                effects.append(.record(.renewalEvidence(renewal.row, renewal.evidence)))
            }
            request.renewal = renewal
            return effects
        }
    }

    // MARK: A renewal begins

    /// Start a renewal. At expiry KAIST has already ended the session, so the path is checked
    /// and a sign-in follows. A requested renewal closes the working session first, once its password is read.
    mutating func beginRenewal(_ trigger: RenewalTrigger, at now: Date) -> [Effect] {
        var effects: [Effect] = []
        // A renewal that waits for its password continues as the same Activity row when the session expires.
        if request.renewal == nil {
            let row = ids.nextRow()
            let evidence = RenewalEvidence(trigger: trigger, build: build)
            request.renewal = RenewalRecord(row: row, startedAt: now, evidence: evidence)
            effects.append(.record(.add(ActivityEntry(id: row, startedAt: now, cause: nil, outcome: .waiting,
                                                      recoverySeconds: nil, renewalEvidence: evidence))))
        }
        switch trigger {
        case .scheduled:
            return effects + checkPath(rechecking: nil)
        case .requested:
            guard request.credential == .held else {
                guard case .connected(let up) = phase else { return effects + checkPath(rechecking: nil) }
                effects += cancelWork()
                phase = .readingPassword(PasswordRead(then: .closeForRenewal, keeping: up))
                return effects + [.readPassword(account)]
            }
            return effects + afterPassword(.closeForRenewal, at: now)
        }
    }

    // MARK: The worker runs

    mutating func signingIn(_ signIn: SignIn, _ event: Event, at now: Date) -> [Effect] {
        var signIn = signIn
        switch event {
        case .worker(let id, let message) where id == signIn.id:
            return workerMessage(message, signIn, at: now)

        case .workerEnded(let id) where id == signIn.id:
            phase = .paused(Pause(problem: .signIn(.endedWithoutSession), since: now))
            return []

        case .submitCode(let prompt, let code):
            // A typed code counts during the whole wait, whether Messages or the person was to supply it. Once
            // a code was sent, from either source, another emits nothing.
            guard case .awaitingCode(let wait) = signIn.step, wait.prompt == prompt, now < wait.deadline else { return [] }
            signIn.step = .finishing(after: wait.entry == .automatic(late: true) ? .lateTextTyped : .code)
            phase = .signingIn(signIn)
            // A typed code is the person's action, also while Messages was still read.
            return [.submitCode(signIn.id, code)] + renewalNeededAction()

        case .sendCodeByEmail:
            // The text did not come, so this sign-in ends and a new one asks KAIST for an email. The path is
            // checked first, as before every sign-in.
            guard offersEmailCode(at: now) else { return [] }
            request.emailOnce = true
            let effects: [Effect] = [.cancelSignIn(signIn.id)] + renewalNeededAction()
            return effects + checkPath(rechecking: nil)

        case .replaceOtherSession(let id) where id == signIn.id:
            guard case .awaitingConsent(let consent) = signIn.step, now < consent.deadline else { return [] }
            signIn.step = .finishing(after: .consent)
            phase = .signingIn(signIn)
            return [.confirmReplacement(signIn.id)]

        case .clock:
            // One deadline for a code, whether Messages or the person supplies it.
            let failure: SignInFailure
            switch signIn.step {
            case .awaitingConsent(let consent):
                guard now >= consent.deadline else { return [] }
                failure = .consentExpired
            case .awaitingCode(var wait):
                guard now >= wait.deadline else {
                    // No text yet: ask for a typed code, and keep reading Messages.
                    guard wait.entry == .automatic(late: false), now >= wait.textDueAt else { return [] }
                    wait.entry = .automatic(late: true)
                    signIn.step = .awaitingCode(wait)
                    phase = .signingIn(signIn)
                    return []
                }
                failure = codeTimeout(wait.entry, at: now)
            case .finishing(after: .consent):
                guard now >= signIn.deadline else { return [] }
                failure = .consentExpired
            case .started, .requestingSMS, .finishing(after: .code), .finishing(after: .lateTextTyped):
                guard now >= signIn.deadline else { return [] }
                failure = .timedOut
            }
            phase = .paused(Pause(problem: .signIn(failure), since: now))
            return [.cancelSignIn(signIn.id)]

        default:
            return []
        }
    }

    private mutating func workerMessage(_ message: WorkerMessage, _ signIn: SignIn, at now: Date) -> [Effect] {
        var signIn = signIn
        switch message {
        case .requestingCode:
            if case .started = signIn.step { signIn.step = .requestingSMS(at: now) }
            phase = .signingIn(signIn)
            return milestone(.smsRequested, at: now)

        case .codeRequested(let reply):
            // Saved with the renewal's row here, and with a problem's row by the runner.
            request.codeRequest = reply
            guard let renewal = request.renewal else { return [] }
            return [.record(.codeRequest(renewal.row, reply))]

        case .waitingForCode(let automatic, let unreadable, let reported):
            let deadline = min(reported ?? signIn.deadline, signIn.deadline)
            let prompt: WorkID<PromptWork>
            let textDueAt: Date
            switch signIn.step {
            case .awaitingCode(let wait):
                // The same prompt stays open when only the reason changes, so a typed code still counts.
                prompt = wait.prompt
                textDueAt = wait.textDueAt
            case .requestingSMS(let requestedAt):
                prompt = ids.next()
                textDueAt = requestedAt.addingTimeInterval(SignIn.textExpected)
            case .started, .awaitingConsent, .finishing:
                prompt = ids.next()
                textDueAt = now.addingTimeInterval(SignIn.textExpected)
            }
            let entry: CodeEntry = automatic ? .automatic(late: now >= textDueAt) : .manual(unreadable: unreadable)
            signIn.step = .awaitingCode(CodeWait(deadline: deadline, prompt: prompt, textDueAt: textDueAt, entry: entry))
            phase = .signingIn(signIn)
            return milestone(.smsRequested, at: now)

        case .codeRead:
            // The worker sends the code it read from Messages. A code typed afterwards emits nothing.
            guard case .awaitingCode = signIn.step else { return [] }
            requestedText = .arrived(now)
            signIn.step = .finishing(after: .code)
            phase = .signingIn(signIn)
            return []

        case .consentNeeded(let reported):
            noteTypedInstead(signIn, at: now)
            signIn.step = .awaitingConsent(Consent(deadline: min(reported, signIn.deadline)))
            phase = .signingIn(signIn)
            return []

        case .session(let session):
            noteTypedInstead(signIn, at: now)
            // The session started at KAIST's authentication, so the time the worker took is already spent.
            let remaining = session.lifetime - max(0, now.timeIntervalSince(session.authenticatedAt))
            guard remaining >= 1 else {
                phase = .paused(Pause(problem: .sessionExpiredBeforeStart, since: now))
                return []
            }
            guard let grant = SessionGrant(cookie: session.cookie, lifetime: remaining) else {
                phase = .paused(Pause(problem: .signIn(.invalidSession), since: now))
                return []
            }
            request.codeRequest = nil
            let effects = milestone(.sessionAccepted, at: now)
            let id: WorkID<HelperRequestWork> = ids.next()
            phase = .startingTunnel(TunnelStart(request: id))
            return effects + [.sendHelper(id, .start(grant))]

        case .invalidSession:
            phase = .paused(Pause(problem: .signIn(.invalidSession), since: now))
            return [.cancelSignIn(signIn.id)]

        case .failed(let reported):
            var failure = reported.afterSMS(signIn.smsRequested)
            // The worker's own end of the code wait means what the machine's deadline means.
            if failure == .codeTimedOut(unreadable: nil), case .awaitingCode(let wait) = signIn.step {
                failure = codeTimeout(wait.entry, at: now)
            }
            var effects: [Effect] = [.cancelSignIn(signIn.id)]
            if failure == .accountRejected {
                request.credential = .notRead
                effects.append(.forgetPassword)
            }
            let problem = Problem.signIn(failure)
            // Before the SMS request a failure that no person must fix is retried after a path check. After
            // it every failure pauses, so no automatic attempt sends another text.
            if !signIn.smsRequested, problem.mover == .app {
                phase = .waiting(Waiting(problem: problem, retryAt: now.addingTimeInterval(request.backoff.delayAfterFailure())))
            } else {
                phase = .paused(Pause(problem: problem, since: now))
            }
            return effects
        }
    }

    /// KAIST accepted a code typed after the KVPN text was due, so the text reached the iPhone and not this Mac
    ///.
    private mutating func noteTypedInstead(_ signIn: SignIn, at now: Date) {
        if signIn.step == .finishing(after: .lateTextTyped) { requestedText = .typedInstead(since: now) }
    }

    /// Mark the renewal in progress as needing the person, the first time.
    private mutating func renewalNeededAction() -> [Effect] {
        guard var renewal = request.renewal, !renewal.neededAction else { return [] }
        renewal.neededAction = true
        request.renewal = renewal
        return [.record(.renewalNeedsAction(renewal.row))]
    }

    /// The failure when a code wait reaches the attempt's end, which the person sees and which the SMS code delivery
    /// readiness item reads. Only a wait while Messages was read shows that the text did not come.
    private mutating func codeTimeout(_ entry: CodeEntry, at now: Date) -> SignInFailure {
        switch entry {
        case .automatic:
            requestedText = .missing(since: now)
            return .codeTimedOut(unreadable: nil)
        case .manual(nil):
            // The delivery is a typed one by choice, so no code was expected to reach this Mac by itself.
            return .codeNotEntered
        case .manual(let reason?):
            return .codeTimedOut(unreadable: reason)
        }
    }
}
