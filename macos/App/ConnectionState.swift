// The connection controller's state: one value, `Machine`, that `Machine.handle` alone changes. A sign-in, a
// code prompt or a retry time exists only inside the state that uses it, so leaving that state drops it.
// No value here holds a password, a session cookie or an SMS code, so printing a machine cannot leak one.
import Foundation

/// Identity of one piece of asynchronous work. Issued once from `IDSource`, never reused in one run of the
/// app, so a reply that carries an older identity can never match the current state.
struct WorkID<Work>: Hashable, CustomStringConvertible {
    let value: UInt64

    var description: String { "#\(value)" }
}

/// The kinds of asynchronous work. Each `WorkID` names its kind, so a probe id cannot answer a path check.
enum HelperRequestWork {}
enum SignInWork {}
enum PathCheckWork {}
enum ProbeWork {}
enum PromptWork {}
enum ComparisonWork {}

/// Issues every `WorkID` and every Activity row identity. Deterministic for one seed, so transitions stay pure.
struct IDSource: Equatable {
    /// Random per run of the app, so Activity rows of two runs never share an identity.
    private let seed: UUID

    private(set) var issued: UInt64 = 0

    init(seed: UUID) { self.seed = seed }

    mutating func next<Work>() -> WorkID<Work> {
        issued += 1
        return WorkID(value: issued)
    }

    /// An Activity row identity: the seed's first eight bytes and a counter in the last eight.
    mutating func nextRow() -> UUID {
        issued += 1
        var bytes = seed.uuid
        withUnsafeMutableBytes(of: &bytes) { raw in
            withUnsafeBytes(of: issued.bigEndian) { counter in
                for index in 0..<8 { raw[8 + index] = counter[index] }
            }
        }
        return UUID(uuid: bytes)
    }
}

/// The saved KAIST account. The password lives in the runner's memory, never here.
struct Account: Equatable {
    var username: String
    var realm: String
}

/// Everything the controller knows. `Machine.handle` is its only writer.
struct Machine: Equatable {
    /// What the connection is doing. Exactly one case at a time.
    var connection: ConnectionState

    /// Facts about the root helper. Every reply updates them, whatever the connection state.
    var helper = HelperLink()

    /// What macOS reports about power and the physical network.
    var environment = Environment()

    var account: Account

    /// How a sign-in's code arrives, as saved in Setup. A sign-in takes it when it starts (`SignIn.delivery`).
    var codeDelivery: CodeDelivery

    /// The route comparison the person asked for. Kept across phase changes so that two never overlap.
    var comparison: Comparison?

    /// What the last comparison request led to, for the panel's note.
    var comparisonNotice: ComparisonNotice?

    /// What the last automatic code wait showed about KVPN texts reaching this Mac, for the readiness list
    ///. Kept across requests, because forwarding stays broken after Disconnect. Nil until a wait ends.
    var requestedText: RequestedText?

    /// The app version and commit, kept in each renewal's evidence.
    let build: String

    var ids: IDSource

    /// At launch the first helper status decides, as for Connect. A saved Connect starts observing, any other
    /// saved choice waits for the helper to confirm that nothing runs.
    init(requested: Bool, account: Account, codeDelivery: CodeDelivery = .automaticSMS, settingsProblem: Problem? = nil,
         build: String, at now: Date, seed: UUID = UUID()) {
        connection = requested
            ? .requested(Requested(phase: .observing))
            : .disconnecting(Disconnecting(stop: nil, choiceProblem: settingsProblem))
        self.account = account
        self.codeDelivery = codeDelivery
        self.build = build
        ids = IDSource(seed: seed)
        helper.nextPollAt = now
    }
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

    /// Why Off will need the person: the saved choice still says Connect, or the settings file is unreadable.
    var choiceProblem: Problem?

    /// The helper refused the last stop request, so the stop is not confirmed.
    var refused: HelperRefusal?
}

struct Requested: Equatable {
    var phase: Phase

    /// The renewal in progress, from its start until the new tunnel answers KAIST or the request ends. It
    /// survives pauses, sleep and recovery, so one Activity row records the whole renewal.
    var renewal: RenewalRecord?

    /// Whether this request's password is in memory. Independent of the phase.
    var credential = Credential.notRead

    /// Delays after automatic failures: 2, 5, 10, 20, then 30 s. Reset by a network change and by Connected.
    var backoff = RecoveryPolicy()

    /// KAIST's reply to the code request of the current or last failed sign-in, which the runner saves with the
    /// Activity row of the problem. Cleared when a sign-in starts and when KAIST returns a session.
    var codeRequest: CodeRequestReply?

    /// The person chose Send Code by Email, so the next sign-in asks KAIST for an email, this once. The sign-in
    /// that starts takes it, and a working tunnel ends it, so it never reaches a later renewal.
    var emailOnce = false

    init(phase: Phase) { self.phase = phase }
}

