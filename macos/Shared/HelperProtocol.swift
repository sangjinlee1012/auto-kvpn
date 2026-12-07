// The app-helper protocol: typed requests, replies and status, with their JSON coding. The helper builds
// these values, the app decodes them and the test fakes return them, so a renamed field breaks all three at
// compile time instead of at run time.
import Foundation

/// The version of the app-helper protocol. A reader accepts its own major version with any minor version,
/// and refuses another major version by name (INS-2). A minor version adds optional fields only.
struct ProtocolVersion: Codable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int

    /// The version this build of the app, the helper and the command speak.
    static let helper = ProtocolVersion(major: 2, minor: 0)

    init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    var description: String { "\(major).\(minor)" }

    /// Whether a reader of this version understands a message of `other`.
    func reads(_ other: ProtocolVersion) -> Bool { other.major == major }

    /// Encodes as the string "2.0". Decodes "2.0", and decodes a bare integer, which only a 0.3 helper sends,
    /// as that major version, so 0.3's protocol 1 is refused as "1.0".
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let major = try? container.decode(Int.self) {
            self.init(major: major, minor: 0)
            return
        }
        let text = try container.decode(String.self)
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let major = Int(parts[0]), let minor = Int(parts[1]), major >= 0, minor >= 0 else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "A protocol version is major.minor.")
        }
        self.init(major: major, minor: minor)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// One request to the root helper. Each case is a fixed operation. None can name a program, a route or a
/// server (PRG-6).
enum HelperRequest: Equatable {
    case status
    case start(SessionGrant)
    /// Rebuild the transport with the session the helper holds.
    case resume
    /// End the session: close the transport, remove routes and DNS, then log out.
    case stop
    /// The installer only (peer is root): keep the session for the next helper.
    case handOver
    /// OpenConnect's network hook only (peer is root, and VPNPID is the managed process).
    case networkHook(HookValues)
}

/// The environment OpenConnect passes to its network script, filtered to the keys the helper reads.
typealias HookValues = [String: String]

/// A session from the sign-in. Valid by construction: a bounded cookie and KAIST's lifetime limit.
struct SessionGrant: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let cookie: String
    /// Seconds left of the session, 1 to 36 000 (KAIST's ten hours).
    let lifetime: TimeInterval

    init?(cookie: String, lifetime: TimeInterval) {
        guard validCookie(cookie), lifetime.isFinite, (1...36_000).contains(lifetime) else { return nil }
        self.cookie = cookie
        self.lifetime = lifetime
    }

    // The cookie is a secret, so a printed grant never shows it (PRG-5).
    var description: String { "SessionGrant(cookie: <redacted>, lifetime: \(lifetime))" }
    var debugDescription: String { description }
}

/// The helper's reply as the app reads it.
enum HelperReply: Equatable {
    case status(HelperStatus)
    /// The helper refused the request, with a fixed code.
    case refused(HelperRefusal)
    /// No reply within the request's timeout, or no helper listening.
    case unanswered
    /// Another major version, or a reply without one.
    case incompatible(found: ProtocolVersion?)

    var status: HelperStatus? {
        if case .status(let value) = self { return value }
        return nil
    }
}

/// What the helper answers: its status, or a refusal.
typealias HelperAnswer = Result<HelperStatus, HelperRefusal>

/// Why the helper refused a request. Fixed codes, never free text.
enum HelperRefusal: String, Codable, Error {
    /// The request was malformed: unknown or missing fields, or values out of range.
    case invalidRequest = "invalid-request"
    case unsupportedOperation = "unsupported-operation"
    /// The peer may not ask for this: a hand-over or a network hook from anyone but root and the managed process.
    case notPermitted = "not-permitted"
    /// Start or resume without a session that has not expired. A new sign-in is needed.
    case sessionRequired = "session-required"
    /// The helper accepted the request but could not complete it: a network hook that failed, a hand-over
    /// file that could not be written, or transport diagnostics that could not be prepared.
    case operationFailed = "operation-failed"
}

struct HelperStatus: Codable, Equatable {
    var `protocol`: ProtocolVersion
    var build: HelperBuild
    var transport: TransportPhase
    /// Set only while the network hook has configured the tunnel.
    var tunnel: TunnelNetwork?
    var session: SessionStatus
    var network: NetworkCondition
    /// Evidence of the last Stop: how the transport ended and what the logout returned.
    var lastStop: StopEvidence?
    /// The last network-script failure OpenConnect reported for the current or last transport.
    var hook: HookFailure?

    enum CodingKeys: String, CodingKey {
        case `protocol`, build, transport, tunnel, session, network, hook
        case lastStop = "last_stop"
    }
}

struct HelperBuild: Codable, Equatable {
    var version: String
    var openConnect: String

    enum CodingKeys: String, CodingKey {
        case version
        case openConnect = "open_connect"
    }
}

