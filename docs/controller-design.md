# Connection controller design for 0.4.0

Status: draft for discussion. Nothing here is built. After agreement, the parts that describe supported
behavior move into [architecture.md](architecture.md) and [recovery.md](recovery.md), and this page is
deleted.

Code on this page is of two kinds. **Current** excerpts are quoted verbatim from the named file at commit
9635a7a. **Proposed** code is the exact shape intended for the named new or edited file. Proposed code
omits bodies where the text says so.

## 1. Summary

Today the connection controller (`macos/Controller.swift`, 1,223 lines) keeps its state in about thirty
mutable variables, five timers and two generation counters. One method, `reconcile()`, reads them all in a
fixed order and decides what to do. The helper's status reaches it as an untyped dictionary. Each failure is
classified four times, in Python and in three Swift types, and user sentences are written in both languages.
The live faults of 0.3.x came from combinations of these variables that no one designed. One example:
**Save** in Settings called `invalidateWork()` and `refresh()` while a sign-in waited for its SMS code, so a
second sign-in sent a second text (SGN-4).

The proposal replaces the variables with one value, `Machine`, and one function that changes it:

```text
Machine.handle(event, at: now) -> [Effect]
```

- **State** is an enum with associated values. A sign-in, a code prompt or a retry time exists only inside
  the state that uses it, so it disappears when that state is left.
- **Events** are one enum: person actions, helper replies, worker messages, path and probe results,
  macOS power and network changes, Keychain results and one clock tick.
- **Effects** are one enum. A thin runner executes them and turns each result back into an event.
- **Stale replies** are rejected by identity. Each piece of asynchronous work gets a `WorkID` when it
  starts. The state holds the ids it waits for. A reply whose id is not in the state changes nothing.
- **Time** is data. A state holds the dates it cares about. The runner keeps one timer at the earliest
  of them. The five timer objects and their invalidation calls disappear.
- **What the person sees** is derived: the icon state, the sentence, the fix, the enabled controls,
  notifications and the `status --json` report are functions of the machine.
- **One classification.** `Problem` is a closed Swift enum. Python sends only kind and reason codes.
  Every sentence, fix, notification, Activity cause and count is derived from `Problem`.
- **One typed protocol** between app and helper, `HelperRequest` and `HelperStatus`, shared by the app,
  the helper and the test fakes, with a `major.minor` version that refuses another major version by name.

## 2. Requirements and what this design replaces

This design is built for the whole active set in [requirements/index.md](requirements/index.md). The
requirements that shape the controller most are PRG-1 to PRG-3, SGN-1 to SGN-8, RNW-1 to RNW-4, REC-1 to
REC-6, STA-1, STA-3, STA-4, STA-6, STA-7, RDY-1 to RDY-4, CLI-1, CLI-2, INS-2 and INS-4. The ones marked
"Not yet" are SGN-3, SGN-4, SGN-6, RNW-2, RDY-1 (in part), RDY-2, RDY-4, STA-1 (Renewing), STA-6 and INS-4
(the plain notice). Section 12 shows how each one follows from the design.

The eight open questions of the index are not settled. Section 12.1 shows where each answer would land, so
that no answer needs a new structure.

It replaces:

| Today | Replaced by |
| --- | --- |
| ~30 variables in `Controller` (lines 44-135), `reconcile()` (538-671), `observeState()` (1124-1155) | `Machine`, `Machine.handle`, `Observation` |
| Timers `heartbeat`, `probeTimer`, `kaistRecheck`, `retry`, `deadline` | Dates inside states, one runner timer |
| Counters `generation`, `probeGeneration`, `helperRequests` | `WorkID` values held by states |
| Helper status `[String: Any]` read through 18 keys, `isHelperStatus` | `HelperStatus` (Codable), `ProtocolVersion` |
| Helper phase string (`Helper.swift:33`) and its flags | `TransportPhase` enum built from one `TransportState` enum |
| Python `kind` strings and sentences, `RenewalIssue`, `Finding` + `Fix`, `ActivityCause.init(Finding)` | `Problem`, with `RenewalIssue` and `ActivityCause` kept only as stored projections |
| `status()` built by hand as `[String: Any]` | `StatusReport` (Codable) |
| Setup's own helper request and readiness rows | `Readiness`, derived from one check round |
| Source lists in `Package.swift`, `scripts/build.sh` and `scripts/test.sh` | One folder per binary (decision D7) |

## 3. What was examined, and how it changed the plan

These are established designs for event-driven controllers. The descriptions below come from the author's
knowledge of their documentation. None was re-read for this draft, so treat the attributions as unchecked.

- **Erlang/OTP `gen_statem`.** A process holds a state and data. Each event gives a new state and a list
  of actions. A *state timeout* is cancelled automatically when the state changes. This is the source of
  "time is data inside a state": leaving a state drops its deadlines without an `invalidate()` call.
- **The Elm architecture** (`update : Msg -> Model -> (Model, Cmd Msg)`) and **The Composable
  Architecture** for Swift (a reducer returns effects, effects carry cancellation ids). These are the
  source of the pure transition with effects as values, and of ids that make late results harmless.
- **Harel statecharts** (also SCXML and XState). A superstate holds data shared by its substates. Orthogonal
  regions run side by side. This changed the plan in two places. The renewal record and the in-memory
  password belong to the superstate `requested`, so a pause or a sleep does not lose them. The helper link
  and the environment are separate regions, not phases, because they change independently of the
  connection. Run-to-completion (one event at a time, fully) is also taken from statecharts.

Not adopted: a library. The Composable Architecture is built around SwiftUI stores and adds a dependency
for one controller. `gen_statem`'s event postponement is not needed, because no event here must wait for a
later state.

## 4. Scope

**Rebuilt:**

- The controller: `Machine` (state, events, effects, transitions), the runner, the displayed state and its
  sentences, and the `status --json` report.
- The app-helper protocol and the helper's phase. The helper's process and logout bookkeeping becomes one
  enum (decision D6). Its network layer is untouched.
- The failure classification across Python and Swift.
- The readiness list, because RDY-1 asks for one list from one check.
- The worker protocol, which carries codes instead of sentences and adds the code deadline.

**Kept unchanged, and why:**

| Kept | Why |
| --- | --- |
| Helper network layer: `NetworkConfiguration.swift`, `RoutingTable.swift`, `SystemNetwork.swift`, `Validation.swift` | NET-1 to NET-6 hold and are tested. The controller rebuild does not need a change there. |
| Session hand-over: `SessionHandoff.swift` and its file format | INS-3 and PRG-10. The 0.3.17 helper writes the file and the 0.4.0 helper reads it, so its format must not change in this release. |
| Installer and uninstaller scripts | INS-1, INS-2, INS-5. Only the build source list changes (D7). |
| SMS reader `kvpn_sms.py`, except SGN-3, RDY-2 and the removal of its sentences | SGN-1 and SGN-2 hold and are tested. RDY-2 also names `kvpn_sms.py`, so its readiness output changes too. |
| Activity store `ActivityStore.swift` and its stored types `ActivityCause`, `ActivityOutcome`, `RenewalIssue`, `RenewalEvidence` | Saved rows from 0.3.x must still read (PRG-7). These types stay as the stored format. They are produced only from `Problem` (section 11.3). |
| `RecoveryPolicy` (2, 5, 10, 20, 30 s) | REC-3 holds. It moves into the machine's data unchanged. |
| `PathChecker` and `Probe` | REC-4, REC-5 and STA-9 hold. Only `PathReport.finding` becomes `PathReport.problem`. |
| UI views, except what RNW-2, STA-1, STA-3, STA-6, SGN-4, SGN-6, RDY-1 and RDY-4 change | The rebuild changes what the views read, not how they look. |
| `kvpn_gateway.py` sign-in flow | Only its exceptions gain a reason code (decision D8). |

## 5. The machine

### 5.1 Regions

The machine has one main region and three independent regions. They are concurrent: a connected tunnel can
have an unanswered helper poll and a Mac that is about to sleep at the same time. They are not alternatives
of one state.

| Region | Type | Holds | Changes on |
| --- | --- | --- | --- |
| Connection (main) | `ConnectionState` | What the connection is doing. Exactly one case. | Every event |
| Helper link | `HelperLink` | Last helper status, compatibility, unanswered polls, next poll time | Every helper reply, the clock |
| Environment | `Environment` | Network presence, last path report, awake | macOS network and power events, path reports |
| Credential (inside `requested`) | `Credential` | Whether this request's password is in memory | Keychain results, Save, Allow Keychain Access, Disconnect, account rejection |

### 5.2 The state type

Proposed, `macos/App/ConnectionState.swift`. Every type is a value. The password, the session cookie and SMS
codes are never part of the machine, so printing a machine in a test failure or a diagnostic cannot leak
them (PRG-5).