enum Credential: Equatable {
    case notRead

    /// The password is in the runner's memory, until Disconnect, an account change or an account rejection.
    case held

    /// A silent read failed. Only Save or Allow Keychain Access may show a Keychain dialog.
    case unavailable(KeychainProblem)
}

struct RenewalRecord: Equatable {
    /// The Activity row of this renewal.
    let row: UUID
    let startedAt: Date
    var evidence: RenewalEvidence

    /// Set the first time the renewal needs the person. It then counts as renewed after action.
    var neededAction = false

    var trigger: RenewalTrigger { evidence.trigger }
}

/// The phases of a requested connection.
enum Phase: Equatable {
    /// Waiting for a helper status before deciding: after launch, Connect, wake, or a helper that answers again.
    /// Any status reply decides, whichever request it answers.
    case observing

    /// Checking network, internet and KVPN server before a sign-in or a resume.
    case checkingPath(PathCheck)

    /// Reading the password from Keychain without a dialog, before the step that needs it.
    case readingPassword(PasswordRead)

    /// Rebuilding the transport with the held session.
    case recovering(Recovery)

    /// Stopping the transport, removing routes and DNS and logging out before a new sign-in: a requested
    /// renewal or an account change.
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

    /// Automatic sign-in is paused until Retry Now, to avoid sending more texts.
    case paused(Pause)

    /// A sign-in or renewal needs the password, and Keychain refused a silent read.
    case needsKeychainPermission(KeychainWait)

    /// Only the person can fix the cause, or the fix is observed from outside, such as a reinstall.
    case blocked(Blocked)

    /// The Mac sleeps. Nothing runs.
    case asleep(Asleep)
}

struct PathCheck: Equatable {
    let id: WorkID<PathCheckWork>

    /// The problem being rechecked. The display keeps it during the recheck instead of flashing Connecting.
    let rechecking: Problem?
}

struct PasswordRead: Equatable {
    let then: AfterPassword

    /// The working tunnel a requested renewal keeps if the read fails, because credentials are checked first.
    let keeping: Connected?
}

/// What follows once the password is in memory.
enum AfterPassword: Equatable {
    case signIn

    /// A requested renewal stops the working session next.
    case closeForRenewal
}

struct Recovery: Equatable {
    let cause: RecoveryCause

    /// The resume request awaiting its reply. Nil when the helper is already rebuilding by itself.
    var request: WorkID<HelperRequestWork>?

    let since: Date

    /// When to check the path and resume again, after the transport ended without a tunnel: the current backoff delay
    /// after it ended.
    var retryAt: Date?
}

enum RecoveryCause: Equatable {
    case networkChanged
    case kaistSilent
    /// OpenConnect reconnects by itself after an interruption.
    case transportInterrupted
    /// OpenConnect runs, and the network hook has not configured the tunnel yet.
    case transportStarting
    /// The helper holds a session, and no transport runs.
    case heldSession
}

struct Closing: Equatable {
    let reason: ClosingReason
    var stop: WorkID<HelperRequestWork>?
}

enum ClosingReason: Equatable {
    case requestedRenewal, accountChanged
}

/// One sign-in, from worker start to an accepted session.
struct SignIn: Equatable {
    /// The whole attempt's length: long enough to notice the notification and type a code, and bounded so a
    /// stuck sign-in cannot hold a renewal. The worker accepts a code until the same end.
    static let attemptLength: TimeInterval = 300

    /// Seconds after the SMS request by which Messages has normally supplied the code. Observed automatic
    /// arrivals took about 7 s. After this the person is asked to type the code if it is on the iPhone, while
    /// automatic reading continues until the attempt's end.
    static let textExpected: TimeInterval = 20

    let id: WorkID<SignInWork>
    let startedAt: Date

    /// How this sign-in's code arrives: the saved delivery, or the email code after Send Code by Email.
    let delivery: CodeDelivery

    /// The whole attempt's end, which the worker also enforces.
    let deadline: Date

    var step: SignInStep

    /// Whether the worker has announced its SMS request. From then on every failure pauses, and no
    /// control may start another sign-in.
    var smsRequested: Bool {
        if case .started = step { return false }
        return true
    }
}

enum SignInStep: Equatable {
    /// The worker signs in. No code is requested yet, so a network failure is retried automatically.
    case started

    /// The worker announced the code request, for a text or an email.
    case requestingSMS(at: Date)

    /// The code was requested. It comes from Messages or from the person.
    case awaitingCode(CodeWait)

    /// KAIST verified the code and reports another active session.
    case awaitingConsent(Consent)

    /// A typed code or the consent was sent. Waiting for the session.
    case finishing(after: Finishing)
}

/// What a finishing sign-in sent.
enum Finishing: Equatable {
    /// A code, read from Messages or typed while the KVPN text was not yet due.
    case code
    /// A code the person typed after the KVPN text was due and had not reached this Mac, while Messages was read.
    /// KAIST accepting it shows that the text reached the iPhone and not this Mac.
    case lateTextTyped
    case consent
}

