// The connection machine's transition function: the rules for every requested phase, Off, Disconnecting,
// observing, path checks, waiting, paused, blocked and asleep. Sign-in phases are in SignInTransitions.swift,
// tunnel phases in TunnelTransitions.swift. Nothing here performs work: every action is a returned effect.
import Foundation

extension Machine {
    /// Decide what one event changes. The only writer of the machine. The result depends only on the machine,
    /// the event and `now`, so a test checks a decision without running anything.
    mutating func handle(_ event: Event, at now: Date) -> [Effect] {
        // Facts first. A helper reply updates what is known about the helper in every state.
        let failureBefore = helper.status?.network.failure
        var effects = observeFacts(event, at: now)
        if case .codeDeliverySaved(let delivery) = event { codeDelivery = delivery }
        switch connection {
        case .off(let off):
            effects += handleOff(off, event, at: now)
        case .disconnecting(let stopping):
            effects += handleDisconnecting(stopping, event, at: now)
        case .requested:
            effects += handleCommon(event, failureBefore: failureBefore, at: now) ?? handlePhase(event, at: now)
            if case .requested = connection {
                effects += followRenewal(at: now)
                // A working tunnel needs no sign-in, so an email code asked for before it does not wait for the
                // next renewal.
                if tunnel != nil { request.emailOnce = false }
            }
        }
        return effects
    }

    /// The earliest time the machine needs a clock event. The runner keeps one timer at this time.
    var nextDeadline: Date? {
        let poll = environment.awake && helper.poll == nil ? helper.nextPollAt : nil
        guard case .requested(let request) = connection else { return poll }
        return [poll, request.phase.deadline].compactMap { $0 }.min()
    }

    // MARK: Facts

    private mutating func observeFacts(_ event: Event, at now: Date) -> [Effect] {
        switch event {
        case .helperReplied(let id, let reply):
            helper.observe(id, reply, at: now, awake: environment.awake)
        case .networkChanged(let presence):
            environment.network = presence
        case .willSleep:
            environment.awake = false
            helper.nextPollAt = nil
        case .didWake:
            environment.awake = true
            helper.nextPollAt = now
        case .compareRoutes:
            return startComparison(at: now)
        case .refresh:
            // The panel opens, so the feedback of a comparison asked for in an earlier look ends (`Feedback`).
            comparisonNotice = nil
        case .routesCompared(let id, let viaVPN, let direct):
            return finishComparison(id, viaVPN: viaVPN, direct: direct, at: now)
        default:
            break
        }
        // The status poll runs in every awake state, so every phase that waits on the helper has an exit.
        guard event == .clock || event == .refresh, environment.awake, helper.poll == nil,
              event == .refresh || helper.nextPollAt.map({ now >= $0 }) == true else { return [] }
        let id: WorkID<HelperRequestWork> = ids.next()
        helper.poll = id
        helper.nextPollAt = nil
        return [.sendHelper(id, .status)]
    }

    private mutating func startComparison(at now: Date) -> [Effect] {
        guard comparison == nil else { return [] }
        // The tunnel side asks what the routine check asks first: the server that last answered, for the same time.
        guard case .requested(let request) = connection, case .connected(let up) = request.phase,
              let first = KAISTQuestion(network: up.network, answeredBy: up.probe.answeredBy).first,
              let physical = environment.lastPath?.network?.interface else {
            comparisonNotice = ComparisonNotice(kind: .notConnected, since: now)
            return []
        }
        let id: WorkID<ComparisonWork> = ids.next()
        comparison = Comparison(id: id, tunnel: up.tunnel, connectedSince: up.since, destination: first.server)
        comparisonNotice = nil
        return [.compareRoutes(id, destination: first.server, tunnel: up.network.interface, physicalInterface: physical,
                               seconds: first.seconds)]
    }

    /// A comparison counts only for the tunnel it measured.
    private mutating func finishComparison(_ id: WorkID<ComparisonWork>, viaVPN: ProbeOutcome, direct: ProbeOutcome,
                                           at now: Date) -> [Effect] {
        guard let current = comparison, current.id == id else { return [] }
        comparison = nil
        guard case .requested(let request) = connection, case .connected(let up) = request.phase,
              up.tunnel == current.tunnel, up.since == current.connectedSince else {
            comparisonNotice = ComparisonNotice(kind: .connectionChanged, since: now)
            return []
        }
        let result = RouteComparison(time: now, destination: current.destination, viaVPN: viaVPN, direct: direct)
        return [.measure(.comparison(result))]
    }