```swift
/// Identity of one piece of asynchronous work. Issued once from `Machine.ids`, never reused in one run of
/// the app, so a reply that carries an older identity can never match the current state.
struct WorkID<Work>: Hashable {
    let value: UInt64
}

enum HelperRequestWork {}
enum SignInWork {}
enum PathCheckWork {}
enum ProbeWork {}
enum PromptWork {}
enum ComparisonWork {}

/// Everything the controller knows. `Machine.handle` is its only writer.
struct Machine: Equatable {
    /// What the connection is doing. Exactly one case at a time.
    var connection: ConnectionState

    /// Facts about the root helper. Every reply updates them, whatever the connection state.
    var helper: HelperLink

    /// What macOS reports about power and the physical network.
    var environment: Environment

    /// The saved KAIST account name and realm. The password lives in the runner's credential store.
    var account: Account

    /// The outcome of the last SMS request, for the KAIST-texts readiness item (RDY-2).
    var lastText: TextRequestOutcome?

    /// Issues every `WorkID` and every Activity row identity. Deterministic, so transitions stay pure.
    var ids: IDSource
}

enum ConnectionState: Equatable {
    /// No connection requested, and the helper confirmed: no transport, no session, routes and DNS removed,
    /// logout finished.
    case off(Off)

    /// No connection requested, and the helper has not confirmed all of the above yet.
    case disconnecting(Disconnecting)

    /// A connection is requested and saved. The phase says what happens now.
    case requested(Requested)
}

struct Off: Equatable {
    /// Why Off needs the person: the saved choice could not be written, or the settings file is unreadable.
    var problem: Problem?
}

struct Disconnecting: Equatable {
    /// The stop request awaiting its reply. Nil after launch, before the first status, and after the reply.
    var stop: WorkID<HelperRequestWork>?

    /// False when the saved choice still says Connect, because writing Disconnect failed.
    var choiceSaved: Bool
}

struct Requested: Equatable {
    var phase: Phase

    /// The renewal in progress, from its start until the new tunnel answers KAIST or the request ends.
    /// It survives pauses, sleep and recovery, so one Activity row records the whole renewal (RNW-4).
    var renewal: RenewalRecord?

    /// Whether this request's password is in memory (SGN-8). Independent of the phase.
    var credential: Credential

    /// Delays after automatic failures: 2, 5, 10, 20, then 30 s. Reset by a network change and by
    /// Connected (REC-3).
    var backoff: RecoveryPolicy
}

enum Credential: Equatable {
    case notRead
    /// The password is in the runner's credential store, until Disconnect, an account change or an
    /// account rejection.
    case held
    /// A silent read failed. Only Save or Allow Keychain Access may show a Keychain dialog (SGN-8).
    case unavailable(KeychainProblem)
}

struct RenewalRecord: Equatable {
    /// The Activity row of this renewal.
    let row: UUID
    let trigger: RenewalTrigger
    let startedAt: Date
    var evidence: RenewalEvidence

    /// Set the first time the renewal needs the person. It then counts as renewed after action (RNW-4).
    var neededAction: Bool
}
```

The phases of a requested connection:

```swift
enum Phase: Equatable {
    /// Waiting for one helper status before deciding: after launch, Connect, wake, or a helper that
    /// answers again.
    case observing(Observing)

    /// Checking network, internet and KVPN server before a sign-in or a resume (REC-5).
    case checkingPath(PathCheck)

    /// Reading the password from Keychain without a dialog, before the step that needs it.
    case readingPassword(PasswordRead)

    /// Rebuilding the transport with the held session (REC-1, REC-4).
    case recovering(Recovery)

    /// Stopping the transport, removing routes and DNS and logging out before a new sign-in:
    /// a requested renewal (RNW-3) or an account change.
    case closingSession(Closing)

    /// The sign-in worker runs.
    case signingIn(SignIn)

    /// The helper starts OpenConnect with the new session.
    case startingTunnel(TunnelStart)

    /// The tunnel is configured. KAIST has not answered through it yet.
    case verifying(Verifying)

    /// The tunnel is configured and KAIST answered through it.
    case connected(Connected)

    /// An automatic retry is pending.
    case waiting(Waiting)

    /// Automatic sign-in is paused until Retry Now, to avoid sending more texts (SGN-5).
    case paused(Pause)

    /// A sign-in or renewal needs the password, and Keychain refused a silent read (INS-4).
    case needsKeychainPermission(KeychainWait)

    /// Only the person can fix the cause, or the fix is observed from outside, such as a reinstall.
    case blocked(Blocked)

    /// The Mac sleeps. Nothing runs.
    case asleep(Asleep)
}

struct Observing: Equatable {
    let request: WorkID<HelperRequestWork>
    let reason: ObservingReason     // .launch, .connect, .wake, .helperAnswered
}

struct PathCheck: Equatable {
    let id: WorkID<PathCheckWork>

    /// The problem being rechecked. The display keeps it during the recheck instead of flashing Connecting.
    let rechecking: Problem?
}

struct PasswordRead: Equatable {
    let then: AfterPassword         // .signIn, .closeForRenewal
}

struct Recovery: Equatable {
    let cause: RecoveryCause        // .networkChanged, .kaistSilent, .transportInterrupted, .heldSession
    /// The resume request awaiting its reply. Nil when the helper is already rebuilding by itself.
    var request: WorkID<HelperRequestWork>?
    let since: Date
}

struct Closing: Equatable {
    let reason: ClosingReason       // .requestedRenewal, .accountChanged
    var stop: WorkID<HelperRequestWork>?
}

/// One sign-in, from worker start to an accepted session.
struct SignIn: Equatable {
    let id: WorkID<SignInWork>
    let startedAt: Date

    /// The whole attempt's end: 300 s after the start, today's `authenticationTimeout`, and the worker's
    /// own budget. Its reason is not recorded today. PRG-9 asks for one (section 16.2).
    let deadline: Date

    var step: SignInStep
}

enum SignInStep: Equatable {
    /// The worker signs in. No SMS is requested yet, so a network failure is retried automatically.
    case started

    /// The worker announced the SMS request. From here, every failure pauses (SGN-5), and no control may
    /// start another sign-in (SGN-4).
    case requestingSMS(at: Date)

    /// The text was requested. The code comes from Messages or from the person.
    case awaitingCode(CodeWait)

    /// KAIST verified the code and reports another active session (SGN-7).
    case awaitingConsent(Consent)

    /// A typed code or the consent was sent. Waiting for the session.
    case finishing
}

struct CodeWait: Equatable {
    let requestedAt: Date

    /// When the worker stops accepting a code, as the worker reports it. Today 120 s after the request
    /// (`CODE_WAIT_SECONDS`), never later than the attempt deadline (SGN-6, decision D3).
    let deadline: Date

    var entry: CodeEntry
}

enum CodeEntry: Equatable {
    /// Read from Messages without a person.
    case automatic

    /// Typed by the person. The prompt ties the dialog to this wait. The reason says why Messages
    /// cannot supply the code.
    case manual(prompt: WorkID<PromptWork>, unreadable: SMSReason?)
}

struct Consent: Equatable {
    /// The earlier of the worker's consent deadline and the attempt deadline.
    let deadline: Date
}

struct TunnelStart: Equatable {
    let request: WorkID<HelperRequestWork>
    let session: SessionTimes
}

struct Verifying: Equatable {
    let tunnel: TransportID
    let network: TunnelNetwork
    let session: SessionTimes
    var probe: KAISTProbe
}

struct Connected: Equatable {
    let tunnel: TransportID
    let network: TunnelNetwork
    let session: SessionTimes
    let since: Date
    var probe: KAISTProbe
    var comparison: WorkID<ComparisonWork>?
}

/// The check of KAIST's DNS through the tunnel (REC-4).
struct KAISTProbe: Equatable {
    var inFlight: WorkID<ProbeWork>?

    /// When the next check is due: 60 s after an answer, 10 s after one unanswered check.
    var nextAt: Date

    /// One unanswered check changes nothing visible. The second in a row leaves the phase.
    var missedOnce: Bool
}

struct Waiting: Equatable {
    let problem: Problem

    /// When to try again. Nil when an event ends the wait instead, such as the network returning.
    let retryAt: Date?
}

struct Pause: Equatable {
    let problem: Problem
    let since: Date
}

struct KeychainWait: Equatable {
    let problem: KeychainProblem
    let then: AfterPassword
}

struct Blocked: Equatable {
    let problem: Problem
}

struct Asleep: Equatable {
    let since: Date

    /// What must still hold after wake. A sign-in interrupted after its SMS request becomes a pause here.
    let holding: Hold?
}

enum Hold: Equatable {
    case paused(Pause)
    case keychain(KeychainWait)
}
```

The other regions:

```swift
struct HelperLink: Equatable {
    /// The last status the helper sent. Nil until the first reply.
    var status: HelperStatus?

    var compatibility: Compatibility        // .unknown, .compatible, .incompatible(found: ProtocolVersion?)

    /// Status polls in a row without a reply within 10 s. A loaded Mac can delay one reply, so the helper
    /// counts as unanswered only at 3, which is 30 s (NET-5).
    var unansweredPolls: Int

    /// When the next status poll is due: 10 s after the last reply, while awake. Nil while asleep.
    var nextPollAt: Date?

    var poll: WorkID<HelperRequestWork>?
}

struct Environment: Equatable {
    var network: NetworkPresence            // .unknown, .offline, .online
    var lastPath: PathReport?
    var awake: Bool
}
```

### 5.3 Invariants that the types enforce

1. A sign-in worker runs only in `signingIn`. Every transition out of `signingIn`, except an accepted
   session, emits `cancelSignIn` for its id.
2. An SMS request is outstanding exactly when the phase is `signingIn` with a step after `started`.
3. A KAIST probe is scheduled only in `verifying` and `connected`.
4. A retry time exists only in `waiting`.
5. A renewal record and the in-memory password exist only while a connection is requested.
6. Off means the helper confirmed the stop. There is no "Off but not confirmed" value.

### 5.4 Combinations of today's flags that can no longer be written

| Today's combination | Why it was possible | Why it cannot be written now |
| --- | --- | --- |
| `codePrompt != nil` and `confirmationExpiresAt != nil` | Two independent optionals | `awaitingCode` and `awaitingConsent` are two cases of one `SignInStep`. |
| `authenticating` and `clearingSession` | Two booleans | `signingIn` and `closingSession` are two phases. |
| `smsRequested` without `authenticating` | `invalidateWork` reset one and not always the other | The SMS request is a step of `SignIn`. After the attempt it lives on only as the `Pause` problem. |
| `blocked` and `authenticating` | Two booleans | `blocked` and `signingIn` are two phases. |
| `sleeping` and `authenticating` | Cleared by convention in `setSleeping` | `asleep` holds no sign-in. |
| `renewalCredentialWarning` with `authenticationFailure == nil` | A `didSet` kept them together | The warning is `Credential.unavailable`, a region of its own. |
| `disconnectConfirmed` with `settings.desired` | Two variables | `off` exists only when not requested. |
| `stopNeedsSaving` while requested | Two variables | `choiceSaved` exists only in `Disconnecting`. |
| `connection == .connected` with a `finding` | Both set by `show()` | The display is derived. A connected phase has no problem. |
| `kaistFailures >= 2` while connected | A counter checked after the fact | `missedOnce` holds one miss. The second miss is a transition. |
| `probing` with no running tunnel | `stopProbes()` called by convention | The probe is part of `Verifying` and `Connected` only. |
| `nextAttempt` set while connected | One shared optional | `retryAt` exists only in `Waiting`. |
| A reply after `generation += 1` acting on the new state | A counter compared at each callback | Each reply carries the `WorkID` of its request. Only the state holding that id accepts it. |
| `renewal.replacementStarted == false` while signing in | Two fields of `Renewal` | Credential check, closing and signing in are phases. The renewal record keeps only evidence. |