/// One OpenConnect process, by its start time.
struct TransportID: Codable, Hashable {
    let startedAt: Date
}

/// The helper's transport phase.
enum TransportPhase: Codable, Equatable {
    case stopped
    /// OpenConnect runs. The network hook has not configured the tunnel yet.
    case starting(TransportID)
    case connected(TransportID)
    /// OpenConnect's own reconnection after an interruption.
    case reconnecting(TransportID)
    /// Stop signal sent, within the 8 s grace before SIGKILL.
    case stopping(TransportID)
    /// The transport ended for a Stop. The HTTPS logout of its session waits for route cleanup, then runs
    /// (15 s timeout).
    case loggingOut

    /// The OpenConnect process, while one runs.
    var id: TransportID? {
        switch self {
        case .starting(let id), .connected(let id), .reconnecting(let id), .stopping(let id): return id
        case .stopped, .loggingOut: return nil
        }
    }

    private enum Name: String, Codable {
        case stopped, starting, connected, reconnecting, stopping
        case loggingOut = "logging-out"
    }

    private enum CodingKeys: String, CodingKey {
        case phase
        case startedAt = "started_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(Name.self, forKey: .phase)
        func id() throws -> TransportID { TransportID(startedAt: try container.decode(Date.self, forKey: .startedAt)) }
        switch name {
        case .stopped: self = .stopped
        case .starting: self = .starting(try id())
        case .connected: self = .connected(try id())
        case .reconnecting: self = .reconnecting(try id())
        case .stopping: self = .stopping(try id())
        case .loggingOut: self = .loggingOut
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let name: Name
        switch self {
        case .stopped: name = .stopped
        case .starting: name = .starting
        case .connected: name = .connected
        case .reconnecting: name = .reconnecting
        case .stopping: name = .stopping
        case .loggingOut: name = .loggingOut
        }
        try container.encode(name, forKey: .phase)
        try container.encodeIfPresent(id?.startedAt, forKey: .startedAt)
    }
}

/// The tunnel's network as the network hook configured it.
struct TunnelNetwork: Codable, Equatable {
    var interface: String
    var address: String
    var dns: [String]
    var routes: RouteScope
}

enum RouteScope: String, Codable {
    /// KAIST's networks only.
    case split
    /// All IPv4 traffic.
    case full
}

enum SessionStatus: Codable, Equatable {
    case none
    /// The helper holds a cookie that has not reached its expiry.
    case held(SessionTimes)
    /// The cookie was rejected by KAIST or reached its expiry. The times stay for the renewal decision.
    case ended(SessionTimes)

    var times: SessionTimes? {
        switch self {
        case .none: return nil
        case .held(let times), .ended(let times): return times
        }
    }

    private enum State: String, Codable { case none, held, ended }

    private enum CodingKeys: String, CodingKey {
        case state
        case startedAt = "started_at"
        case expiresAt = "expires_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func times() throws -> SessionTimes {
            SessionTimes(startedAt: try container.decode(Date.self, forKey: .startedAt),
                         expiresAt: try container.decode(Date.self, forKey: .expiresAt))
        }
        switch try container.decode(State.self, forKey: .state) {
        case .none: self = .none
        case .held: self = .held(try times())
        case .ended: self = .ended(try times())
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none: try container.encode(State.none, forKey: .state)
        case .held: try container.encode(State.held, forKey: .state)
        case .ended: try container.encode(State.ended, forKey: .state)
        }
        try container.encodeIfPresent(times?.startedAt, forKey: .startedAt)
        try container.encodeIfPresent(times?.expiresAt, forKey: .expiresAt)
    }
}

struct SessionTimes: Codable, Equatable {
    let startedAt: Date
    let expiresAt: Date
}

/// The helper's network configuration: clean, failed, or failed with routes or DNS still to remove.
enum NetworkCondition: Codable, Equatable {
    case clean
    case failed(NetworkFailure)
    /// Cleanup could not finish. The helper retries a transient failure on its own.
    case cleanupPending(NetworkFailure)

    var failure: NetworkFailure? {
        switch self {
        case .clean: return nil
        case .failed(let failure), .cleanupPending(let failure): return failure
        }
    }

    private enum State: String, Codable {
        case clean, failed
        case cleanupPending = "cleanup-pending"
    }

    private enum CodingKeys: String, CodingKey { case state, failure }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A failure this build does not know is kept as an explicit unknown, which is never retried.
        func failure() throws -> NetworkFailure {
            NetworkFailure(rawValue: try container.decode(String.self, forKey: .failure)) ?? .unclassified
        }
        switch try container.decode(State.self, forKey: .state) {
        case .clean: self = .clean
        case .failed: self = .failed(try failure())
        case .cleanupPending: self = .cleanupPending(try failure())
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .clean: try container.encode(State.clean, forKey: .state)
        case .failed: try container.encode(State.failed, forKey: .state)
        case .cleanupPending: try container.encode(State.cleanupPending, forKey: .state)
        }
        try container.encodeIfPresent(failure?.rawValue, forKey: .failure)
    }
}