    // MARK: Off and Disconnecting

    private mutating func handleOff(_ off: Off, _ event: Event, at now: Date) -> [Effect] {
        switch event {
        case .connect(.saved):
            return beginRequest()
        case .connect(.failed(let problem)):
            connection = .off(Off(problem: problem))
        case .disconnect(let save):
            return beginStop(choiceProblem: save.problem)
        case .accountSaved(let saved, _):
            account = saved
        case .helperReplied(_, .status(let status)):
            // Something runs again although no connection is requested, such as a transport another app started.
            guard status.transport.id != nil || status.session.heldTimes != nil || status.network.failure != nil else {
                return []
            }
            connection = .disconnecting(Disconnecting(stop: nil, choiceProblem: off.problem))
            return stopIfRunning(status)
        default:
            break
        }
        return []
    }

    private mutating func handleDisconnecting(_ stopping: Disconnecting, _ event: Event, at now: Date) -> [Effect] {
        var stopping = stopping
        switch event {
        case .connect(.saved):
            return beginRequest()
        case .connect(.failed(let problem)):
            stopping.choiceProblem = problem
        case .disconnect(let save):
            return beginStop(choiceProblem: save.problem)
        case .retryNow:
            // The helper did not finish the stop: send it again, which also clears a network failure it reports.
            guard stopping.stop == nil else { return [] }
            return beginStop(choiceProblem: stopping.choiceProblem)
        case .accountSaved(let saved, _):
            account = saved
        case .helperReplied(let id, let reply):
            if id == stopping.stop {
                stopping.stop = nil
                if case .refused(let refusal) = reply { stopping.refused = refusal } else { stopping.refused = nil }
            }
            connection = .disconnecting(stopping)
            // Only a status after the stop's own reply can confirm it, because replies arrive in request order.
            guard stopping.stop == nil, case .status(let status) = reply else { return [] }
            if status.transport == .stopped, status.session.heldTimes == nil, status.network == .clean {
                connection = .off(Off(problem: stopping.choiceProblem))
                return []
            }
            return stopIfRunning(status)
        default:
            break
        }
        connection = .disconnecting(stopping)
        return []
    }

    /// Send another stop when a transport still runs or a session is still held, and none is in flight.
    private mutating func stopIfRunning(_ status: HelperStatus) -> [Effect] {
        guard case .disconnecting(var stopping) = connection, stopping.stop == nil else { return [] }
        let running: Bool
        switch status.transport {
        case .starting, .connected, .reconnecting: running = true
        case .stopped, .stopping, .loggingOut: running = false
        }
        guard running || status.session.heldTimes != nil else { return [] }
        let id: WorkID<HelperRequestWork> = ids.next()
        stopping.stop = id
        connection = .disconnecting(stopping)
        return [.sendHelper(id, .stop)]
    }

    private mutating func beginRequest() -> [Effect] {
        let id: WorkID<HelperRequestWork> = ids.next()
        connection = .requested(Requested(phase: .observing))
        return [.sendHelper(id, .status)]
    }

    private mutating func beginStop(choiceProblem: Problem?) -> [Effect] {
        let id: WorkID<HelperRequestWork> = ids.next()
        connection = .disconnecting(Disconnecting(stop: id, choiceProblem: choiceProblem))
        return [.sendHelper(id, .stop)]
    }

    // MARK: Requested: access

    /// The requested connection. Only read and written while the connection is requested.
    var request: Requested {
        get {
            guard case .requested(let request) = connection else {
                preconditionFailure("A requested transition ran while no connection was requested.")
            }
            return request
        }
        set { connection = .requested(newValue) }
    }

    var phase: Phase {
        get { request.phase }
        set { request.phase = newValue }
    }

    // MARK: Requested: rules for every phase