## 6. Events, effects and the runner

### 6.1 Events

Proposed, `macos/App/ConnectionEvent.swift`.

```swift
/// Everything that can change the machine. Each result of an effect carries the id of that effect.
enum Event: Equatable {
    // The person, the menu and the `auto-kvpn` command.
    /// The runner writes the saved choice first. The transition must know whether it was saved.
    case connect(ChoiceSave)
    case disconnect(ChoiceSave)
    /// Retry Now, and Sign In Again after an expired confirmation.
    case retryNow
    /// Renew Session, for the session the person saw (RNW-3).
    case renewSession(SessionTimes)
    case replaceOtherSession(WorkID<SignInWork>)
    /// The code is a secret type with a redacted description.
    case submitCode(WorkID<PromptWork>, SMSCode)
    /// Save in Account settings. The password goes to the credential store, never into the event.
    case accountSaved(Account, passwordGiven: Bool)
    /// Allow Keychain Access succeeded with a macOS dialog.
    case keychainAccessAllowed
    case compareRoutes

    // Results of effects.
    case helperReplied(WorkID<HelperRequestWork>, HelperReply)
    case worker(WorkID<SignInWork>, WorkerMessage)
    case workerEnded(WorkID<SignInWork>)
    case pathReported(WorkID<PathCheckWork>, PathReport)
    case kaistProbed(WorkID<ProbeWork>, milliseconds: Double?)
    case routesCompared(WorkID<ComparisonWork>, viaVPN: Double?, direct: Double?)
    case passwordRead(PasswordReadResult)        // .read, .failed(KeychainProblem)

    // macOS.
    case networkChanged(NetworkPresence)
    case willSleep
    case didWake

    // Time. The runner's one timer fired. The current time comes with every event.
    case clock
}
```

### 6.2 Effects

```swift
/// Everything the machine asks the outside world to do. The runner executes effects in order and decides
/// nothing.
enum Effect: Equatable {
    case sendHelper(WorkID<HelperRequestWork>, HelperRequest)
    /// The runner adds the held password from its credential store.
    case startSignIn(WorkID<SignInWork>, Account, deadline: Date)
    case submitCode(WorkID<SignInWork>, SMSCode)
    case confirmReplacement(WorkID<SignInWork>)
    case cancelSignIn(WorkID<SignInWork>)
    /// A silent Keychain read. The result returns as `passwordRead`.
    case readPassword(Account)
    case forgetPassword
    case checkPath(WorkID<PathCheckWork>)
    /// Drops queued path checks of earlier work (`PathChecker.invalidate`).
    case cancelPathChecks
    case probeKAIST(WorkID<ProbeWork>, TunnelNetwork)
    case compareRoutes(WorkID<ComparisonWork>, TunnelNetwork, physicalInterface: String)
    /// A probe, internet sample or comparison that the transition accepted, for live statistics.
    case measure(Measurement)
    /// A saved Activity change: a renewal row, its evidence or its outcome.
    case record(ActivityChange)
}
```

Notifications, statistics, problem rows of Activity and history marks are not effects. They are derived
after every transition from the machine before and after it (sections 6.5, 9.3 and 12).

### 6.3 The transition function

Proposed, `macos/App/ConnectionMachine.swift`. `handle` is a `mutating` method on a value type. That is
the same contract as a function `(Machine, Event, Date) -> (Machine, [Effect])`: the result depends only
on its inputs.

```swift
extension Machine {
    /// Decide what one event changes. The only writer of the machine. Every action on the outside world is
    /// returned as an effect, so a test checks a decision without running anything.
    mutating func handle(_ event: Event, at now: Date) -> [Effect] {
        // Facts first. A helper reply updates what is known about the helper in every state.
        if case .helperReplied(let id, let reply) = event {
            helper.observe(id, reply, at: now)
        }

        switch connection {
        case .off(let off):
            return handleOff(off, event, at: now)

        case .disconnecting(let stopping):
            return handleDisconnecting(stopping, event, at: now)

        case .requested(var request):
            // Disconnect, sleep, network changes, helper problems and account changes apply in every phase.
            let effects = handleCommon(&request, event, at: now) ?? handlePhase(&request, event, at: now)
            if case .requested = connection { connection = .requested(request) }
            return effects
        }
    }

    /// The earliest time the machine needs a clock event. The runner keeps one timer at this time.
    var nextDeadline: Date? {
        [helper.nextPollAt, connection.deadline].compactMap { $0 }.min()
    }
}
```

Four cases, written out. Bodies of the helper functions are omitted.

A worker message is accepted only by the sign-in that is running now. A failure before the SMS request is
retried. After it, the sign-in pauses.

```swift
extension Requested {
    mutating func receive(_ message: WorkerMessage, from id: WorkID<SignInWork>, at now: Date,
                          ids: inout IDSource) -> [Effect] {
        guard case .signingIn(var signIn) = phase, signIn.id == id else { return [] }

        switch message {
        case .smsRequested:
            signIn.step = .requestingSMS(at: now)
            phase = .signingIn(signIn)
            return milestone(.smsRequested, at: now)

        case .failed(let failure):
            let problem = Problem.signIn(failure)
            if signIn.step == .started && failure.isRetriedBeforeSMS {
                let delay = backoff.delayAfterFailure()
                phase = .waiting(Waiting(problem: problem, retryAt: now.addingTimeInterval(delay)))
            } else {
                phase = .paused(Pause(problem: problem, since: now))
            }
            var effects = issue(problem, at: now)
            if failure == .accountRejected {
                credential = .notRead
                effects.append(.forgetPassword)
            }
            return effects

        // smsRequested, waitingForCode, codeFound, consentNeeded and session are omitted here.
        // Section 7 lists their transitions.
        default:
            return []
        }
    }
}
```

KAIST ends the session at its natural end. A renewal starts with no stop and no logout (RNW-1).

```swift
extension Requested {
    mutating func observeTransport(_ status: HelperStatus, at now: Date, ids: inout IDSource) -> [Effect] {
        guard case .connected(let up) = phase else { return [] }

        switch (status.transport, status.session) {
        case (.connected(let id), _) where id == up.tunnel:
            return []

        case (.stopped, .ended) where now >= up.session.expiresAt:
            let record = RenewalRecord(row: ids.nextRow(), trigger: .scheduled, startedAt: now,
                                       evidence: RenewalEvidence(trigger: .scheduled), neededAction: false)
            renewal = record
            return [.record(.add(record.entry))] + beginSignIn(at: now, ids: &ids)

        // reconnecting, a different transport, and a stop before expiry are omitted here. Section 7 lists them.
        default:
            return []
        }
    }
}
```

The attempt deadline and the consent deadline are dates in the state. The clock event compares them.

```swift
extension Requested {
    mutating func tick(at now: Date) -> [Effect] {
        guard case .signingIn(let signIn) = phase else { return [] }

        let failure: SignInFailure
        if case .awaitingConsent(let consent) = signIn.step, now >= consent.deadline {
            failure = .consentExpired
        } else if now >= signIn.deadline {
            failure = .timedOut
        } else {
            return []
        }
        phase = .paused(Pause(problem: .signIn(failure), since: now))
        return [.cancelSignIn(signIn.id)] + issue(.signIn(failure), at: now)
    }
}
```

Saving the same account during a sign-in only fills the credential region (SGN-4). There is no path from
this event to `startSignIn` while a sign-in runs.

```swift
extension Requested {
    mutating func accountSaved(sameAccount: Bool, passwordGiven: Bool, at now: Date) -> [Effect] {
        if passwordGiven {
            credential = .held
        }
        guard sameAccount else {
            return closeForAccountChange(at: now)     // only reachable when no SMS request is outstanding
        }
        if case .needsKeychainPermission(let wait) = phase, credential == .held {
            return continueAfterPassword(wait.then, at: now)
        }
        return []
    }
}
```

### 6.4 Stale events

Every result event carries a `WorkID`. The rule is one sentence: **a result is accepted only if the current
state holds its id.** Three consequences:

- A worker message from a cancelled sign-in finds no `signingIn` with that id. It changes nothing. This
  replaces the `generation` checks in `signIn()`, `callHelper()` and `startPathCheck()`.
- A KAIST probe that finishes after a network change finds a new phase without that probe id. This replaces
  `probeGeneration` and `measuredTunnel`.
- A helper reply always updates the helper link, because a status is a fact about the helper at that moment.
  It completes a step only in the phase that holds its request id. The runner sends helper requests one at
  a time on one serial queue, as today, so replies arrive in order and a fact is never older than the one
  before it.

### 6.5 The runner

Proposed, `macos/App/Controller.swift`, rewritten. It keeps the name `Controller` because the menu, the
command socket and Setup already call it that.

```swift
/// Runs the machine. Turns macOS callbacks, replies and one timer into events, executes effects and
/// publishes the derived display. It decides nothing.
final class Controller {
    private(set) var machine: Machine
    private(set) var statistics: Statistics
    private var problems = ActivityTracker()
    private var queue: [Event] = []
    private var handling = false
    private var timer: Timer?
    private let services: ControllerServices
    var changed: (() -> Void)?

    var display: Display { Display(machine, at: services.now()) }

    /// Events are handled one at a time, each to completion, in arrival order. An effect that answers at
    /// once, such as a test fake or a Keychain read, queues its event behind the current one.
    func send(_ event: Event) {
        queue.append(event)
        guard !handling else { return }
        handling = true
        while !queue.isEmpty {
            let event = queue.removeFirst()
            let before = machine
            let effects = machine.handle(event, at: services.now())
            observe(event, from: before)
            effects.forEach(execute)
        }
        handling = false
        rescheduleTimer(at: machine.nextDeadline)
        changed?()
    }
}

/// The outside world. Tests replace each member. None of them decides anything.
struct ControllerServices {
    var now: () -> Date
    var helper: (HelperRequest, @escaping (HelperReply) -> Void) -> Void
    var signIn: SignInWorker
    var checkPath: (@escaping (PathReport) -> Void) -> Void
    var cancelPathChecks: () -> Void
    var probeKAIST: (TunnelNetwork, @escaping (Double?) -> Void) -> Void
    var compareRoutes: (TunnelNetwork, String, @escaping (Double?, Double?) -> Void) -> Void
    var credentials: CredentialStore
    var saveChoice: (Bool) -> ChoiceSave
    var record: (ActivityChange) -> Void
}
```

