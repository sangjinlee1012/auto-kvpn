// User-session credentials and one bounded authentication worker. Never runs as root.
import Foundation
import Security
import LocalAuthentication

struct AccountSettings: Codable {
    var username = ""
    var realm = "KAIST Members"
    var desired = false
    var formatVersion = 2
    /// A failed load is retained and prevents overwriting the original file. It is never serialized.
    var loadFailure: String?

    enum CodingKeys: String, CodingKey { case username, realm, desired, formatVersion }

    init(username: String = "", realm: String = "KAIST Members") {
        self.username = username
        self.realm = realm
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Read existing account/intent data. Saving writes format 2 without the retired attempt quota.
        let storedVersion = try values.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        guard (1...2).contains(storedVersion) else { throw KVPNError.message("These settings belong to a newer or unsupported Auto KVPN version.") }
        username = try values.decode(String.self, forKey: .username)
        realm = try values.decode(String.self, forKey: .realm)
        desired = try values.decode(Bool.self, forKey: .desired)
    }

    static let directory = NSHomeDirectory() + "/Library/Application Support/auto-kvpn"
    static let path = directory + "/preferences.json"

    static func load(from location: URL = URL(fileURLWithPath: path)) -> AccountSettings {
        do {
            let data = try Data(contentsOf: location)
            return try JSONDecoder().decode(AccountSettings.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return AccountSettings()
        } catch {
            var settings = AccountSettings()
            settings.loadFailure = "Saved settings could not be read. They have not been overwritten. Restore "
                + location.path + " from a backup, or move it aside and reopen Auto KVPN to set up again. "
                + "If you installed an older version, reinstall the newer version first."
            return settings
        }
    }

    func save(to location: URL = URL(fileURLWithPath: path)) throws {
        if let loadFailure { throw KVPNError.message(loadFailure) }
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(self)
        try data.write(to: location, options: .atomic)
        chmod(location.path, 0o600)
    }
}

func passwordForAccount(_ username: String) throws -> String {
    let context = LAContext()
    context.interactionNotAllowed = true
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username,
        kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        kSecUseAuthenticationContext as String: context]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
        throw KVPNError.message("No KAIST password is saved. Save it in Settings.")
    }
    // A failed read may mean a locked Keychain or denied access, not a missing password.
    guard status == errSecSuccess, let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
        throw KVPNError.message("The saved KAIST password could not be read (Keychain error \(status)). "
            + "Unlock your login Keychain, then choose Retry Now. If access is still denied, review Auto KVPN's access in Keychain Access.")
    }
    return password
}

/// Whether a password is saved for the account. Reads only the item's attributes, so it never prompts.
func hasSavedPassword(username: String) -> Bool {
    let context = LAContext()
    context.interactionNotAllowed = true
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username,
        kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        kSecUseAuthenticationContext as String: context]
    return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
}

/// Update an existing item or create a missing one. An access failure never deletes stored credentials.
/// Tests substitute the two Security operations without opening a real Keychain.
func savePassword(_ password: String, username: String,
                  update: (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) },
                  add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }) throws {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username]
    let changes = [kSecValueData as String: Data(password.utf8)]
    var status = update(query as CFDictionary, changes as CFDictionary)
    if status == errSecItemNotFound {
        var addition = query
        addition[kSecValueData as String] = Data(password.utf8)
        addition[kSecAttrLabel as String] = "Auto KVPN KAIST password"
        // Default Keychain access is restricted to the creating application.
        status = add(addition as CFDictionary)
    }
    guard status == errSecSuccess else {
        throw KVPNError.message("The KAIST password could not be saved (Keychain error \(status)). Existing items were not deleted. "
            + "Unlock your login Keychain and allow Auto KVPN access, then try Save again.")
    }
}

protocol AuthenticationSession {
    func start(settings: AccountSettings, password: String, expiresAt: Date, event: @escaping ([String: Any]) -> Void) throws
    func submit(code: String) throws
    /// Continue the current verified sign-in after the person agrees to replace another session.
    func confirmReplacement() throws
    func cancel()
}

final class Authentication: AuthenticationSession {
    private var process: Process?
    private var input: FileHandle?
    private let queue = DispatchQueue(label: "local.auto-kvpn.authentication")
    private var generation = UUID()

    func start(settings: AccountSettings, password: String, expiresAt: Date, event: @escaping ([String: Any]) -> Void) throws {
        let child = Process()
        guard let resources = Bundle.main.resourcePath else { throw KVPNError.message("App resources are missing.") }
        let python = try String(contentsOfFile: resources + "/python-path", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        child.executableURL = URL(fileURLWithPath: python)
        child.arguments = ["-I", resources + "/auth_worker.py"]
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TERM_PROGRAM": "Auto KVPN"]
        let output = Pipe()
        let stdin = Pipe()
        child.standardInput = stdin
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        let token = UUID()
        generation = token
        process = child
        input = stdin.fileHandleForWriting
        try child.run()
        var data = try JSONSerialization.data(withJSONObject: ["username": settings.username,
            "password": password, "realm": settings.realm, "expires_at": expiresAt.timeIntervalSince1970])
        data.append(10)
        try stdin.fileHandleForWriting.write(contentsOf: data)
        queue.async { [weak self] in
            var buffer = Data()
            while true {
                let bytes = output.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                buffer.append(bytes)
                guard let self else { return }
                if buffer.count > 16_384 { child.terminate(); break }
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer.prefix(upTo: newline)
                    let value = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
                    buffer.removeSubrange(...newline)
                    if let value {
                        DispatchQueue.main.async { [weak self] in
                            guard self?.generation == token else { return }
                            event(value)
                        }
                    }
                }
            }
            child.waitUntilExit()
            DispatchQueue.main.async { [weak self] in
                guard self?.generation == token else { return }
                self?.process = nil
                self?.input = nil
                event(["event": "ended"])
            }
        }
    }

    func submit(code: String) throws {
        guard let input, process?.isRunning == true else {
            throw KVPNError.message("The pending sign-in has ended.")
        }
        var data = try JSONSerialization.data(withJSONObject: ["code": code])
        data.append(10)
        try input.write(contentsOf: data)
    }

    func confirmReplacement() throws {
        guard let input, process?.isRunning == true else {
            throw KVPNError.message("The pending sign-in has ended. Choose Retry Now.")
        }
        try input.write(contentsOf: Data("{\"replace\":true}\n".utf8))
    }

    func cancel() {
        generation = UUID()
        try? input?.close()
        input = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
    }
}