    /// Disconnect, sleep, network changes, helper problems, account and Keychain events apply in every phase.
    /// Nil when the event is left to the phase's own rows.
    private mutating func handleCommon(_ event: Event, failureBefore: NetworkFailure?, at now: Date) -> [Effect]? {
        switch event {
        case .disconnect(let save):
            let effects = cancelWork() + [.forgetPassword] + endRenewal()
            return effects + beginStop(choiceProblem: save.problem)

        case .connect:
            // A repeated Connect never starts a sign-in. It retries only what waits for the person.
            switch phase {
            case .paused, .blocked, .needsKeychainPermission: return retry(at: now)
            default: return []
            }

        case .willSleep:
            let holding: Hold?
            switch phase {
            case .signingIn(let signIn) where signIn.smsRequested:
                holding = .paused(Pause(problem: .signIn(signIn.interruption), since: now))
            case .paused(let pause): holding = .paused(pause)
            case .needsKeychainPermission(let wait): holding = .keychain(wait)
            default: holding = nil
            }
            let effects = cancelWork()
            phase = .asleep(Asleep(since: now, holding: holding))
            return effects

        case .networkChanged(let presence):
            return networkChanged(presence, at: now)

        case .helperReplied(_, let reply):
            return helperProblem(at: now) ?? networkFailure(reply, failureBefore: failureBefore, at: now)

        case .accountSaved(let saved, let passwordGiven):
            return accountSaved(saved, passwordGiven: passwordGiven, at: now)

        case .keychainAccessAllowed:
            request.credential = .held
            return continueWithPassword(afterSave: false, at: now) ?? []

        case .passwordRead(let result):
            // A read outside `readingPassword` is the check of an adopted session. It fills only the
            // credential region, so a working tunnel stays Connected.
            if case .readingPassword = phase { return nil }
            switch result {
            case .read: request.credential = .held
            case .failed(let problem): request.credential = .unavailable(problem)
            }
            return []

        default:
            return nil
        }
    }

    private mutating func networkChanged(_ presence: NetworkPresence, at now: Date) -> [Effect] {
        switch phase {
        // A pause after an SMS request stays visible while offline and after the network returns.
        // A closing session finishes in the helper whatever the network does. An observation waits for the
        // helper's status, which decides with the network as it then is.
        case .asleep, .paused, .needsKeychainPermission, .blocked, .closingSession, .observing:
            return []
        case .signingIn(let signIn) where signIn.smsRequested:
            phase = .paused(Pause(problem: .signIn(signIn.interruption), since: now))
            return [.cancelSignIn(signIn.id)]
        default:
            break
        }
        let effects = cancelWork()
        guard presence == .online else {
            phase = .waiting(Waiting(problem: .noNetwork, retryAt: nil))
            return effects
        }
        request.backoff.networkChanged()
        // Without any status yet, nothing is known about a transport or a session to keep.
        guard helper.status != nil else { return effects + observe() }
        // A running transport is rebuilt over the new network with the session it holds. An expired
        // session is not resumed: the helper would refuse it, and its renewal follows when KAIST closes it.
        if let status = helper.status, status.transport.id != nil || status.session.heldTimes != nil,
           (status.session.times?.expiresAt).map({ $0 > now }) ?? true {
            return effects + resume(.networkChanged, at: now)
        }
        return effects + checkPath(rechecking: nil)
    }

    /// A helper that does not answer or speaks another major version stops everything but a pause.
    private mutating func helperProblem(at now: Date) -> [Effect]? {
        guard let problem = helper.problem else { return nil }
        switch phase {
        case .asleep, .paused, .needsKeychainPermission:
            return []
        case .blocked(let blocked) where blocked.problem == problem:
            return []
        case .signingIn(let signIn) where signIn.smsRequested:
            // After an SMS request every failure pauses.
            phase = .paused(Pause(problem: problem, since: now))
            return [.cancelSignIn(signIn.id)]
        default:
            let effects = cancelWork()
            phase = .blocked(Blocked(problem: problem))
            return effects
        }
    }