The runner also owns the `NWPathMonitor` and its signature filter (one `networkChanged` per real change,
because a dock produces bursts), the sleep and wake observers, and the command socket handler.

`observe(event, from:)` feeds three existing owners from one derived `Observation`: `Statistics.update`,
`ActivityTracker.observe` and the history marks. Today `observeState()` needs 30 lines of special cases to
tell a retained tunnel from an outage during a Keychain warning. With the credential as its own region, the
phase alone says whether the tunnel is up, so those cases disappear.

## 7. Transition table

An event not listed for a state changes nothing and has no effect. Helper replies still update the helper
link. "Problem row" and "renewal evidence" are written by the observation step and by `record` effects.

### 7.1 Rules for every requested phase

These rules run before the phase's own rows.

| Event | Condition | Next | Effects |
| --- | --- | --- | --- |
| `disconnect(saved)` | any phase | `disconnecting(stop, choiceSaved)` | `cancelSignIn` if signing in, `cancelPathChecks`, `forgetPassword`, `sendHelper(.stop)`, renewal row ends |
| `connect` | `paused` or `blocked` | as `retryNow` | as `retryNow` |
| `connect` | any other phase | unchanged | none (SGN-4: a repeated Connect never starts a sign-in) |
| `willSleep` | signing in after its SMS request | `asleep(holding: .paused(.signIn(.interruptedAfterSMS)))`, or `.consentInterrupted` when awaiting consent | `cancelSignIn`, `cancelPathChecks` |
| `willSleep` | `paused`, `needsKeychainPermission` | `asleep(holding:` that phase`)` | none |
| `willSleep` | any other phase | `asleep(holding: nil)` | `cancelSignIn` if signing in, `cancelPathChecks` |
| `networkChanged(.offline)` | signing in after its SMS request | `paused(.signIn(.interruptedAfterSMS))` | `cancelSignIn` |
| `networkChanged(.offline)` | `paused`, `needsKeychainPermission`, `blocked`, `asleep` | unchanged | none |
| `networkChanged(.offline)` | any other phase | `waiting(.noNetwork, retryAt: nil)` | `cancelSignIn` if signing in, `cancelPathChecks` |
| `networkChanged(.online)` | signing in after its SMS request | `paused(.signIn(.interruptedAfterSMS))` | `cancelSignIn` |
| `networkChanged(.online)` | `paused`, `needsKeychainPermission`, `blocked`, `asleep` | unchanged | none |
| `networkChanged(.online)` | a transport runs or a session is held, before expiry | `recovering(.networkChanged)`, backoff reset | `sendHelper(.resume)` |
| `networkChanged(.online)` | any other phase | `checkingPath`, backoff reset | `cancelSignIn` if signing in, `checkPath` |
| `helperReplied(_, .incompatible)` | any phase | `blocked(.helperIncompatible(found))` | `cancelSignIn` if signing in |
| `helperReplied(_, .unanswered)` | third status poll in a row | `blocked(.helperUnanswered)` | none |
| status with `network: .failed(f)` or `.cleanupPending(f)` | `f.retryable` | `waiting(.network(f), retryAt: backoff)` | none |
| same | not `f.retryable` | `blocked(.network(f))` | none |
| `accountSaved(same account)` | any phase | phase unchanged, `credential = .held` if a password was given | none, except `needsKeychainPermission` continues (7.2) |
| `accountSaved(other account)` | no SMS request outstanding | `closingSession(.accountChanged)` | `cancelSignIn` if signing in, `forgetPassword`, `sendHelper(.stop)`, renewal row ends |
| `accountSaved(other account)` | SMS request outstanding | not sent: the Save control is disabled (decision D4) | none |
| `keychainAccessAllowed` | any phase | `credential = .held` | none, except `needsKeychainPermission` continues |

### 7.2 Rows per phase

| Phase | Event | Next | Effects |
| --- | --- | --- | --- |
| `observing` | its status: transport `connected(id)` with a tunnel | `verifying(id)` | `probeKAIST`, `readPassword` if `notRead` (adoption check) |
| `observing` | its status: transport `starting` or `reconnecting` | `recovering(.heldSession, request: nil)` | none |
| `observing` | its status: stopped, session `held` | `checkingPath` | `checkPath` |
| `observing` | its status: stopped, session `ended`, at or past expiry | renewal begins (`.scheduled`) | as 7.3 |
| `observing` | its status: stopped, no session | `checkingPath` | `checkPath` |
| `checkingPath` | its report, no problem, session held | `recovering(.heldSession)` | `sendHelper(.resume)` |
| `checkingPath` | its report, no problem, `credential == .held` | `signingIn(.started)` | `startSignIn`, milestone `signInStarted` |
| `checkingPath` | its report, no problem, `credential == .notRead` | `readingPassword(.signIn)` | `readPassword` |
| `checkingPath` | its report, no problem, `credential == .unavailable(k)` | `needsKeychainPermission(k, .signIn)` | none |
| `checkingPath` | its report with a problem | `waiting(problem, retryAt)`: 60 s for no network, otherwise backoff | issue |
| `readingPassword` | `passwordRead(.read)` | `signingIn` or `closingSession(.requestedRenewal)` | `startSignIn` or `sendHelper(.stop)` |
| `readingPassword` | `passwordRead(.failed(k))` | `needsKeychainPermission(k, then)` | issue `.keychain(k)` |
| `recovering` | status: transport `connected(id)` | `verifying(id)` | `probeKAIST` |
| `recovering` | status: stopped, session held, no network failure | `waiting(.transportEnded, retryAt: backoff)` | none |
| `recovering` | status: stopped, session ended, at or past expiry | renewal begins (`.scheduled`) | as 7.3 |
| `recovering` | status: stopped, session ended before expiry (KAIST rejected it, REC-2) | `checkingPath` | `checkPath` |
| `closingSession` | status: stopped, no session, not logging out, clean | `checkingPath` | `record(.logout)`, milestone `previousSessionStopped` |
| `closingSession` | status: `stopping` or `loggingOut` | unchanged | transport stop evidence once |
| `signingIn` | `worker(.smsRequested)` | step `requestingSMS(now)` | milestone `smsRequested` |
| `signingIn` | `worker(.waitingForCode(automatic: true, deadline))` | step `awaitingCode(.automatic)` | none |
| `signingIn` | `worker(.waitingForCode(automatic: false, reason, deadline))` | step `awaitingCode(.manual(newPrompt, reason))`, or same prompt with a new reason | issue `verificationCodeRequired` |
| `signingIn` | `worker(.codeFound(arrivedAt))` | unchanged | `lastText = .arrived(arrivedAt)` |
| `signingIn` | `worker(.consentNeeded(deadline))` | step `awaitingConsent(min(deadline, attempt deadline))` | issue `replacementConfirmation` |
| `signingIn` | `worker(.session(grant))`, valid and more than 1 s left | `startingTunnel` | `sendHelper(.start(grant))`, milestone `sessionAccepted` |
| `signingIn` | `worker(.session(grant))`, invalid or expired | `paused(.sessionInvalid)` or `paused(.sessionExpiredBeforeStart)` | issue |
| `signingIn` | `worker(.failed(f))`, step `started`, `f` retried before SMS | `waiting(.signIn(f), retryAt: backoff)` | issue |
| `signingIn` | `worker(.failed(f))`, any other case | `paused(.signIn(f))` | issue, `forgetPassword` if account rejected |
| `signingIn` | `workerEnded` | `paused(.signIn(.endedWithoutSession))` | issue |
| `signingIn` | `submitCode(prompt, code)` for its manual prompt | step `finishing` | `submitCode` |
| `signingIn` | `replaceOtherSession(id)`, awaiting consent, before its deadline | step `finishing` | `confirmReplacement` |
| `signingIn` | `clock`, past the consent or attempt deadline | `paused(.consentExpired)` or `paused(.timedOut)` | `cancelSignIn`, issue |
| `startingTunnel` | its reply `refused(r)` | `blocked(.helperRefused(r))` | issue `tunnelStart` |
| `startingTunnel` | status: transport `connected(id)` | `verifying(id)` | `probeKAIST`, milestone `tunnelConfigured` |
| `verifying` | `kaistProbed(id, ms)` | `connected`, backoff reset, renewal completes | `measure`, renewal outcome recorded |
| `verifying` | `kaistProbed(id, nil)`, first miss | `missedOnce`, next check in 10 s | `measure` |
| `verifying` | `kaistProbed(id, nil)`, second miss | `recovering(.kaistSilent)` | `measure`, `sendHelper(.resume)` |
| `connected` | `clock` at `probe.nextAt` | probe in flight | `probeKAIST`, `checkPath` (internet sample) |
| `connected` | `kaistProbed(id, ms)` | next check in 60 s | `measure` |
| `connected` | `kaistProbed(id, nil)`, first miss | `missedOnce`, next check in 10 s, nothing visible | `measure` |
| `connected` | `kaistProbed(id, nil)`, second miss | `recovering(.kaistSilent)` | `measure`, `sendHelper(.resume)` |
| `connected` | status: transport `reconnecting` | `recovering(.transportInterrupted, request: nil)` | none |
| `connected` | status: stopped, session ended, at or past expiry | renewal begins (`.scheduled`) | as 7.3 |
| `connected` | `renewSession(times)`, times match, no renewal, credential not unavailable | renewal begins (`.requested`) | as 7.3 |
| `connected` | `compareRoutes`, none running | `comparison = id` | `compareRoutes` |
| `connected` | `routesCompared(id, …)` for its comparison | `comparison = nil` | `measure(.comparison)` |
| `waiting` | `clock` at `retryAt` | `checkingPath(rechecking: problem)` | `checkPath` |
| `waiting` | `retryNow`, helper network failure, session held | `recovering(.heldSession)` | `sendHelper(.resume)` |
| `waiting` | `retryNow`, helper network failure, no session | unchanged | `sendHelper(.stop)` (cleanup without resuming a missing session) |
| `waiting` | `retryNow`, any other problem | `checkingPath` | `checkPath` |
| `paused` | `retryNow` | `checkingPath` | `checkPath` |
| `needsKeychainPermission` | `keychainAccessAllowed`, or Save with a password | continue `then` | `startSignIn` or `sendHelper(.stop)` |
| `needsKeychainPermission` | `retryNow` | `readingPassword(then)` | `readPassword` |
| `blocked` | compatible status, for a helper problem | `observing(.helperAnswered)` and decide | as `observing` |
| `blocked` | `retryNow` | `observing(.connect)` | `sendHelper(.status)` |
| `asleep` | `didWake`, holding a pause or Keychain wait | that phase | none |
| `asleep` | `didWake`, holding nothing | `observing(.wake)` | `sendHelper(.status)` |

