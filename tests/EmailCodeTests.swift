// Send Code by Email: where a text did not come, one new sign-in asks KAIST for an email code, and the saved
// delivery stays as it is. Each test drives the machine without a runner, as `ConnectionMachineTests` does.
import Foundation
import Testing
@testable import KVPNCore

struct EmailCodeTests {
    /// The delivery of the sign-in that `effects` start, or nil when they start none.
    private static func started(_ effects: [Effect]) -> CodeDelivery? {
        for case .startSignIn(_, _, let delivery, _) in effects { return delivery }
        return nil
    }

    /// Answer the path check among `effects` with a working path, and return what follows.
    private static func checkPath(_ effects: [Effect], _ bench: inout MachineBench) -> [Effect] {
        var following: [Effect] = []
        for case .checkPath(let id) in effects { following += bench.send(.pathReported(id, MachineBench.goodPath)) }
        return following
    }

    /// Send Code by Email as the person chooses it, and the sign-in that follows the path check.
    private static func chooseEmail(_ bench: inout MachineBench) -> [Effect] {
        let effects = bench.send(.sendCodeByEmail)
        return effects + checkPath(effects, &bench)
    }

    /// While Messages is expected to supply the code, nothing is offered. Once the text is late, the email code
    /// is: choosing it ends the sign-in that waits for the text and starts one that asks for an email.
    @Test func aLateTextCanBeAnsweredByEmailOnce() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let waiting = try #require(bench.signIn)
        #expect(waiting.delivery == .automaticSMS)
        #expect(!bench.display.actions.contains(.sendCodeByEmail))
        // A click that the display did not offer changes nothing.
        let before = bench.machine
        #expect(bench.send(.sendCodeByEmail).isEmpty && bench.machine == before)