    /// A network failure the helper reports for the first time, or any failure while deciding from scratch.
    private mutating func networkFailure(_ reply: HelperReply, failureBefore: NetworkFailure?, at now: Date) -> [Effect]? {
        guard case .status(let status) = reply, let failure = status.network.failure else { return nil }
        let fresh = failure != failureBefore
        switch phase {
        case .observing:
            break
        case .checkingPath, .readingPassword, .recovering, .startingTunnel, .verifying, .connected, .waiting:
            guard fresh else { return nil }
        // A sign-in does not use the helper's network yet, a closing session records its logout first, and
        // the other phases already wait for the person or for wake.
        case .signingIn, .closingSession, .paused, .needsKeychainPermission, .blocked, .asleep:
            return nil
        }
        return cancelWork() + failNetwork(status.network, at: now)
    }

    /// Wait for a failure that Auto KVPN or the helper retries, or block on one only the person can fix.
    mutating func failNetwork(_ condition: NetworkCondition, at now: Date) -> [Effect] {
        switch condition {
        case .clean:
            return []
        // The helper retries cleanup by itself, so the wait ends when its status is clean again.
        case .cleanupPending(let failure) where failure.retryable:
            phase = .waiting(Waiting(problem: .network(failure), retryAt: nil))
        case .failed(let failure) where failure.retryable:
            phase = .waiting(Waiting(problem: .network(failure), retryAt: now.addingTimeInterval(request.backoff.delayAfterFailure())))
        case .failed(let failure), .cleanupPending(let failure):
            phase = .blocked(Blocked(problem: .network(failure)))
        }
        return []
    }

    /// Save never starts a sign-in while an SMS request is outstanding. Another account during one is
    /// refused before it reaches the machine, so this path only sees it when none is outstanding.
    private mutating func accountSaved(_ saved: Account, passwordGiven: Bool, at now: Date) -> [Effect] {
        if saved == account {
            if passwordGiven { request.credential = .held }
            return continueWithPassword(afterSave: passwordGiven, at: now) ?? []
        }
        if case .signingIn(let signIn) = phase, signIn.smsRequested { return [] }
        account = saved
        request.emailOnce = false
        var effects = cancelWork() + endRenewal()
        if passwordGiven {
            request.credential = .held
        } else {
            request.credential = .notRead
            effects.append(.forgetPassword)
        }
        // Even a stopped transport can retain the previous account's session in the helper.
        let id: WorkID<HelperRequestWork> = ids.next()
        phase = .closingSession(Closing(reason: .accountChanged, stop: id))
        return effects + [.sendHelper(id, .stop)]
    }

    /// Continue the step that waited for the password, once it is in memory. Nil when nothing waited.
    private mutating func continueWithPassword(afterSave: Bool, at now: Date) -> [Effect]? {
        guard request.credential == .held else { return nil }
        switch phase {
        case .needsKeychainPermission(let wait):
            return afterPassword(wait.then, at: now)
        // A requested renewal waited on a working tunnel for its password.
        case .connected where request.renewal != nil:
            return afterPassword(.closeForRenewal, at: now)
        // The saved password is the fix for a rejected one. No SMS was requested before the rejection.
        case .paused(let pause) where afterSave && pause.problem == .signIn(.accountRejected):
            return retry(at: now)
        default:
            return nil
        }
    }

    // MARK: Requested: phase rows

    private mutating func handlePhase(_ event: Event, at now: Date) -> [Effect] {
        switch phase {
        case .observing:
            guard case .helperReplied(_, .status(let status)) = event else { return [] }
            return decide(status, at: now)
        case .checkingPath(let check):
            return checkingPath(check, event, at: now)
        case .readingPassword(let read):
            return readingPassword(read, event, at: now)
        case .recovering(let recovery):
            return recovering(recovery, event, at: now)
        case .closingSession(let closing):
            return closingSession(closing, event, at: now)
        case .signingIn(let signIn):
            return signingIn(signIn, event, at: now)
        case .startingTunnel(let start):
            return startingTunnel(start, event, at: now)
        case .verifying(let verifying):
            return self.verifying(verifying, event, at: now)
        case .connected(let up):
            return connected(up, event, at: now)
        case .waiting(let wait):
            return waiting(wait, event, at: now)
        case .paused:
            if event == .sendCodeByEmail, offersEmailCode(at: now) {
                request.emailOnce = true
                return retry(at: now)
            }
            return event == .retryNow ? retry(at: now) : []
        case .needsKeychainPermission:
            return event == .retryNow ? retry(at: now) : []
        case .blocked(let blocked):
            return self.blocked(blocked, event, at: now)
        case .asleep(let asleep):
            guard event == .didWake else { return [] }
            switch asleep.holding {
            case .paused(let pause)?: phase = .paused(pause)
            case .keychain(let wait)?: phase = .needsKeychainPermission(wait)
            case nil: return observe()
            }
            return []
        }
    }