### 7.3 A renewal begins

From `connected`, `recovering` or `observing`, on either trigger:

1. A `RenewalRecord` is created and its Activity row is added (`record(.add)`).
2. At expiry: `credential == .held` gives `signingIn`. `notRead` gives `readingPassword(.signIn)`.
   `unavailable(k)` gives `needsKeychainPermission(k, .signIn)`, and the renewal needs action.
3. Requested: `credential == .held` gives `closingSession(.requestedRenewal)` with `sendHelper(.stop)`.
   `notRead` gives `readingPassword(.closeForRenewal)`. A failed read leaves the tunnel up and records that
   the renewal needs action, as today.

The renewal completes when `verifying` receives KAIST's first answer. Its outcome is `renewed`, or
`renewedAfterAction` when `neededAction` is set (RNW-4).

### 7.4 Off and Disconnecting

| State | Event | Next | Effects |
| --- | --- | --- | --- |
| `off` | `connect(.saved)` | `requested(observing(.connect))` | `sendHelper(.status)` |
| `off` | `connect(.failed)` | `off(.choiceNotSaved(.connect))` | none |
| `off` | status: a transport runs or a session is held | `disconnecting` | `sendHelper(.stop)` |
| `disconnecting` | status: stopped, no session, clean, not logging out | `off`, or `off(.choiceNotSaved(.disconnect))` when the choice was not saved | none |
| `disconnecting` | status: a transport still runs, no stop in flight | unchanged | `sendHelper(.stop)` |
| `disconnecting` | `connect(.saved)` | `requested(observing(.connect))` | `sendHelper(.status)` |

At launch the machine starts in `requested(observing(.launch))` when the saved choice is Connect, and in
`disconnecting(stop: nil)` otherwise. The first status decides in both cases, as `reconcile()` does today.

## 8. State diagram

Proposed. The diagram shows the main region only. The helper link, the environment and the credential are
concurrent regions (5.1) and are not drawn as states. Disconnect leaves `Requested` from every phase. Sleep
enters `Asleep` from every phase. A helper problem enters `Blocked` from every phase. Those three are drawn
once, from the superstate. The diagram was not render-checked.

```mermaid
stateDiagram-v2
    [*] --> Observing: launch, Connect saved
    [*] --> Disconnecting: launch, Disconnect saved
    Off --> Requested: Connect
    Requested --> Disconnecting: Disconnect
    Disconnecting --> Off: helper confirms stop, cleanup and logout

    state Requested {
        Observing --> Verifying: tunnel up
        Observing --> Recovering: transport rebuilding
        Observing --> CheckingPath: no tunnel
        CheckingPath --> Recovering: path clear, session held
        CheckingPath --> SigningIn: path clear, password held
        CheckingPath --> ReadingPassword: path clear, password not read
        CheckingPath --> Waiting: broken link
        ReadingPassword --> SigningIn: read
        ReadingPassword --> NeedsKeychainPermission: refused
        NeedsKeychainPermission --> SigningIn: Allow Keychain Access
        SigningIn --> StartingTunnel: session accepted
        SigningIn --> Waiting: failed before the SMS request
        SigningIn --> Paused: failed after the SMS request
        StartingTunnel --> Verifying: hook configured the tunnel
        Verifying --> Connected: KAIST answered
        Verifying --> Recovering: two silent checks
        Connected --> Recovering: two silent checks or network change
        Connected --> SigningIn: KAIST ended the session at expiry
        Connected --> ClosingSession: Renew Session
        ClosingSession --> CheckingPath: stopped, cleaned, logged out
        Recovering --> Verifying: transport configured
        Recovering --> CheckingPath: session rejected before expiry
        Recovering --> SigningIn: session ended at expiry
        Waiting --> CheckingPath: retry time or network back
        Paused --> CheckingPath: Retry Now
        Blocked --> Observing: fix observed or Retry Now
        Asleep --> Observing: wake
        Asleep --> Paused: wake, pause held
    }
```

The diagram is simplified in one place: a renewal or sign-in passes through `ReadingPassword` whenever
the password is not in memory yet.

One path, read aloud: a Mac with a working tunnel reaches the session's expiry. KAIST closes the
session, OpenConnect exits, and the next helper status says "stopped, session ended". The phase moves from
`Connected` to `SigningIn` with a renewal record. The worker reads the code from Messages. The session goes
to `StartingTunnel`, then `Verifying`, and KAIST's first answer completes the renewal in `Connected`.

## 9. What the person sees

### 9.1 The displayed state

Proposed, `macos/App/ConnectionDisplay.swift`. The six icon states are derived. `Connection` gains
`renewing` (open question 6, decision D1).

```swift
/// The connection as the icon, the panel and `status --json` show it. Derived, never stored.
enum Connection: String, Codable {
    case off
    case connecting
    case renewing
    case waiting
    case actionRequired = "needs-you"
    case connected
}

/// Everything the panel, the menu, notifications and the command show for one machine.
struct Display: Equatable {
    let connection: Connection
    let problem: Problem?
    let sentence: String
    let fix: Fix?
    /// "Enter by 14:32:10" for a typed code, "Confirm by …" for consent (SGN-6, SGN-7).
    let deadline: Date?
    let actions: Set<Action>
}
```

| Phase | Shown as | Sentence |
| --- | --- | --- |
| `off` | Off, or Action required with a problem | "Disconnected." or the problem |
| `disconnecting` | Off. Waiting for a retryable cleanup. Action required when the helper does not answer. | "Disconnecting." or the problem |
| `observing`, `checkingPath`, `readingPassword` | Connecting, or Renewing with a renewal. `checkingPath` with `rechecking` keeps Waiting. | "Checking the network." |
| `recovering` | Connecting, or Renewing | by cause, such as "Rebuilding the tunnel over the current network." |
| `closingSession` | Renewing, or Connecting for an account change | "Closing the previous session before signing in." |
| `signingIn` `started`, `requestingSMS`, `awaitingCode(.automatic)`, `finishing` | Connecting, or Renewing | "Signing in to KAIST." and the step's sentence |
| `signingIn` `awaitingCode(.manual)` | Action required, fix Enter Code or the Messages fix, with deadline | `Problem` sentence of the reason |
| `signingIn` `awaitingConsent` | Action required, fix Replace Other Session, with deadline | "Your SMS was verified. Replacing the active session ends that connection." |
| `startingTunnel`, `verifying` | Connecting, or Renewing | "Starting the tunnel." or "Tunnel configured. Checking KAIST through it." |
| `connected` | Connected | "Connected. Renews at 15:22." Past expiry: "Session expiry reached. Auto KVPN signs in again when KAIST closes it." |
| `waiting` | Waiting, or Action required when the problem needs the person (a captive portal) | the problem |
| `paused` | Action required | the problem, plus "Automatic sign-in is paused to avoid repeated codes." after an SMS request |
| `needsKeychainPermission`, `blocked` | Action required | the problem |
| `asleep` | Waiting, or Action required while holding a pause | "This Mac is asleep. Auto KVPN reconnects after wake." |

A Keychain warning on a working tunnel (`connected` with `credential == .unavailable`) is shown as Connected
with a readiness problem, not as Action required (decision D2). Today it is Action required.

### 9.2 Controls (STA-3)

`Display.actions` is the one owner of which control is enabled. The status panel, the menu and Settings
read it.

| Control | Enabled when |
| --- | --- |
| Connect | not requested |
| Disconnect | requested, or `disconnecting` |
| Retry Now, Sign In Again | `waiting`, `paused`, `blocked`, `needsKeychainPermission` |
| Renew Session… | `connected`, no renewal, credential not unavailable |
| Replace Other Session | `awaitingConsent` before its deadline |
| Enter Verification Code… | `awaitingCode(.manual)` before its deadline |
| Compare Routes | `connected`, no comparison running |
| Save (another account) | no SMS request outstanding, otherwise disabled with an explanation (D4) |
| Save (same account), Allow Keychain Access | always. They never start a sign-in. |

A displayed action carries what the person saw: `renewSession(SessionTimes)`, `replaceOtherSession(id)` and
`submitCode(promptID, …)`. This replaces `RenewalContext` and `actionGeneration`.

### 9.3 Notifications

`NotificationPolicy.alert` keeps its rule set but reads `Display` instead of `(Connection, message,
Finding)`. Two additions follow from the display:

- Renewing gives one alert keyed by the renewal row: "Renewing the KVPN session. About a minute offline."
  (RNW-2). It clears when the renewal completes.
- A renewal that enters Action required replaces it with the action alert. That is the second notification,
  and it comes only on failure.

## 10. The app-helper protocol

### 10.1 Types

Proposed, `macos/Shared/HelperProtocol.swift`. The helper builds these values, the app decodes them, and the
test fakes return them. A renamed field breaks all three at compile time.

