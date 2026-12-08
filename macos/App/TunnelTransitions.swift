// The connection machine's tunnel rows: closing a session before a new sign-in, recovering a transport,
// starting the tunnel with a new session, and checking KAIST through it (REC-4).
import Foundation

extension Machine {
    // MARK: Closing the previous session

    mutating func closingSession(_ closing: Closing, _ event: Event, at now: Date) -> [Effect] {
        guard case .helperReplied(let id, let reply) = event else { return [] }
        var closing = closing
        if id == closing.stop {
            closing.stop = nil
            phase = .closingSession(closing)
            if case .refused(let refusal) = reply {
                phase = .blocked(Blocked(problem: .helperRefused(refusal)))
                return []
            }
        }
        // Replies arrive in request order, so only a status after the stop's own reply shows its result.
        guard closing.stop == nil, case .status(let status) = reply else { return [] }
        var effects: [Effect] = []
        if let stop = status.lastStop?.transport, var renewal = request.renewal, renewal.evidence.transportStop == nil {
            renewal.evidence.transportStop = stop
            request.renewal = renewal
            effects.append(.record(.renewalEvidence(renewal.row, renewal.evidence)))
        }
        switch status.transport {
        case .stopping, .loggingOut:
            helper.checkSoon(at: now)
            return effects
        case .starting, .connected, .reconnecting:
            return effects + stopAgain()
        case .stopped:
            guard status.session.heldTimes == nil else { return effects + stopAgain() }
        }
        if let renewal = request.renewal {
            effects += milestone(.previousSessionStopped, at: now)
            effects.append(.record(.logout(renewal.row, status.lastStop?.logout ?? LogoutResult(.unconfirmed))))
        }
        if status.network.failure != nil { return effects + failNetwork(status.network, at: now) }
        return effects + checkPath(rechecking: nil)
    }

    private mutating func stopAgain() -> [Effect] {
        guard case .closingSession(var closing) = phase else { return [] }
        let id: WorkID<HelperRequestWork> = ids.next()
        closing.stop = id
        phase = .closingSession(closing)
        return [.sendHelper(id, .stop)]
    }

    // MARK: Recovering the transport

    mutating func recovering(_ recovery: Recovery, _ event: Event, at now: Date) -> [Effect] {
        var recovery = recovery
        switch event {
        case .clock:
            guard let retryAt = recovery.retryAt, now >= retryAt else { return [] }
            return checkPath(rechecking: nil)
        case .helperReplied(let id, let reply):
            if id == recovery.request {
                recovery.request = nil
                phase = .recovering(recovery)
                switch reply {
                // The session is gone, so a sign-in replaces it. At expiry that sign-in is the renewal.
                case .refused(.sessionRequired):
                    return helper.status.map { afterTransportEnded($0, at: now) } ?? checkPath(rechecking: nil)
                case .refused(let refusal):
                    phase = .blocked(Blocked(problem: .helperRefused(refusal)))
                    return []
                default:
                    break
                }
            }
            guard recovery.request == nil, case .status(let status) = reply else { return [] }
            switch status.transport {
            case .connected(let transport):
                guard let network = status.tunnel else { return [] }
                return verify(transport, network, at: now)
            case .starting, .reconnecting:
                return []
            case .stopping, .loggingOut:
                helper.checkSoon(at: now)
                return []
            case .stopped:
                // The transport ended without a tunnel. A held session is resumed again after the backoff.
                if status.session.heldTimes != nil {
                    if recovery.retryAt == nil {
                        recovery.retryAt = now.addingTimeInterval(request.backoff.delayAfterFailure())
                        phase = .recovering(recovery)
                    }
                    return []
                }
                return afterTransportEnded(status, at: now)
            }
        default:
            return []
        }
    }

    // MARK: Starting the tunnel

    mutating func startingTunnel(_ start: TunnelStart, _ event: Event, at now: Date) -> [Effect] {
        guard case .helperReplied(let id, let reply) = event else { return [] }
        var start = start
        if id == start.request {
            start.request = nil
            phase = .startingTunnel(start)
            switch reply {
            case .refused(let refusal):
                phase = .blocked(Blocked(problem: .helperRefused(refusal)))
                return []
            case .unanswered:
                phase = .blocked(Blocked(problem: .helperUnanswered))
                return []
            case .status, .incompatible:
                break
            }
        }
        guard start.request == nil, case .status(let status) = reply else { return [] }
        switch status.transport {
        case .connected(let transport):
            guard let network = status.tunnel else { return [] }
            return verify(transport, network, at: now)
        case .starting, .reconnecting:
            return []
        case .stopping, .loggingOut:
            helper.checkSoon(at: now)
            return []
        case .stopped:
            // OpenConnect exited before configuring the tunnel. A held session is resumed after a path check.
            return afterTransportEnded(status, at: now)
        }
    }

    // MARK: Checking KAIST through the tunnel

    /// The tunnel is configured. KAIST must answer through it before the connection counts (REC-4).
    mutating func verify(_ transport: TransportID, _ network: TunnelNetwork, at now: Date) -> [Effect] {
        let effects = cancelWork() + milestone(.tunnelConfigured, at: now)
        phase = .verifying(Verifying(tunnel: transport, network: network, probe: KAISTProbe()))
        return effects + probeRound()
    }