    /// Decide from one helper status what to do: after launch, Connect, wake, or a helper that answers again.
    mutating func decide(_ status: HelperStatus, at now: Date) -> [Effect] {
        switch status.transport {
        case .connected(let id):
            guard let network = status.tunnel else {
                phase = .recovering(Recovery(cause: .transportStarting, request: nil, since: now))
                return []
            }
            var effects = verify(id, network, at: now)
            // A session adopted from an earlier run of the app is renewed with a password this run has not read.
            // Reading it now, without a dialog, finds a Keychain grant lost with a reinstall while the person is
            // likely present, not at expiry.
            if request.credential == .notRead, !account.username.isEmpty { effects.append(.readPassword(account)) }
            return effects
        case .starting:
            phase = .recovering(Recovery(cause: .transportStarting, request: nil, since: now))
        case .reconnecting:
            phase = .recovering(Recovery(cause: .transportInterrupted, request: nil, since: now))
        case .stopping, .loggingOut:
            // The old transport closes within seconds. Look again soon instead of at the next poll.
            helper.checkSoon(at: now)
        case .stopped:
            return afterTransportEnded(status, at: now)
        }
        return []
    }

    /// The transport has stopped. KAIST ended the session at its expiry, so the sign-in is its renewal
    ///. A held session is resumed after a path check. Without one, the path check leads to a sign-in,
    /// which also replaces a session KAIST ended early.
    mutating func afterTransportEnded(_ status: HelperStatus, at now: Date) -> [Effect] {
        if case .ended(let times) = status.session, now >= times.expiresAt {
            return beginRenewal(.scheduled, at: now)
        }
        return checkPath(rechecking: nil)
    }

    private mutating func checkingPath(_ check: PathCheck, _ event: Event, at now: Date) -> [Effect] {
        // Retry Now while a problem is rechecked starts the check again at once, with delays from two seconds.
        if event == .retryNow, check.rechecking != nil {
            request.backoff.networkChanged()
            return cancelWork() + checkPath(rechecking: check.rechecking)
        }
        guard case .pathReported(let id, let report) = event, id == check.id else { return [] }
        environment.lastPath = report
        if let problem = report.problem {
            // Without a network the network event ends the wait. The check repeats each minute in case none comes.
            let delay = problem == .noNetwork ? 60 : request.backoff.delayAfterFailure()
            phase = .waiting(Waiting(problem: problem, retryAt: now.addingTimeInterval(delay)))
            return []
        }
        if helper.status?.session.heldTimes != nil { return resume(.heldSession, at: now) }
        return beginSignIn(at: now)
    }

    private mutating func waiting(_ wait: Waiting, _ event: Event, at now: Date) -> [Effect] {
        switch event {
        case .clock:
            guard let retryAt = wait.retryAt, now >= retryAt else { return [] }
            return checkPath(rechecking: wait.problem)
        case .retryNow:
            return retry(at: now)
        case .helperReplied(_, .status(let status)):
            guard case .network = wait.problem, status.network == .clean else { return [] }
            return checkPath(rechecking: nil)
        default:
            return []
        }
    }

    private mutating func blocked(_ blocked: Blocked, _ event: Event, at now: Date) -> [Effect] {
        switch event {
        case .retryNow:
            return retry(at: now)
        case .helperReplied(_, .status(let status)):
            switch blocked.problem {
            // The helper answers again with this app's version, for example after a reinstall.
            case .helperUnanswered, .helperIncompatible:
                phase = .observing
                return decide(status, at: now)
            case .network where status.network == .clean:
                return checkPath(rechecking: nil)
            default:
                return []
            }
        default:
            return []
        }
    }