```swift
/// The version of the app-helper protocol. A reader accepts its own major version with any minor version,
/// and refuses another major version by name (INS-2).
struct ProtocolVersion: Codable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int

    static let helper = ProtocolVersion(major: 2, minor: 0)

    var description: String { "\(major).\(minor)" }

    // Encodes as the string "2.0". Decodes "2.0", and decodes a bare integer, which only a 0.3 helper
    // sends, as that major version, so 0.3's protocol 1 is refused as "1.0".
}

/// One request to the root helper. Each case is a fixed operation. None can name a program, a route or a
/// server (PRG-6).
enum HelperRequest: Equatable {
    case status
    case start(SessionGrant)
    case resume
    case stop
    /// The installer only (peer is root).
    case handOver
    /// OpenConnect's network hook only (peer is root, and VPNPID is the managed process).
    case networkHook(HookValues)
}

/// A session from the sign-in. The cookie's description is redacted.
struct SessionGrant: Equatable {
    let cookie: SessionCookie
    /// Seconds left of the session, 1 to 36 000 (KAIST's ten hours).
    let lifetime: TimeInterval
}

enum HelperReply: Equatable {
    case status(HelperStatus)
    /// The helper refused the request, with a fixed code.
    case refused(HelperRefusal)
    /// No reply within 10 s.
    case unanswered
    /// Another major version, or a reply without one.
    case incompatible(found: ProtocolVersion?)
}

enum HelperRefusal: String, Codable {
    case invalidRequest = "invalid-request"
    case unsupportedOperation = "unsupported-operation"
    case notPermitted = "not-permitted"
    case sessionRequired = "session-required"
}

struct HelperStatus: Codable, Equatable {
    let `protocol`: ProtocolVersion
    let build: HelperBuild
    let transport: TransportPhase
    /// Set only while the network hook has configured the tunnel.
    let tunnel: TunnelNetwork?
    let session: SessionStatus
    let network: NetworkCondition
    /// Evidence of the last Stop: how the transport ended and what the logout returned.
    let lastStop: StopEvidence?
    let hook: HookFailure?
}

struct HelperBuild: Codable, Equatable {
    let version: String
    let openConnect: String
}

/// The helper's phase. Replaces the strings "stopped", "stopping", "connecting", "connected", "recovering".
enum TransportPhase: Codable, Equatable {
    case stopped
    /// OpenConnect runs. The network hook has not configured the tunnel yet.
    case starting(TransportID)
    case connected(TransportID)
    /// OpenConnect's own reconnection after an interruption.
    case reconnecting(TransportID)
    /// Stop signal sent, within the 8 s grace before SIGKILL.
    case stopping(TransportID)
    /// The transport ended. The HTTPS logout of its session runs (15 s timeout).
    case loggingOut
}

/// One OpenConnect process, by its start time. Replaces the app's "interface: started_at" string.
struct TransportID: Codable, Hashable {
    let startedAt: Date
}

struct TunnelNetwork: Codable, Equatable {
    let interface: String
    let address: String
    let dns: [String]
    let routes: RouteScope          // .split, .full
}

enum SessionStatus: Codable, Equatable {
    case none
    /// The helper holds a cookie that has not reached its expiry.
    case held(SessionTimes)
    /// The cookie was rejected by KAIST or reached its expiry. The times stay for the renewal decision.
    case ended(SessionTimes)
}

struct SessionTimes: Codable, Equatable {
    let startedAt: Date
    let expiresAt: Date
}

/// Replaces "network_error" (a sentence), "network_failure" and "cleanup_pending".
enum NetworkCondition: Codable, Equatable {
    case clean
    case failed(NetworkFailure)
    case cleanupPending(NetworkFailure)
}

struct StopEvidence: Codable, Equatable {
    let transport: TransportStop?
    let logout: LogoutResult?
}
```

`LogoutResult`, `TransportStop` and `HookFailure` move from `IPC.swift` into this file unchanged, and lose
their hand-written `helperFields` and `init?(helperStatus:)`. `IPC.swift` keeps sockets and framing only, and
sends and receives `Codable` values.

On the wire, one status looks like this. The coding is written by hand, with snake_case keys and exact-key
validation on decode, so an unknown field in a request is refused as today.

```json
{"protocol": "2.0",
 "build": {"version": "0.4.0", "open_connect": "9.12"},
 "transport": {"phase": "connected", "started_at": "2026-12-08T05:22:05Z"},
 "tunnel": {"interface": "utun7", "address": "10.1.2.3", "dns": ["143.248.1.177"], "routes": "split"},
 "session": {"state": "held", "started_at": "2026-12-08T05:22:01Z", "expires_at": "2026-12-08T15:22:01Z"},
 "network": {"state": "clean"}}
```

### 10.2 Versions

- The app and the helper both carry `ProtocolVersion.helper`. A minor version adds optional fields only. A
  reader ignores unknown fields of its own major version, and a missing optional field of an older minor
  version reads as absent.
- Any other major version, or a reply without a version, decodes as `HelperReply.incompatible(found:)`. The
  sentence names both: "The system helper speaks protocol 1.0 and this app speaks 2.0. Run the installer to
  update both together."
- The worker protocol (app and `auth_worker.py`) carries no version, because both ship in the same bundle
  and the worker lives for one sign-in only.
- The command socket (`auto-kvpn` and the app) carries the same envelope with its own version, because a
  running app can be older than a just-installed `auto-kvpn` until the installer restarts it.
- Upgrade from 0.3.17: the installer calls the old helper's `--hand-over`, which uses the old protocol between
  two old binaries. The new helper reads the hand-over file, whose format is unchanged. During the seconds
  between the helper restart and the app restart, an old app sees protocol 2.0 and shows "incompatible",
  as today for any mismatch.

### 10.3 The helper's own state

Today `Helper` encodes its transport lifecycle in eight variables (`process`, `pendingTransportStop`,
`recordingLogoutTransportStop`, `loggingOut`, `logoutCookie`, `keptForSuccessor`, `phase`, `hookRejected`).
Proposed: one private enum, from which `TransportPhase` is derived. The network layer calls stay as they are.

```swift
/// The helper's transport and logout, as one value. `status()` derives `TransportPhase` from it.
private enum TransportState {
    case idle
    case running(Process, TransportID, configured: Bool, reconnecting: Bool)
    case stopping(Process, TransportID, StopRequest)
    case loggingOut(TransportStop?)
}

/// Why the transport is being stopped. Only `.logout` sends the HTTPS logout afterwards.
private struct StopRequest {
    let requestedAt: DispatchTime
    var graceSignalSent: Bool
    let purpose: StopPurpose        // .logout(cookie), .rebuild, .handOver, .setupHookFailed
}
```

## 11. One classification of problems

### 11.1 The type

Proposed, `macos/App/Problem.swift`. It is the only place that writes a user sentence about a problem.

```swift
/// Everything that stops, interrupts or holds the requested connection. Closed: a new cause is a new case,
/// and the compiler then lists every derivation to complete.
enum Problem: Equatable {
    // The path before sign-in (REC-5).
    case noNetwork
    case noAddress(service: String, savedOn: String?)
    case captivePortal(service: String)
    case noDNSServer(service: String, savedOn: String?, savedDNS: [String])
    case dnsNotAnswering(service: String, servers: [String])
    case internetUnreachable(service: String)
    case serverUnreachable
    case serverUnconfirmed

    // The account and the saved choice.
    case noAccount
    case keychain(KeychainProblem)
    case settingsUnreadable
    case choiceNotSaved(SavedChoice)       // .connect, .disconnect

    // The sign-in, from the worker's codes or the controller's deadlines.
    case signIn(SignInFailure)

    // The helper and the tunnel.
    case helperUnanswered
    case helperIncompatible(found: ProtocolVersion?)
    case helperRefused(HelperRefusal)
    case network(NetworkFailure)
    case transportEnded
    case kaistSilent
    case sessionInvalid
    case sessionExpiredBeforeStart
}

enum SignInFailure: Equatable {
    /// Retried automatically before the SMS request, paused after it.
    case serviceUnreachable(httpStatus: Int?)
    case accountRejected
    case codeTimedOut(unreadable: SMSReason?)
    case codeRejected
    case otherSessionNotReplaced
    case consentExpired
    case consentInterrupted
    case interruptedAfterSMS
    case certificateRejected
    case unsafeRedirect
    case pageChanged(GatewayStep)
    /// Only the Python exception type, never its text.
    case unexpected(errorType: String)
    case timedOut
    case endedWithoutSession
    case couldNotStart
}

enum SMSReason: String, Codable {
    case permission
    case noMessages = "no-messages"
    case noSender = "no-sender"
    case database
}

enum KeychainProblem: Equatable {
    case missing
    case denied(OSStatus)
    case unreadable
    case interactionPolicy(OSStatus)
}

extension Problem {
    var link: PathLink { … }
    var fix: Fix? { … }
    /// Whether Auto KVPN keeps trying (Waiting) or the person must act (Action required).
    var needsPerson: Bool { … }
    /// How long the problem lasts before a notification. Nil: never notify.
    var notifyAfter: TimeInterval? { … }
    var sentence: String { … }
    /// The stored Activity cause. A projection for the saved format, never decided elsewhere.
    var activityCause: ActivityCause { … }
    /// The stored renewal issue. A projection for the saved format, never decided elsewhere.
    var renewalIssue: RenewalIssue { … }
}
```

`Finding` is removed. `Fix` moves here. `PathReport.finding` becomes `PathReport.problem`.

### 11.2 Python sends codes only

`auth_worker.py` emits a kind, a reason and typed numbers, never a sentence. `kvpn_gateway.py` exceptions gain
a `reason` code. `kvpn_sms.py --check` returns its reason and the time of the last KVPN text.

```json
{"event": "error", "kind": "network", "reason": "http", "http_status": 503}
{"event": "error", "kind": "code", "reason": "permission"}
{"event": "error", "kind": "protocol", "reason": "login-form"}
{"event": "code", "automatic": false, "reason": "permission", "deadline": 1765171930.0}
{"event": "code-found", "arrived_at": 1765171810.0}
```

### 11.3 Today's four layers mapped onto `Problem`

| Python kind and reason | `Problem` | Stored `RenewalIssue` | Stored `ActivityCause` |
| --- | --- | --- | --- |
| `network` | `.signIn(.serviceUnreachable)` | `signInNetwork` | `signIn` |
| `account` | `.signIn(.accountRejected)` | `signInAccount` | `account` |
| `code` with reason | `.signIn(.codeTimedOut(reason))` | `signInCode(reason)` | `signIn` |
| `verification` | `.signIn(.codeRejected)` | `signInVerification` | `signIn` |
| `session` | `.signIn(.otherSessionNotReplaced)` | `signInSession` | `otherSession` |
| `replacement-expired` | `.signIn(.consentExpired)` | `confirmationExpired` | `otherSession` |
| `security` | `.signIn(.certificateRejected)` or `.signIn(.unsafeRedirect)` | `signInSecurity` | `signIn` |
| `protocol` | `.signIn(.pageChanged(step))` | `signInProtocol` | `signIn` |
| `unexpected` | `.signIn(.unexpected(type))` | `signInUnexpected` | `signIn` |
| (controller deadline) | `.signIn(.timedOut)` | `signInTimeout` | `signIn` |
| (helper reply) | `.helperUnanswered`, `.helperIncompatible`, `.helperRefused` | `helperUnavailable`, `helperIncompatible`, `tunnelStart` | `installation` |
| (helper network) | `.network(f)` | `networkConfiguration` | `tunnel` |
| (path) | `.noNetwork` … `.serverUnconfirmed` | `path(cause)` | `network`, `internet`, `portal`, `server` |
| (Keychain) | `.keychain(k)` | `credentialsUnavailable(status)` | `account` |
| (probe) | `.kaistSilent` | `kaistUnanswered` | `kaist` |