struct StopEvidence: Codable, Equatable {
    let transport: TransportStop?
    let logout: LogoutResult?
}

/// Fixed helper outcomes. A successful request is not proof that KAIST released the session slot.
enum LogoutOutcome: String, Codable {
    case succeeded
    case failed
    case forced
    case unconfirmed
    case timedOut
    case rejected
    case dnsFailed
    case connectionFailed
    case certificateRejected

    var title: String {
        switch self {
        case .succeeded: return "Logout request accepted"
        case .failed: return "Logout request failed"
        case .forced: return "Tunnel had to be stopped forcibly"
        case .unconfirmed: return "Logout result unavailable"
        case .timedOut: return "Logout request timed out"
        case .rejected: return "Logout response rejected"
        case .dnsFailed: return "Logout server name could not be resolved"
        case .connectionFailed: return "Logout connection failed"
        case .certificateRejected: return "Logout TLS verification failed"
        }
    }
}

/// A fixed outcome and, when observed, an HTTP status or Foundation URL error code.
struct LogoutResult: Equatable, Codable {
    enum Code: Equatable, Codable {
        case http(Int)
        case url(Int)

        var title: String {
            switch self {
            case .http(let code): return "HTTP \(code)"
            case .url(let code): return "URL error \(code)"
            }
        }
    }

    let outcome: LogoutOutcome
    let code: Code?

    init(_ outcome: LogoutOutcome, code: Code? = nil) {
        self.outcome = outcome
        self.code = code
    }

    var title: String {
        guard let code else { return outcome.title }
        return "\(outcome.title) (\(code.title))"
    }

    private enum CodingKeys: String, CodingKey {
        case outcome
        case httpStatus = "http_status"
        case urlError = "url_error"
    }

    /// A code outside HTTP's range or a URL error that is not an Int32 is dropped, keeping the outcome.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let http = try container.decodeIfPresent(Int.self, forKey: .httpStatus)
        let url = try container.decodeIfPresent(Int.self, forKey: .urlError)
        let code: Code?
        switch (http, url) {
        case (let http?, nil) where (100...599).contains(http): code = .http(http)
        case (nil, let url?) where Int32(exactly: url) != nil: code = .url(url)
        default: code = nil
        }
        self.init(try container.decode(LogoutOutcome.self, forKey: .outcome), code: code)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(outcome, forKey: .outcome)
        switch code {
        case .http(let status): try container.encode(status, forKey: .httpStatus)
        case .url(let error): try container.encode(error, forKey: .urlError)
        case nil: break
        }
    }
}

/// Sanitized network-script evidence. Stage describes what was happening, not a guessed cause.
struct HookFailure: Equatable, Codable {
    enum Stage: String, Codable { case setup, disconnect }
    enum Kind: String, Codable { case launch, exit, signal }
    let stage: Stage
    let kind: Kind
    /// errno for a recognized launch failure, otherwise the script's exit status or signal.
    let status: Int32?

    var title: String {
        let detail = status.map { kind == .launch ? " (errno \($0))" : " (\($0))" } ?? ""
        return "Network hook \(stage.rawValue): \(kind.rawValue) failure\(detail)"
    }

    /// OpenConnect prints strerror under LC_ALL=C. Retain only recognized OS codes, never raw text.
    static func launchError(in line: String) -> Int32? {
        let codes: [Int32] = [E2BIG, EACCES, EAGAIN, EBADF, EFAULT, EINTR, EINVAL, EIO, ELOOP,
                              EMFILE, ENAMETOOLONG, ENFILE, ENOENT, ENOEXEC, ENOMEM, ENOTDIR, EPERM]
        return codes.first { line.hasSuffix(": " + String(cString: strerror($0)).lowercased()) }
    }

    init(stage: Stage, kind: Kind, status: Int32? = nil) {
        self.stage = stage
        self.kind = kind
        self.status = status
    }
}

/// The helper's observed transport termination, independent of the subsequent HTTPS logout. Its coding is
/// also the stored format of renewal evidence in Activity, so its keys do not change with the protocol.
struct TransportStop: Equatable, Codable {
    enum Termination: String, Codable {
        case exit
        case signal
    }

    let seconds: TimeInterval
    let graceSignalSent: Bool
    let termination: Termination
    let status: Int32
    let hookFailure: HookFailure?

    init(seconds: TimeInterval, graceSignalSent: Bool, termination: Termination, status: Int32, hookFailure: HookFailure? = nil) {
        self.seconds = seconds
        self.graceSignalSent = graceSignalSent
        self.termination = termination
        self.status = status
        self.hookFailure = hookFailure
    }
}

