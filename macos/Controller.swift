// Single owner of connection intent, renewal and recovery in the logged-in user session.
import AppKit
import Network
import SystemConfiguration

/// What the person can do about the current state. The menu, notifications and
/// `auto-kvpn status --json` all name it, so each place offers the same fix.
enum UserAction: String {
    case fullDiskAccess = "full-disk-access"
    case messages = "messages"
    case account = "account"

    /// The sign-in worker's reason that Messages could not be read (see kvpn_sms.SMSError).
    init?(smsReason: String?) {
        switch smsReason {
        case "permission": self = .fullDiskAccess
        case "no-messages": self = .messages
        default: return nil
        }
    }
}

final class Controller {
    var settings: AccountSettings
    private(set) var state = "off"
    private(set) var detail = "Disconnected."
    private(set) var action: UserAction?
    private(set) var tunnel: [String: Any] = [:]
    private(set) var nextAttempt: Date?
    private(set) var stopNeedsSaving = false
    private(set) var automaticCode = false
    private(set) var events: [String] = []
    var changed: (() -> Void)?
    private var policy = RecoveryPolicy()
    private let authentication: AuthenticationSession
    private let save: (AccountSettings) throws -> Void
    private let password: (String) throws -> String
    private let now: () -> Date
    private let helperRequest: (([String: Any], @escaping ([String: Any]) -> Void) -> Void)?
    private let observesSystem: Bool
    private let monitor = NWPathMonitor()
    private let worker = DispatchQueue(label: "local.auto-kvpn.controller")
    private var online = false
    private var networkSignature = ""
    private let networkStore = SCDynamicStoreCreate(nil, "Auto KVPN network observer" as CFString, nil, nil)!
    private var sleeping = false
    private var busy = false
    private var authenticating = false
    private var actionNeeded = false
    private var generation = 0
    private var heartbeat: Timer?
    private var retry: Timer?
    private var deadline: Timer?
    private var wakeObservers: [NSObjectProtocol] = []