`RenewalIssue.SMSReason.ambiguous` stays readable for rows saved by 0.3.x. No new row produces it after
SGN-3.

## 12. How the requirements fall out

**SGN-3, the newest fresh code wins.** `kvpn_sms.fresh_code` returns the code of the newest matching row
instead of raising `ambiguous`. This is a local Python change. The design's part is that `ambiguous`
disappears from the closed `SMSReason` set, so the compiler lists every place that handled it.

**SGN-4, one SMS request at a time.** Only four transitions emit `startSignIn`: from `checkingPath`,
`readingPassword`, `needsKeychainPermission` and the renewal start. None of these is a sign-in phase. A
table test enumerates every sign-in step after `started` against every event other than the worker's own
messages, and asserts that no transition emits `startSignIn`. Save of the same account and Allow Keychain
Access only fill the credential region. Save of another account is disabled during an outstanding request,
by `Display.actions`.

**SGN-6, the deadline is shown.** The worker reports the deadline it enforces with each `code` event. It
lives in `CodeWait.deadline` and reaches the dialog through `Display.deadline`. When the measured validity
of a code is known (open question 3), only the worker's constant changes.

**RNW-1, renew at the natural end.** The only renewal at expiry begins from a status that says "stopped,
session ended" at or past the expiry. No timer and no early logout exist. Only `closingSession` and
`disconnecting` send `.stop`, and only Disconnect, an account change and Renew Session reach them.

**RNW-2, announced.** Renewing is a displayed state derived from `Requested.renewal`. The notification
follows from the display (9.3). A second notification needs a phase that shows Action required.

**RDY-1 to RDY-4, one readiness list.** Proposed, `macos/App/Readiness.swift`:

```swift
/// The one list of what Auto KVPN needs from this Mac and the iPhone (RDY-1). Setup shows every item. The
/// status panel shows its summary line (RDY-4). Both read this value, so they cannot disagree.
struct Readiness: Equatable {
    enum Item: CaseIterable {
        case helper
        case password
        case messagesAccess
        case kaistTexts
        case notifications
        case automaticSMS
    }

    enum State: Equatable {
        case checking
        case ready(String)
        case problem(String, fix: Fix?)
        case offByChoice
    }

    let items: [Item: State]

    /// "Ready", "1 problem: Notifications off" or "3 problems".
    var summary: String { … }
}
```

It is built from one check round: the machine's helper link and credential region, one `kvpn_sms.py --check`
and one notification-settings read. Setup no longer sends its own helper request. The KAIST-texts item
(RDY-2) shows the age of the last KVPN text, and fails only when `Machine.lastText` says a requested text
did not arrive while Messages was readable.

**STA-6, event ticks.** Every user action, sign-in start, renewal outcome and problem start is an event or a
transition already. `HistoryMark.marks(for: event, before:, after:)` derives the ticks after each transition,
and `Statistics` keeps them within its existing limit of 4,096 entries. Merging nearby ticks is a function of
the drawn width.

**STA-3 and PRG-3.** Controls and messages come only from `Display`, which is a function of the machine. One
table test per phase checks the sentence, the fix and the enabled controls.

**INS-4.** The Keychain sentence comes from `Problem.keychain(k)`. Proposed text for a denied silent read:
"Auto KVPN was reinstalled, so macOS needs your permission again to read the KAIST password. Choose Allow
Keychain Access, then Always Allow." The OSStatus stays in the renewal evidence, not in the sentence.

**CLI-2.** Proposed, `macos/App/StatusReport.swift`: the `status --json` report as one `Codable` type built
from `Display`, the helper link and `Statistics`. Its field set is then one declaration, and a test decodes
real output against it.

### 12.1 Where the open questions would land

| Question | Where an answer goes | Structure change |
| --- | --- | --- |
| 1. Replace its own session before expiry | A new `RenewalTrigger` and a `ClosingReason` | None |
| 2. KAIST asks to replace an ended session | Already `awaitingConsent` during a renewal | None |
| 3. Code validity | The worker's code deadline. Arrival and submission times as renewal milestones. | None |
| 4. KAIST's idle limit | `Asleep.since` gives the sleep length at wake. Saving it needs a new Activity entry kind. | Activity store change |
| 5. Which readiness items count | One property on `Readiness.Item` | None |
| 6. Renewing as a state | `Connection.renewing` (D1) | None |
| 7. Activity retention as a setting | Activity store constants | None |
| 8. Windows | Out of scope | — |

## 13. Lifecycle

| Stage | What happens | What the person sees | What survives |
| --- | --- | --- | --- |
| First run | `requested` only after Connect. Readiness lists what is missing. | Setup with the readiness list (RDY-3) | — |
| Launch with a working tunnel | `observing(.launch)`, then `verifying` and a silent password read | Connecting, then Connected | The helper's session |
| App crash | launchd restarts the app. Same as launch. | Brief Connecting | Tunnel, session |
| Helper crash | Unanswered polls, then `blocked(.helperUnanswered)`. launchd restarts the helper. A compatible status returns the machine to `observing`. | Action required after 30 s | Route ownership journal |
| Upgrade from 0.3.17 | Hand-over by the old helper, protocol 2.0 afterwards | Seconds of "incompatible" at most, then Connected | Session (PRG-10) |
| Interrupted upgrade, rollback | Old app and old helper return together | As 0.3.17 | Session if the hand-over completed |
| Sleep and wake | `asleep`, then `observing(.wake)`, or the held pause | Waiting while asleep | Pause after SMS, renewal record |
| Removal | Disconnect, then the uninstaller | Off | Account, Keychain item, Activity |

Rare and serious: a machine that never leaves a phase. Every phase that waits on the outside world holds
either a deadline or a helper request whose reply comes within 10 s, and the status poll runs in every
awake state. A table test checks that every phase has an exit by time or by poll.

## 14. File map

Decision D7 proposes folders per binary. The map is written with them. Without D7 the same files stay flat
in `macos/`.

### 14.1 Folders and the one source declaration

| Folder | Holds | Built into |
| --- | --- | --- |
| `macos/Shared/` | Code that the app, the helper and the command share: sockets, protocols, version, recovery policy, validation | all three |
| `macos/Helper/` | The root helper and its network layer, with its entry point | `AutoKVPNHelper` |
| `macos/App/` | The menu app: machine, runner, display, sign-in, path checks, statistics, Activity, views, with its entry point | `AutoKVPN` |
| `macos/Client/` | The `auto-kvpn` command | `auto-kvpn` |

`Package.swift` declares the test target's sources by folder and excludes only the three entry points and
the resources. `scripts/build.sh` builds each binary from its folders, and `scripts/test.sh` type-checks the
app from the same folder function. Adding a source file then edits no list. A `macos/README.md` names the
folders, because every root folder needs one and `macos/` has none today.

### 14.2 Added

| File | Responsibility | Lines (estimate) |
| --- | --- | --- |
| `macos/App/ConnectionState.swift` | `Machine`, `ConnectionState`, `Phase` and their data | 330 |
| `macos/App/ConnectionEvent.swift` | `Event`, `Effect`, `WorkID` | 150 |
| `macos/App/ConnectionMachine.swift` | `Machine.handle`: rules for every phase, off, disconnecting, observing, path, waiting, paused, blocked, asleep | 350 |
| `macos/App/SignInTransitions.swift` | Transitions of `readingPassword`, `signingIn`, `needsKeychainPermission` | 250 |
| `macos/App/TunnelTransitions.swift` | Transitions of `recovering`, `closingSession`, `startingTunnel`, `verifying`, `connected`, renewal start | 300 |
| `macos/App/Problem.swift` | The closed classification, its sentences, fixes and stored projections | 380 |
| `macos/App/ConnectionDisplay.swift` | `Connection`, `Display`, controls | 220 |
| `macos/App/StatusReport.swift` | The `status --json` format | 150 |
| `macos/App/Readiness.swift` | The readiness list | 200 |
| `macos/App/HistoryMarks.swift` | History ticks and their merging | 120 |
| `macos/Shared/HelperProtocol.swift` | App-helper requests, replies, status and version, with their coding | 380 (130 moved from `IPC.swift`) |
| `macos/README.md` | What each folder holds | 20 |

### 14.3 Edited

| File | Change |
| --- | --- |
| `macos/App/Controller.swift` | Rewritten as the runner (1,223 to about 330 lines) |
| `macos/Shared/IPC.swift` | Sockets and framing only, typed send and receive |
| `macos/Shared/Recovery.swift` | `NetworkFailure` sentences move to `Problem` |
| `macos/Helper/Helper.swift` | Typed requests, `TransportState`, `HelperStatus` |
| `macos/Helper/HelperMain.swift` | Typed hook, hand-over and check requests |
| `macos/Client/Client.swift` | Typed command request, prints `StatusReport` |
| `macos/App/Authentication.swift` | `WorkerMessage` decoding, `SignInWorker` protocol |
| `macos/App/Credentials.swift` | `KeychainProblem` instead of sentences |
| `macos/App/PathCheck.swift` | `problem` instead of `finding`. `Fix` and `Finding` leave. |
| `macos/App/ConnectionActivity.swift` | Mapping initializers removed. `ActivityChange` becomes `Equatable`. |
| `macos/App/Notifications.swift` | Reads `Display`. Renewal notice. |
| `macos/App/StatusCard.swift`, `StatusPopover.swift`, `MenuApp.swift` | Read `Display`, send events, Renewing symbol, code deadline, readiness line |
| `macos/App/SettingsWindow.swift`, `Setup.swift` | Readiness list, Save rule during an SMS request, automatic SMS setting (D9) |
| `macos/App/Statistics.swift`, `ConnectionHistory.swift` | History marks and ticks |
| `auth_worker.py`, `kvpn_gateway.py`, `kvpn_sms.py` | Codes only, code deadline, newest code, last text time |
| `Package.swift`, `scripts/build.sh`, `scripts/test.sh` | Folder-based sources |
| Tests (section 15) and docs (`architecture.md`, `recovery.md`, `development.md`, `usage.md`, requirements pages, `CHANGELOG.md`, `VERSION`) | Follow the change in the same step |