struct CodeWait: Equatable {
    /// When the worker stops accepting a code, as the worker reports it: the attempt's end.
    /// Automatic reading and manual entry share it.
    let deadline: Date

    /// The prompt a typed code answers. A code can be typed during the whole wait, also while Messages is
    /// read, and the prompt ties the dialog to this wait.
    let prompt: WorkID<PromptWork>

    /// When the KVPN text should have reached this Mac: the SMS request plus `SignIn.textExpected`.
    let textDueAt: Date

    var entry: CodeEntry
}

enum CodeEntry: Equatable {
    /// Read from Messages. `late` once the text has not arrived by `CodeWait.textDueAt`: the person is then
    /// asked to type the code, while reading continues.
    case automatic(late: Bool)

    /// Only a typed code can finish the wait. The reason says why Messages cannot supply the code, and is nil
    /// when the delivery is a typed one.
    case manual(unreadable: SMSReason?)
}

struct Consent: Equatable {
    /// The earlier of the worker's consent deadline and the attempt deadline.
    let deadline: Date
}

struct TunnelStart: Equatable {
    /// The start request awaiting its reply. Nil after the reply, when statuses decide.
    var request: WorkID<HelperRequestWork>?
}

struct Verifying: Equatable {
    let tunnel: TransportID
    let network: TunnelNetwork
    var probe: KAISTProbe
}

struct Connected: Equatable {
    let tunnel: TransportID
    let network: TunnelNetwork
    let since: Date
    var probe: KAISTProbe
}

/// The check of KAIST's DNS through the tunnel, with one sample of the internet path beside it.
struct KAISTProbe: Equatable {
    /// One minute between checks while KAIST answers.
    static let interval: TimeInterval = 60

    /// One unanswered check can be a single lost reply, so it is repeated after ten seconds.
    static let recheck: TimeInterval = 10

    var inFlight: WorkID<ProbeWork>?

    /// The internet sample of the same round, for live statistics.
    var sample: WorkID<PathCheckWork>?

    /// When the next check is due. Nil while one is in flight.
    var nextAt: Date?

    /// One unanswered check changes nothing visible. The second in a row leaves the phase.
    var missedOnce = false

    /// The DNS server that answered the last check. The next check and a route comparison ask it first
    /// (`KAISTQuestion`).
    var answeredBy: String?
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

/// The root helper, as its replies describe it.
struct HelperLink: Equatable {
    /// Ten seconds between status polls while awake.
    static let pollInterval: TimeInterval = 10

    /// A loaded Mac can delay one reply, so the helper counts as unanswered only after three in a row (30 s).
    static let unansweredLimit = 3

    /// The last status the helper sent. Nil until the first reply.
    var status: HelperStatus?

    /// Whether the helper speaks this app's major protocol version, from its last versioned reply.
    var compatibility = Compatibility.unknown

    /// Requests in a row without a reply in time.
    var unanswered = 0

    /// When the next status poll is due. Nil while asleep and while a poll is in flight.
    var nextPollAt: Date?

    var poll: WorkID<HelperRequestWork>?

    /// What stops the helper from being used, as far as its replies show.
    var problem: Problem? {
        if case .incompatible(let found) = compatibility { return .helperIncompatible(found: found) }
        if unanswered >= Self.unansweredLimit || (unanswered > 0 && status == nil) { return .helperUnanswered }
        return nil
    }
}

enum Compatibility: Equatable {
    case unknown, compatible
    /// Another major version, or a reply without one (nil).
    case incompatible(found: FormatVersion?)
}

struct Environment: Equatable {
    var network = NetworkPresence.unknown
    var lastPath: PathReport?
    var awake = true
}

enum NetworkPresence: Equatable {
    case unknown, offline, online
}

/// The route comparison in flight, for the tunnel it measures.
struct Comparison: Equatable {
    let id: WorkID<ComparisonWork>
    let tunnel: TransportID

    /// When that tunnel was verified. A rebuilt tunnel is verified again, even with the same transport.
    let connectedSince: Date
    let destination: String
}

/// Whether the text of an SMS request reached this Mac while Messages was read for it.
enum RequestedText: Equatable {
    /// Messages supplied the requested code at this time.
    case arrived(Date)

    /// Messages was read, and the requested text had not arrived when the sign-in's deadline passed.
    case missing(since: Date)

    /// KAIST accepted a code the person typed after the text was due, while Messages was read and had not supplied
    /// it: the text reached the iPhone, and not this Mac.
    case typedInstead(since: Date)
}

/// What a comparison request led to, when no comparison was recorded, and when. The panel shows it as feedback
/// (`Feedback`).
struct ComparisonNotice: Equatable {
    enum Kind: Equatable {
        case notConnected
        case connectionChanged
    }

    let kind: Kind
    let since: Date
}