    init(settings: AccountSettings = AccountSettings.load(),
         authentication: AuthenticationSession = Authentication(),
         save: @escaping (AccountSettings) throws -> Void = { try $0.save() },
         password: @escaping (String) throws -> String = passwordForAccount,
         now: @escaping () -> Date = Date.init,
         observesSystem: Bool = true,
         helperRequest: (([String: Any], @escaping ([String: Any]) -> Void) -> Void)? = nil) {
        self.settings = settings
        self.authentication = authentication
        self.save = save
        self.password = password
        self.now = now
        self.observesSystem = observesSystem
        self.helperRequest = helperRequest
        guard observesSystem else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let primary = SCDynamicStoreCopyValue(self.networkStore, "State:/Network/Global/IPv4" as CFString) as? [String: Any] ?? [:]
                let interface = primary["PrimaryInterface"] as? String ?? ""
                let router = primary["Router"] as? String ?? ""
                let addresses = SCDynamicStoreCopyValue(self.networkStore, "State:/Network/Interface/\(interface)/IPv4" as CFString) as? [String: Any] ?? [:]
                let signature = "\(path.status):\(interface):\(router):\(addresses["Addresses"] ?? "")"
                guard self.networkSignature != signature else { return }
                self.networkSignature = signature
                self.networkChanged(path.status == .satisfied)
            }
        }
        monitor.start(queue: worker)
        let notifications = NSWorkspace.shared.notificationCenter
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = true
            self?.authentication.cancel()
            self?.authenticating = false
            self?.deadline?.invalidate()
            if self?.settings.desired == true { self?.setState("waiting", "Mac is asleep. Recovery resumes after wake.") }
        })
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = false
            self?.networkChanged(self?.online ?? false)
        })
        heartbeat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    var isOnline: Bool { online }

    var needsDisconnect: Bool {
        settings.desired || stopNeedsSaving || tunnel["running"] as? Bool == true ||
            !(tunnel["network_error"] as? String ?? "").isEmpty
    }

    func status() -> [String: Any] {
        ["version": applicationVersion, "desired": settings.desired, "state": state, "message": detail,
         "action": action?.rawValue ?? "",
         "network_available": online, "next_attempt_at": nextAttempt?.timeIntervalSince1970 ?? 0,
         "tunnel": tunnel]
    }

    func handle(_ body: [String: Any]) -> [String: Any] {
        guard body.count == 1, let operation = body["operation"] as? String else { return ["error": "Invalid request."] }
        switch operation {
        case "connect": connect()
        case "disconnect": disconnect()
        case "status": break
        case "logs": return ["events": events]
        default: return ["error": "Unsupported operation."]
        }
        return status()
    }

    func connect() {
        if settings.desired && !actionNeeded { refresh(); return }
        settings.desired = true
        actionNeeded = false
        do { try save(settings); stopNeedsSaving = false }
        catch { settings.desired = false; setState("attention", "Could not save connection preference."); return }
        refresh()
    }

    func disconnect() {
        settings.desired = false
        do { try save(settings); stopNeedsSaving = false }
        catch { stopNeedsSaving = true }
        generation += 1
        authentication.cancel()
        authenticating = false
        actionNeeded = false
        retry?.invalidate()
        deadline?.invalidate()
        nextAttempt = nil
        setState("stopping", "Disconnecting. Automatic renewal is off.")
        callHelper(["operation": "stop"]) { [weak self] result in
            if let error = result["error"] as? String { self?.setState("attention", error) }
            else { self?.tunnel = result; self?.reconcile() }
        }
    }

    func retryNow() {
        if authenticating && state == "code" {
            // A pending code the person gave up on: request a fresh one with a new sign-in.
            generation += 1
            authentication.cancel()
            authenticating = false
            deadline?.invalidate()
        }
        actionNeeded = false
        retry?.invalidate()
        nextAttempt = nil
        if settings.desired {
            if let error = tunnel["network_error"] as? String, !error.isEmpty {
                callHelper(["operation": "resume"]) { [weak self] result in self?.tunnel = result; self?.schedule(2) }
            } else { refresh() }
        }
    }

    func updateAccount(username: String, realm: String) throws {
        generation += 1
        authentication.cancel()
        authenticating = false
        deadline?.invalidate()
        settings.username = username
        settings.realm = realm
        try save(settings)
        actionNeeded = false
        nextAttempt = nil
        if settings.desired {
            let token = generation
            callHelper(["operation": "stop"]) { [weak self] result in
                guard let self, self.generation == token else { return }
                self.tunnel = result
                self.reconcile()
            }
        }
    }

    func submitCode(_ code: String) throws { try authentication.submit(code: code) }

    private func callHelper(_ body: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        if let helperRequest { helperRequest(body, completion); return }
        worker.async {
            let result: [String: Any]
            do { result = try request(helperSocket, body) }
            catch { result = ["error": "System helper is unavailable. Run the installer or check the service."] }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func refresh() {
        guard !busy, !sleeping else { return }
        busy = true
        let token = generation
        callHelper(["operation": "status"]) { [weak self] result in
            guard let self else { return }
            self.busy = false
            guard token == self.generation else { return }
            self.tunnel = result
            self.reconcile()
        }
    }

    private func reconcile() {
        guard settings.desired else {
            if stopNeedsSaving {
                setState("attention", "Disconnected was requested, but could not be saved. Free disk space and choose Disconnect again before restarting the app.")
            } else if let error = tunnel["network_error"] as? String, !error.isEmpty {
                setState("attention", error)
            } else if tunnel["error"] != nil {
                setState("attention", "Automatic renewal is off. The helper is unavailable, so tunnel shutdown cannot be confirmed.")
            } else if tunnel["running"] as? Bool == true {
                callHelper(["operation": "stop"]) { _ in }
                setState("stopping", "Disconnecting. Automatic renewal is off.")
            } else { setState("off", "Disconnected. Automatic renewal is off.") }
            return
        }
        guard !sleeping else { return }
        if let error = tunnel["error"] as? String { setState("attention", error); return }
        if let networkError = tunnel["network_error"] as? String, !networkError.isEmpty {
            actionNeeded = true
            setState("attention", networkError)
            return
        }
        guard online else { setState("waiting", "Waiting for internet. Connection remains requested."); return }
        guard !authenticating else { return }
        guard !actionNeeded else { return }
        if let expires = tunnel["expires_at"] as? Double, expires > 0, expires <= now().timeIntervalSince1970,
           tunnel["running"] as? Bool == true {
            setState("recovering", "Renewing the VPN session.")
            busy = true
            callHelper(["operation": "stop"]) { [weak self] _ in
                self?.busy = false
                self?.schedule(2)
            }
            return
        }
        if tunnel["running"] as? Bool == true {
            let phase = tunnel["phase"] as? String ?? "connecting"
            if phase == "connected" { policy.networkChanged(); setState("connected", "Connected. Automatic renewal is on.") }
            else { setState("recovering", tunnel["message"] as? String ?? "Connecting.") }
            return
        }
        if let nextAttempt, nextAttempt > now() { return }
        if tunnel["session_available"] as? Bool == true {
            setState("recovering", "Restoring the existing VPN session.")
            busy = true
            callHelper(["operation": "resume"]) { [weak self] result in
                guard let self else { return }
                self.busy = false
                self.tunnel = result
                self.schedule(self.policy.delayAfterFailure())
            }
        } else { signIn() }
    }

    private func signIn() {
        let now = self.now()
        settings.signIns.removeAll { now.timeIntervalSince($0) >= 3600 }
        if settings.signIns.count >= 3, let first = settings.signIns.first {
            setState("waiting", "Sign-in limit reached. Waiting before another SMS request.")
            schedule(max(1, 3600 - now.timeIntervalSince(first)))
            return
        }
        let password: String
        do {
            guard !settings.username.isEmpty else { throw KVPNError.message("Open Account Settings to save your KAIST account.") }
            password = try self.password(settings.username)
        } catch {
            actionNeeded = true
            setState("attention", error.localizedDescription, action: .account)
            return
        }
        do {
            settings.signIns.append(now)
            try save(settings)
            authenticating = true
            setState("authenticating", "Signing in to KAIST.")
            try authentication.start(settings: settings, password: password) { [weak self] value in self?.authenticationEvent(value) }
            deadline?.invalidate()
            if observesSystem { deadline = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
                self?.authentication.cancel()
                self?.authenticating = false
                self?.actionNeeded = true
                self?.setState("attention", "Sign-in timed out. Retry when the sign-in service is available.")
            } }
        } catch {
            authenticating = false
            actionNeeded = true
            setState("attention", error.localizedDescription)
        }
    }

    private func authenticationEvent(_ value: [String: Any]) {
        guard settings.desired else { return }
        switch value["event"] as? String {
        case "code":
            automaticCode = value["automatic"] as? Bool ?? false
            if automaticCode { setState("code", "Waiting for the fresh SMS code in Messages.") }
            else {
                setState("code", value["message"] as? String ?? "Enter the SMS code by hand.",
                         action: UserAction(smsReason: value["reason"] as? String))
            }
        case "session":
            deadline?.invalidate()
            guard let cookie = value["cookie"] as? String, validCookie(cookie),
                  let lifetime = value["lifetime"] as? Double else { return }
            busy = true
            let token = generation
            callHelper(["operation": "start", "cookie": cookie, "lifetime": lifetime]) { [weak self] result in
                guard let self else { return }
                self.busy = false
                guard token == self.generation, self.settings.desired else { return }
                self.authenticating = false
                self.tunnel = result
                if let error = result["error"] as? String { self.actionNeeded = true; self.setState("attention", error) }
                else { self.setState("recovering", "Establishing the VPN tunnel."); self.schedule(2) }
            }
        case "error":
            deadline?.invalidate()
            authenticating = false
            let message = value["message"] as? String ?? "Sign-in failed."
            if value["kind"] as? String == "network" { setState("recovering", message); schedule(policy.delayAfterFailure()) }
            else {
                actionNeeded = true
                let action = value["kind"] as? String == "code" ? UserAction(smsReason: value["reason"] as? String) : nil
                setState("attention", message, action: action)
            }
        case "ended":
            if authenticating && !busy { authenticating = false; actionNeeded = true; setState("attention", "Sign-in ended without a session. Retry to continue.") }
        default: break
        }
    }

    func networkChanged(_ available: Bool) {
        let wasOnline = online
        online = available
        guard settings.desired, !sleeping else { changed?(); return }
        retry?.invalidate()
        nextAttempt = nil
        policy.networkChanged()
        if !available {
            authentication.cancel()
            authenticating = false
            deadline?.invalidate()
            setState("waiting", "Waiting for internet. Connection remains requested.")
        } else {
            // Events can arrive in bursts while a dock negotiates its connection.
            if wasOnline || tunnel["running"] as? Bool == true {
                callHelper(["operation": "resume"]) { _ in }
            }
            schedule(2)
        }
    }

    private func schedule(_ seconds: TimeInterval) {
        retry?.invalidate()
        nextAttempt = now().addingTimeInterval(seconds)
        guard observesSystem else { changed?(); return }
        retry = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.nextAttempt = nil
            self?.refresh()
        }
        changed?()
    }

    private func setState(_ value: String, _ message: String, action: UserAction? = nil) {
        self.action = action
        if state != value || detail != message {
            let formatter = ISO8601DateFormatter()
            events.append("\(formatter.string(from: now())) \(value): \(message)")
            if events.count > 100 { events.removeFirst(events.count - 100) }
        }
        state = value
        detail = message
        changed?()
    }
}