### 14.4 Moved and removed

Moved (D7): every file of `macos/` into one of the four folders, by the binary that uses it.

Removed: no file. Removed types: `Finding`, `RenewalContext`, `isHelperStatus`, `RenewalIssue.init(workerErrorKind:smsReason:)`,
`ActivityCause.init(Finding)`, `Fix.init(smsReason:)`, every Python user sentence.

## 15. Test plan

### 15.1 Shape

- `tests/ConnectionMachineTests.swift` (new): pure transitions. A test builds a machine, sends events and
  checks the next state and the effects. No fake, no timer, no callback.
- `tests/ControllerTests.swift` (rewritten): the runner against fakes, for scenarios that need the
  observation step, Activity and statistics together.
- `tests/HelperProtocolTests.swift` (new): coding round trips, refusal of protocol 1.0 by name, exact keys,
  and the real `Helper` answering an encoded request with a status that decodes as `HelperStatus`.
- `tests/DisplayTests.swift` (new): one row per phase for sentence, fix and controls (PRG-3, STA-3).
- `tests/ReadinessTests.swift` (new): RDY-1, RDY-2, RDY-4.

The helper fake returns `HelperStatus` values, the same type the helper encodes. A few runner tests drive
the real `Helper` in process, with `SimulatedKernel` and a stubbed OpenConnect launch, through the real JSON
coding. The fake is then tied to the helper by type and by a shared run.

### 15.2 ControllerTests scenarios

Of the 55 tests in `tests/ControllerTests.swift`:

- **Carried over one by one, rewritten against the new types (49).** Each keeps its condition and its
  expected result. Assertions on operation strings become assertions on effects. Assertions on message text
  become assertions on `Problem` cases, because the text has one owner and its own test.
- **Folded (1).** `kaistSilenceAfterAnsweringRebuildsTheTunnelOnce` is contained in
  `oneLostKAISTReplyChangesNothingAndTwoInARowRebuildTheTunnel`, whose answers `[14, nil, 12, nil, nil]`
  include its case.
- **Merged into one parameterized stale-event test (3).** `oldAuthenticationCannotConnectAfterStopAndASecondConnect`,
  `stopRejectsLateAuthenticationResultAndStaysStoppedOnNetworkChange` and
  `invalidatingTheAttemptCancelsItsReplacementConfirmation`.
- **Dropped as implementation-pinning (1).** `aPathCheckSlowerThanTheFreshnessLimitIsStillActedOn` pins the
  ten-second `pathArrived` window, which no longer exists. A report for the current check id is always
  acted on, and `connectWithoutNetworkWaitsWithoutRequestingACode` covers that.
- **Moved (1).** `helperRejectsCommandsAndUnprivilegedNetworkHooksWithoutEffects` tests the helper, so it
  moves to `HelperProtocolTests`.
- **One carried test changes its expectation.** `anAdoptedSessionChecksTheSavedPasswordAtOnceAndKeepsItsTunnel` asserts today
  that the message contains "-25293". INS-4 forbids that, so the test asserts the opposite and, under D2,
  that the state stays Connected with a readiness problem.

Other tests that build a `Controller` (`NativeTests`, `SetupTests`) move to the new fixture.

### 15.3 New tests per "Not yet" requirement

| Requirement | Test |
| --- | --- |
| SGN-3 | `test_newest_fresh_code_wins` replaces `test_two_fresh_codes_are_refused` in `tests/test_sms.py` |
| SGN-4 | Table test: every sign-in step after `started` × every non-worker event emits no `startSignIn`. Setup test: Save of the same account and Allow Keychain Access during a code wait start nothing. |
| SGN-6 | The worker's code deadline reaches `Display.deadline`. Python test: the `code` event carries its deadline. |
| RNW-2 | Expiry enters Renewing and gives one alert. A second alert only when the renewal needs action. |
| STA-1 | Renewing has its own symbol and keeps its meaning without color. |
| STA-6 | Tick placement, merging and the shown event. |
| RDY-1 | Every item has a state and a fix. Setup and the panel read the same `Readiness`. |
| RDY-2 | An old text is ready. A requested text that never came fails. |
| RDY-4 | The summary for zero, one and several problems. |
| INS-4 | The Keychain sentence names the reinstall and contains no error number. |
| REC-2 (Needs) | A resume refused after wake leads to exactly one sign-in. |
| CLI-2 (Needs) | The full `status --json` field set decodes as `StatusReport`. |

### 15.4 Live only

These depend on KAIST, macOS or hardware, and are checked by the live list of
[development.md](development.md): an unattended renewal at real expiry, with or without a replacement
question (RNW-1, PRG-2, open question 2), delivery of the Renewing notification, the newest of two real
texts, the measured validity of a code (open question 3), a sleep past KAIST's idle limit (REC-2), network
and dock moves (REC-1), and an upgrade from 0.3.17 over a working connection (PRG-10).

## 16. Risks, uncertainty and order of building

### 16.1 Risks

- **The runner piece is large.** The controller cannot run half on flags and half on the machine. The
  machine is therefore built and tested pure first, and the 49 carried scenarios and the stale-event test
  are the acceptance of the runner piece.
- **Counting regressions.** Recoveries and renewals are counted from the observation step (STA-7). The
  carried tests that save Activity and compare counts guard this.
- **Protocol 2.0 at upgrade.** An app and a helper of different majors refuse each other for a few seconds.
  The hand-over file does not depend on the protocol.
- **Timing constants.** The 10 s poll, the three unanswered polls, the 60 s and 10 s probes, the 300 s attempt
  and the 120 s code wait keep their values. Each moves to the state that uses it, with its reason.

### 16.2 Uncertain

- The research attributions in section 3 were not re-read.
- The Mermaid diagram was not render-checked.
- The 300 s attempt deadline has no recorded reason today. PRG-9 asks for one, and it should be found
  before the value moves into `SignIn`.
- Line estimates are from the size of today's code that each file replaces. They are not measured.
- Whether `SettingsWindow.swift` and `ActivityView.swift` can join the test target was not checked. Today
  they are excluded without a stated reason.
- KAIST's behavior at expiry, the code validity and the idle limit remain open questions 2 to 4.

### 16.3 Order

Each piece builds, passes `./scripts/test.sh` and is committed before the next.

1. **Folders and one source declaration (D7).** Moves only. Check: the build and the full test stage pass
   unchanged.
2. **Helper protocol 2.0 (D6).** `HelperProtocol.swift`, typed `Helper` and `IPC`, `TransportState`. The old
   controller reads `HelperStatus` fields in place of dictionary keys. Check: `HelperProtocolTests`,
   `NativeTests`, `SessionHandoffTests`, `ControllerTests`.
3. **One classification (D8).** `Problem.swift`, Python codes, stored projections. The old controller uses
   `Problem` in place of `Finding`. Check: Python tests, `ActivityTests` (stored rows equal before and after),
   `ControllerTests`.
4. **The machine.** State, events, effects, transitions and `ConnectionMachineTests`. Then the runner, and
   `ControllerTests` rewritten. Check: full Swift tests.
5. **Display.** `ConnectionDisplay.swift`, Renewing, notifications, `StatusReport`. Check: `DisplayTests`,
   `NotificationTests`, `PopoverTests`.
6. **Sign-in requirements.** SGN-3, SGN-4, SGN-6 in Python and the views.
7. **Readiness.** `Readiness.swift`, Setup, the panel line, the automatic SMS setting if D9 is agreed.
8. **History ticks.** STA-6.
9. **Documentation.** Fold this page into `architecture.md` and `recovery.md`, update the requirement rows,
   `CHANGELOG.md` and `VERSION`, then run the live list.

## 17. Decisions

The owner delegated every decision of this project to the agent on 8 Dec 2026 (see `AGENTS.md`). The agent
decided D1 to D10 on 8 Dec as follows.

| | Decision | Outcome |
| --- | --- | --- |
| D1 | `status --json` gains `"connection": "renewing"`, a `"format": "1.0"` field and a `"deadline"` for code and consent | Yes. Agents must tell renewal from failure, and a versioned report lets them refuse a future major change. The other five `connection` values stay. |
| D2 | A Keychain warning on a working tunnel shows Connected with a readiness problem, not Action required | Yes. The tunnel works, and RDY-1 already names the password item. |
| D3 | One code deadline | Changed from the draft. SGN-9 asks for one deadline for automatic reading and manual entry. The worker's separate 120 s code wait (`CODE_WAIT_SECONDS`) is removed, and a code is accepted until the attempt's end, which is shown. Reason for the 300 s attempt: long enough to notice the notification and type a code, and bounded so that a stuck sign-in cannot hold renewal. It is revisited once code validity is measured (index, facts to measure, item 3). A code KAIST rejects as expired is the `Problem` for a rejected code. |
| D4 | Save of another account during an outstanding SMS request is disabled, with "A sign-in is waiting for its SMS code. Save the new account after it finishes, or choose Disconnect first." | Yes. |
| D5 | A pause after an SMS request stays visible while the Mac is offline | Yes. |
| D6 | Helper protocol 2.0 as typed JSON with `"protocol": "2.0"`, and the helper's flags as one `TransportState` | Yes. |
| D7 | Source folders per binary, replacing the three source lists | Yes. |
| D8 | Python sends codes only | Yes. |
| D9 | An "Automatic SMS" setting, so the readiness item can be "Off by choice" | Yes, preferences format 2 to 2.1. |
| D10 | Activity keeps its stored types, produced by `Problem` | Yes. |

The window mode (STA-10 to STA-13) is built as piece 10 of section 16.3, after the display piece, because it
hosts the same status view in a window and its file `macos/App/AppPresence.swift` reads `Display`.