    /// Retry Now: the person asks for the next attempt at once. Delays start again from two seconds.
    mutating func retry(at now: Date) -> [Effect] {
        request.backoff.networkChanged()
        let problem: Problem?
        switch phase {
        case .waiting(let wait): problem = wait.problem
        case .blocked(let blocked): problem = blocked.problem
        case .needsKeychainPermission(let wait):
            // Read the password again without a dialog. A sign-in checks the path first, which then reads it.
            request.credential = .notRead
            guard wait.then == .signIn else {
                phase = .readingPassword(PasswordRead(then: wait.then, keeping: nil))
                return [.readPassword(account)]
            }
            return checkPath(rechecking: nil)
        default: problem = nil
        }
        switch problem {
        case .network(let failure)?:
            // Resume a held session. Without one, clean up first, never resuming a session that is gone.
            if helper.status?.session.heldTimes != nil { return resume(.heldSession, at: now) }
            let id: WorkID<HelperRequestWork> = ids.next()
            phase = .waiting(Waiting(problem: .network(failure), retryAt: nil))
            return [.sendHelper(id, .stop)]
        case .helperUnanswered?, .helperIncompatible?, .helperRefused?, .noAccount?:
            return observe()
        default:
            return checkPath(rechecking: nil)
        }
    }

    mutating func observe() -> [Effect] {
        let id: WorkID<HelperRequestWork> = ids.next()
        phase = .observing
        return [.sendHelper(id, .status)]
    }

    mutating func checkPath(rechecking: Problem?) -> [Effect] {
        let id: WorkID<PathCheckWork> = ids.next()
        phase = .checkingPath(PathCheck(id: id, rechecking: rechecking))
        return [.checkPath(id)]
    }

    mutating func resume(_ cause: RecoveryCause, at now: Date) -> [Effect] {
        let id: WorkID<HelperRequestWork> = ids.next()
        phase = .recovering(Recovery(cause: cause, request: id, since: now))
        return [.sendHelper(id, .resume)]
    }

    /// Cancel the work the current phase holds, before leaving it.
    mutating func cancelWork() -> [Effect] {
        switch phase {
        case .signingIn(let signIn): return [.cancelSignIn(signIn.id)]
        case .checkingPath: return [.cancelPathChecks]
        case .verifying(let verifying) where verifying.probe.sample != nil: return [.cancelPathChecks]
        case .connected(let up) where up.probe.sample != nil: return [.cancelPathChecks]
        default: return []
        }
    }

    // MARK: Renewal record

    /// Record what the renewal met: the first time it needs the person, each new problem and each helper
    /// network failure. Runs after every requested transition, so no transition has to remember it.
    private mutating func followRenewal(at now: Date) -> [Effect] {
        guard var renewal = request.renewal else { return [] }
        var effects: [Effect] = []
        var changed = false
        if let problem = phase.problem, problem != .asleep, renewal.evidence.note(problem.renewalIssue, at: now) {
            changed = true
        }
        if let failure = helper.status?.network.failure, !(renewal.evidence.networkFailures ?? []).contains(failure) {
            renewal.evidence.networkFailures = (renewal.evidence.networkFailures ?? []) + [failure]
            changed = true
        }
        if case .person = mover, !renewal.neededAction {
            renewal.neededAction = true
            effects.append(.record(.renewalNeedsAction(renewal.row)))
        }
        if changed { effects.append(.record(.renewalEvidence(renewal.row, renewal.evidence))) }
        request.renewal = renewal
        return effects
    }

    /// Note a stage of the renewal in progress, the first time only.
    mutating func milestone(_ milestone: RenewalMilestone, at now: Date) -> [Effect] {
        guard var renewal = request.renewal, renewal.evidence.note(milestone, at: now) else { return [] }
        request.renewal = renewal
        return [.record(.renewalEvidence(renewal.row, renewal.evidence))]
    }

    /// Disconnect and an account change end the renewal without an outcome.
    mutating func endRenewal() -> [Effect] {
        guard let renewal = request.renewal else { return [] }
        request.renewal = nil
        return [.record(.finish(renewal.row, .ended, nil))]
    }
}

extension HelperLink {
    /// Update the facts from one reply. Every reply counts, because each is a fact about the helper at that moment.
    mutating func observe(_ id: WorkID<HelperRequestWork>, _ reply: HelperReply, at now: Date, awake: Bool) {
        if poll == id { poll = nil }
        if poll == nil { nextPollAt = awake ? now.addingTimeInterval(Self.pollInterval) : nil }
        switch reply {
        case .status(let value):
            status = value
            compatibility = .compatible
            unanswered = 0
        case .refused:
            compatibility = .compatible
            unanswered = 0
        case .unanswered:
            unanswered += 1
        case .incompatible(let found):
            compatibility = .incompatible(found: found)
            unanswered = 0
        }
    }