// MARK: Coding

extension HelperRequest: Codable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ value: String) { stringValue = value }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private enum Operation: String {
        case status, start, resume, stop
        case handOver = "handover"
        case networkHook = "network"
    }

    /// Exact keys: a request with an unknown or missing field is refused, so no field is silently ignored by
    /// the privileged side. Errors are `HelperRefusal` values.
    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Key.self),
              let name = try? container.decode(String.self, forKey: Key("operation")) else { throw HelperRefusal.invalidRequest }
        guard let operation = Operation(rawValue: name) else { throw HelperRefusal.unsupportedOperation }
        let keys = Set(container.allKeys.map(\.stringValue))
        func expect(_ fields: Set<String>) throws {
            guard keys == fields.union(["operation"]) else { throw HelperRefusal.invalidRequest }
        }
        switch operation {
        case .status: try expect([]); self = .status
        case .resume: try expect([]); self = .resume
        case .stop: try expect([]); self = .stop
        case .handOver: try expect([]); self = .handOver
        case .start:
            try expect(["cookie", "lifetime"])
            guard let cookie = try? container.decode(String.self, forKey: Key("cookie")),
                  let lifetime = try? container.decode(Double.self, forKey: Key("lifetime")),
                  let grant = SessionGrant(cookie: cookie, lifetime: lifetime) else { throw HelperRefusal.invalidRequest }
            self = .start(grant)
        case .networkHook:
            try expect(["values"])
            guard let values = try? container.decode(HookValues.self, forKey: Key("values")) else { throw HelperRefusal.invalidRequest }
            self = .networkHook(values)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        let operation: Operation
        switch self {
        case .status: operation = .status
        case .resume: operation = .resume
        case .stop: operation = .stop
        case .handOver: operation = .handOver
        case .start(let grant):
            operation = .start
            try container.encode(grant.cookie, forKey: Key("cookie"))
            try container.encode(grant.lifetime, forKey: Key("lifetime"))
        case .networkHook(let values):
            operation = .networkHook
            try container.encode(values, forKey: Key("values"))
        }
        try container.encode(operation.rawValue, forKey: Key("operation"))
    }
}

/// The JSON coding of helper messages. Dates are ISO 8601 in UTC with milliseconds.
enum HelperWire {
    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter
    }
    private static let precise = formatter(fractional: true)
    private static let whole = formatter(fractional: false)

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(precise.string(from: date))
        }
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = precise.date(from: text) ?? whole.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Dates are ISO 8601.")
            }
            return date
        }
        return decoder
    }()

    /// The envelope every reply carries: the version, and a refusal code when the request was refused.
    private struct Envelope: Codable {
        let `protocol`: ProtocolVersion?
        let refused: String?
    }

    private struct Refusal: Encodable {
        let `protocol`: ProtocolVersion
        let refused: HelperRefusal
    }

    static func encode(_ request: HelperRequest) throws -> Data { try encoder.encode(request) }

    /// The helper's request decoding. Every failure is a refusal code.
    static func decodeRequest(_ data: Data) -> Result<HelperRequest, HelperRefusal> {
        do { return .success(try decoder.decode(HelperRequest.self, from: data)) }
        catch { return .failure(error as? HelperRefusal ?? .invalidRequest) }
    }

    static func encode(_ answer: HelperAnswer) throws -> Data {
        switch answer {
        case .success(let status): return try encoder.encode(status)
        case .failure(let refusal): return try encoder.encode(Refusal(protocol: .helper, refused: refusal))
        }
    }

    /// The app's reading of a reply. Another major version, or a reply without one, is incompatible. Unknown
    /// fields of this major version are ignored. A refusal code this build does not know is a change of major
    /// version, so it reads as incompatible too.
    static func decodeReply(_ data: Data) -> HelperReply {
        guard let envelope = try? decoder.decode(Envelope.self, from: data), let version = envelope.protocol else {
            return .incompatible(found: nil)
        }
        guard ProtocolVersion.helper.reads(version) else { return .incompatible(found: version) }
        if let refused = envelope.refused {
            return HelperRefusal(rawValue: refused).map(HelperReply.refused) ?? .incompatible(found: version)
        }
        guard let status = try? decoder.decode(HelperStatus.self, from: data) else { return .incompatible(found: version) }
        return .status(status)
    }
}

/// Ask the installed helper and wait at most `timeout` seconds. A helper that is not listening, or does not
/// answer in time, reads as unanswered.
func askHelper(_ request: HelperRequest, timeout: TimeInterval = 10) -> HelperReply {
    guard let line = try? HelperWire.encode(request),
          let answer = try? exchange(helperSocket, line, timeout: timeout) else { return .unanswered }
    return HelperWire.decodeReply(answer)
}