        _ = bench.advance(to: MachineBench.start.addingTimeInterval(SignIn.textExpected))
        #expect(bench.display.emailCodeTitle == "Send Code by Email")
        let effects = Self.chooseEmail(&bench)
        #expect(effects.contains(.cancelSignIn(waiting.id)))
        #expect(Self.started(effects) == .typedEmail)
        let email = try #require(bench.signIn)
        #expect(email.id != waiting.id && email.delivery == .typedEmail)
        // The saved delivery is not changed, and the request is used up.
        #expect(bench.machine.codeDelivery == .automaticSMS)
        guard case .requested(let request) = bench.machine.connection else { Issue.record("not requested"); return }
        #expect(!request.emailOnce)
    }

    /// The email sign-in asks for a typed code in the email's words, offers no second email, and the sign-in after
    /// it uses the saved delivery again.
    @Test func theEmailSignInIsTypedAndTheNextSignInUsesTheSavedDelivery() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        _ = bench.advance(to: MachineBench.start.addingTimeInterval(SignIn.textExpected))
        _ = Self.chooseEmail(&bench)
        let email = try #require(bench.signIn)
        bench.send(.worker(email.id, .requestingCode))
        bench.send(.worker(email.id, .waitingForCode(automatic: false, unreadable: nil, deadline: email.deadline)))
        let display = bench.display
        #expect(display.problem == .signIn(.emailCodeNeeded) && display.fix == .enterCode && display.codeByEmail)
        #expect(display.sentence.contains("email") && !display.sentence.contains("SMS") && !display.sentence.contains("text"))
        #expect(display.codePrompt != nil && !display.actions.contains(.sendCodeByEmail))

        // No code is typed: the attempt ends, and says nothing about a text or Messages.
        _ = bench.advance(to: email.deadline)
        #expect(bench.phase == .paused(Pause(problem: .signIn(.codeNotEntered), since: bench.now)))
        #expect(bench.machine.requestedText == nil)
        // Both ways on are offered: the saved delivery, and the email again.
        #expect(bench.display.retryTitle == "Request New Code" && bench.display.actions.contains(.sendCodeByEmail))
        let retried = bench.send(.retryNow)
        #expect(Self.started(retried + Self.checkPath(retried, &bench)) == .automaticSMS)
    }

    /// A typed SMS code offers the email code from the start of its wait, because the person is already asked to
    /// act and sees on the phone whether the text came.
    @Test func aTypedSMSCodeOffersEmailAtOnce() throws {
        var bench = MachineBench()
        bench.machine.codeDelivery = .typedSMS
        bench.awaitCode(automatic: false)
        #expect(bench.signIn?.delivery == .typedSMS)
        #expect(bench.display.actions.contains(.sendCodeByEmail))
        #expect(Self.started(Self.chooseEmail(&bench)) == .typedEmail)
    }

    /// After the sign-in ended, the email code is offered for a failure that followed the code request, and for no
    /// other, and never while the saved delivery already is the email code.
    @Test func aPauseOffersEmailOnlyAfterACodeRequest() throws {
        let offered: [SignInFailure] = [.codeTimedOut(unreadable: nil), .codeTimedOut(unreadable: .permission), .codeNotEntered,
                                        .codeRequestRefused, .interruptedAfterSMS, .serviceUnreachable(httpStatus: 503, afterSMS: true)]
        let withheld: [SignInFailure] = [.accountRejected, .consentExpired, .otherSessionNotReplaced, .certificateRejected,
                                         .pageChanged(.loginForm), .timedOut, .endedWithoutSession]
        for (failures, expected) in [(offered, true), (withheld, false)] {
            for failure in failures {
                var bench = MachineBench()
                bench.startSignIn()
                if case .requested(var request) = bench.machine.connection {
                    request.phase = .paused(Pause(problem: .signIn(failure), since: bench.now))
                    bench.machine.connection = .requested(request)
                }
                #expect(bench.display.actions.contains(.sendCodeByEmail) == expected, "\(failure)")
                let effects = Self.chooseEmail(&bench)
                #expect(Self.started(effects) == (expected ? .typedEmail : nil), "\(failure)")
                bench.machine.codeDelivery = .typedEmail
                #expect(!bench.machine.offersEmailCode(at: bench.now), "\(failure)")
            }
        }
    }

    /// The request for an email holds through a path that is down, and reaches the sign-in that starts when the
    /// network returns.
    @Test func theRequestHoldsUntilASignInStarts() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        _ = bench.advance(to: MachineBench.start.addingTimeInterval(SignIn.textExpected))
        let effects = bench.send(.sendCodeByEmail)
        for case .checkPath(let id) in effects {
            #expect(!bench.send(.pathReported(id, PathReport(network: nil, internet: nil, server: nil))).startsSignIn)
        }
        #expect(bench.signIn == nil)
        bench.send(.networkChanged(.offline))
        let back = bench.send(.networkChanged(.online))
        #expect(Self.started(back + Self.checkPath(back, &bench)) == .typedEmail)
    }

    /// Another account, and a tunnel that works without a new sign-in, end a request for an email, so that it never
    /// reaches a later renewal.
    @Test func anotherAccountAndAWorkingTunnelEndTheRequest() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        _ = bench.advance(to: MachineBench.start.addingTimeInterval(SignIn.textExpected))
        bench.send(.sendCodeByEmail)
        func emailOnce(_ machine: Machine) -> Bool {
            if case .requested(let request) = machine.connection { return request.emailOnce }
            return false
        }
        #expect(emailOnce(bench.machine))
        var other = bench
        other.send(.accountSaved(Account(username: "another", realm: "KAIST Members"), passwordGiven: true))
        #expect(!emailOnce(other.machine))

        // A tunnel that works, as when the helper's session is resumed instead: the next event finds the request
        // still set and ends it.
        var up = MachineBench()
        up.connect()
        #expect(up.display.connection == .connected)
        if case .requested(var request) = up.machine.connection {
            request.emailOnce = true
            up.machine.connection = .requested(request)
        }
        up.send(.refresh)
        #expect(!emailOnce(up.machine))
    }

    /// The saved delivery reaches the machine when it is saved, leaves a running sign-in alone, and is the next
    /// sign-in's.
    @Test func aSavedDeliveryAppliesFromTheNextSignIn() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        #expect(bench.send(.codeDeliverySaved(.typedEmail)).isEmpty)
        #expect(bench.signIn?.delivery == .automaticSMS && bench.machine.codeDelivery == .typedEmail)
        let signIn = try #require(bench.signIn)
        bench.send(.worker(signIn.id, .failed(.codeTimedOut(unreadable: nil))))
        // Request New Code already asks for an email, so no second control does.
        #expect(!bench.display.actions.contains(.sendCodeByEmail))
        let retried = bench.send(.retryNow)
        #expect(Self.started(retried + Self.checkPath(retried, &bench)) == .typedEmail)
        // The setting holds while nothing is requested too.
        var off = MachineBench(requested: false)
        off.send(.codeDeliverySaved(.typedSMS))
        #expect(off.machine.codeDelivery == .typedSMS)
    }

    /// The history marks the choice by the control's name.
    @Test func theChoiceIsMarkedInTheHistory() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        _ = bench.advance(to: MachineBench.start.addingTimeInterval(SignIn.textExpected))
        let before = bench.machine
        bench.send(.sendCodeByEmail)
        let marks = HistoryMark.marks(for: .sendCodeByEmail, from: before, to: bench.machine, at: bench.now)
        #expect(marks.contains(HistoryMark(time: bench.now, kind: .action(.emailCodeRequested))))
        #expect(PersonAction.emailCodeRequested.title == "You chose Send Code by Email")
    }
}