    /// A closing transport is looked at every two seconds, so the next step follows soon after it closes.
    mutating func checkSoon(at now: Date) {
        let soon = now.addingTimeInterval(2)
        if let next = nextPollAt, next <= soon { return }
        if poll == nil { nextPollAt = soon }
    }
}

extension SessionStatus {
    /// The session's times while the helper holds a cookie that has not expired.
    var heldTimes: SessionTimes? {
        if case .held(let times) = self { return times }
        return nil
    }
}

extension Machine {
    /// Whether Send Code by Email is offered: where a code that KAIST was asked to text did not come, or may not
    /// have. During a code wait that is once the person is asked to type, at once for a typed code and when the
    /// text is late for an automatic one. After the sign-in ended it is a pause whose failure followed a code
    /// request, while the saved delivery is a text, because Request New Code already asks for an email otherwise.
    func offersEmailCode(at now: Date) -> Bool {
        switch requestedPhase {
        case .signingIn(let signIn)?:
            guard case .awaitingCode(let wait) = signIn.step, !signIn.delivery.byEmail, now < wait.deadline else { return false }
            return wait.entry != .automatic(late: false)
        case .paused(let pause)?:
            guard case .signIn(let failure) = pause.problem else { return false }
            return failure.followsCodeRequest && !codeDelivery.byEmail
        default:
            return false
        }
    }
}

extension SignIn {
    /// The sign-in failure when sleep or a network change interrupts it after its code request.
    var interruption: SignInFailure {
        if case .awaitingConsent = step { return .consentInterrupted }
        return .interruptedAfterSMS
    }

    /// The problem the current step shows, or nil when it shows progress. The one owner of this choice: the
    /// phase's problem, which Activity and renewal evidence record, and `Display` both read it.
    var problem: Problem? {
        switch step {
        case .awaitingCode(let wait):
            switch wait.entry {
            case .manual(let reason):
                return delivery.byEmail ? .signIn(.emailCodeNeeded) : .signIn(.codeNeeded(unreadable: reason))
            case .automatic(late: true): return .signIn(.textNotArrived(deadline: wait.deadline))
            case .automatic(late: false): return nil
            }
        case .awaitingConsent: return .signIn(.consentNeeded)
        case .started, .requestingSMS, .finishing: return nil
        }
    }
}

extension Phase {
    /// The problem this phase shows, or nil when it shows progress.
    var problem: Problem? {
        switch self {
        case .checkingPath(let check): return check.rechecking
        case .recovering(let recovery): return recovery.cause == .kaistSilent ? .kaistSilent : nil
        case .signingIn(let signIn): return signIn.problem
        case .waiting(let wait): return wait.problem
        case .paused(let pause): return pause.problem
        case .needsKeychainPermission(let wait): return .keychain(wait.problem)
        case .blocked(let blocked): return blocked.problem
        case .asleep: return .asleep
        case .observing, .readingPassword, .closingSession, .startingTunnel, .verifying, .connected: return nil
        }
    }

    /// The earliest date this phase acts on by itself.
    var deadline: Date? {
        switch self {
        case .waiting(let wait): return wait.retryAt
        case .recovering(let recovery): return recovery.retryAt
        case .signingIn(let signIn):
            switch signIn.step {
            case .awaitingConsent(let consent): return min(consent.deadline, signIn.deadline)
            case .awaitingCode(let wait):
                // The time the text is expected wakes the timer once, to ask for a typed code.
                let textDue = wait.entry == .automatic(late: false) ? wait.textDueAt : .distantFuture
                return min(wait.deadline, signIn.deadline, textDue)
            default: return signIn.deadline
            }
        case .verifying(let verifying): return verifying.probe.inFlight == nil ? verifying.probe.nextAt : nil
        case .connected(let up): return up.probe.inFlight == nil ? up.probe.nextAt : nil
        default: return nil
        }
    }
}