    /// One bounded check of KAIST through the tunnel, and one sample of the internet path beside it.
    private mutating func probeRound() -> [Effect] {
        let probeID: WorkID<ProbeWork> = ids.next()
        let sampleID: WorkID<PathCheckWork> = ids.next()
        let question: KAISTQuestion
        switch phase {
        case .verifying(var verifying):
            verifying.probe.start(probeID, sample: sampleID)
            question = KAISTQuestion(network: verifying.network, answeredBy: verifying.probe.answeredBy)
            phase = .verifying(verifying)
        case .connected(var up):
            up.probe.start(probeID, sample: sampleID)
            question = KAISTQuestion(network: up.network, answeredBy: up.probe.answeredBy)
            phase = .connected(up)
        default:
            return []
        }
        return [.probeKAIST(probeID, question), .checkPath(sampleID)]
    }

    mutating func verifying(_ verifying: Verifying, _ event: Event, at now: Date) -> [Effect] {
        switch event {
        case .kaistProbed(let id, let check) where id == verifying.probe.inFlight:
            var probe = verifying.probe
            let effects: [Effect] = [.measure(.kaist(milliseconds: check.milliseconds))]
            guard let server = check.answeredBy else { return effects + missed(&probe, at: now) }
            probe.answered(by: server, at: now)
            phase = .connected(Connected(tunnel: verifying.tunnel, network: verifying.network, since: now, probe: probe))
            request.backoff.networkChanged()
            return effects + completeRenewal(at: now)
        default:
            return tunnelEvent(event, tunnel: verifying.tunnel, probe: verifying.probe, at: now)
        }
    }

    mutating func connected(_ up: Connected, _ event: Event, at now: Date) -> [Effect] {
        switch event {
        case .kaistProbed(let id, let check) where id == up.probe.inFlight:
            var probe = up.probe
            let effects: [Effect] = [.measure(.kaist(milliseconds: check.milliseconds))]
            guard let server = check.answeredBy else { return effects + missed(&probe, at: now) }
            probe.answered(by: server, at: now)
            var up = up
            up.probe = probe
            phase = .connected(up)
            return effects
        case .renewSession(let times):
            // Only for the session the person saw, once, and with a password that can be read (RNW-3).
            guard helper.status?.session.times == times, request.renewal == nil else { return [] }
            if case .unavailable = request.credential { return [] }
            return beginRenewal(.requested, at: now)
        default:
            return tunnelEvent(event, tunnel: up.tunnel, probe: up.probe, at: now)
        }
    }

    /// One unanswered check may be one lost reply, so it is repeated after ten seconds. The second in a row
    /// rebuilds the transport, including a tunnel that never answered.
    private mutating func missed(_ probe: inout KAISTProbe, at now: Date) -> [Effect] {
        guard probe.missedOnce else {
            probe.missedOnce = true
            probe.inFlight = nil
            probe.nextAt = now.addingTimeInterval(KAISTProbe.recheck)
            setProbe(probe)
            return []
        }
        return cancelWork() + resume(.kaistSilent, at: now)
    }

    private mutating func setProbe(_ probe: KAISTProbe) {
        switch phase {
        case .verifying(var verifying):
            verifying.probe = probe
            phase = .verifying(verifying)
        case .connected(var up):
            up.probe = probe
            phase = .connected(up)
        default:
            break
        }
    }

    /// The rows verifying and connected share: the probe's clock and internet sample, and the transport.
    private mutating func tunnelEvent(_ event: Event, tunnel: TransportID, probe: KAISTProbe, at now: Date) -> [Effect] {
        switch event {
        case .clock:
            guard probe.inFlight == nil, let next = probe.nextAt, now >= next else { return [] }
            return probeRound()
        case .pathReported(let id, let report) where id == probe.sample:
            var probe = probe
            probe.sample = nil
            setProbe(probe)
            environment.lastPath = report
            if case .reachable(let milliseconds)? = report.internet { return [.measure(.internet(milliseconds: milliseconds))] }
            return [.measure(.internet(milliseconds: nil))]
        case .helperReplied(_, .status(let status)):
            switch status.transport {
            case .connected(let current) where current == tunnel:
                return []
            case .connected(let current):
                guard let network = status.tunnel else { return [] }
                return verify(current, network, at: now)
            case .reconnecting:
                let effects = cancelWork()
                phase = .recovering(Recovery(cause: .transportInterrupted, request: nil, since: now))
                return effects
            case .starting, .stopping, .loggingOut:
                let effects = cancelWork()
                phase = .recovering(Recovery(cause: .transportStarting, request: nil, since: now))
                return effects
            case .stopped:
                return cancelWork() + afterTransportEnded(status, at: now)
            }
        default:
            return []
        }
    }

    /// The new tunnel answered KAIST, so the renewal is complete (RNW-4).
    private mutating func completeRenewal(at now: Date) -> [Effect] {
        guard let renewal = request.renewal else { return [] }
        request.renewal = nil
        let outcome: ActivityOutcome = renewal.neededAction ? .renewedAfterAction : .renewed
        return [.record(.finish(renewal.row, outcome, max(0, now.timeIntervalSince(renewal.startedAt)), completedAt: now)),
                .measure(.renewal(renewal.trigger))]
    }
}

extension KAISTProbe {
    mutating func start(_ id: WorkID<ProbeWork>, sample: WorkID<PathCheckWork>) {
        inFlight = id
        self.sample = sample
        nextAt = nil
    }

    mutating func answered(by server: String, at now: Date) {
        answeredBy = server
        inFlight = nil
        missedOnce = false
        nextAt = now.addingTimeInterval(Self.interval)
    }
}
