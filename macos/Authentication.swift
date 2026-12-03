// User-session credentials and one bounded authentication worker. Never runs as root.
import Foundation
import Security
import LocalAuthentication

struct AccountSettings: Codable {
    var username = ""
    var realm = "KAIST Members"
    var desired = false
    var signIns: [Date] = []

    static let directory = NSHomeDirectory() + "/Library/Application Support/auto-kvpn"
    static let path = directory + "/preferences.json"

    static func load() -> AccountSettings {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let value = try? JSONDecoder().decode(AccountSettings.self, from: data) else { return AccountSettings() }
        return value
    }

    func save() throws {
        try FileManager.default.createDirectory(atPath: Self.directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(self)
        try data.write(to: URL(fileURLWithPath: Self.path), options: .atomic)
        chmod(Self.path, 0o600)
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
    // Other failures mean the item exists but this build may not read it without a prompt,
    // typically after an update signed differently. Saving again replaces the item.
    guard status == errSecSuccess, let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
        throw KVPNError.message("This version of Auto KVPN is not yet allowed to use the saved KAIST password. "
            + "Save the password again in Settings.")
    }
    return password
}

/// Whether a password is saved for the account. Reads only the item's attributes, so it never prompts.
func hasSavedPassword(username: String) -> Bool {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username,
        kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
    return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
}

func savePassword(_ password: String, username: String) throws {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username]
    let changes = [kSecValueData as String: Data(password.utf8)]
    var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
    if status != errSecSuccess && status != errSecItemNotFound {
        // An item this build may not change (for example one created by a differently signed
        // build) is replaced. The new item trusts only this app's signing identity.
        status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess { status = errSecItemNotFound }
    }
    if status == errSecItemNotFound {
        var addition = query
        addition[kSecValueData as String] = Data(password.utf8)
        addition[kSecAttrLabel as String] = "Auto KVPN KAIST password"
        // Default Keychain access is restricted to the creating application.
        status = SecItemAdd(addition as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
        throw KVPNError.message("macOS did not let Auto KVPN replace the saved password (error \(status)). In Keychain "
            + "Access, delete “Auto KVPN KAIST password”, then save again.")
    }
}

protocol AuthenticationSession {
    func start(settings: AccountSettings, password: String, event: @escaping ([String: Any]) -> Void) throws
    func submit(code: String) throws
    func cancel()
}

final class Authentication: AuthenticationSession {
    private var process: Process?
    private var input: FileHandle?
    private let queue = DispatchQueue(label: "local.auto-kvpn.authentication")
    private var generation = UUID()

    func start(settings: AccountSettings, password: String, event: @escaping ([String: Any]) -> Void) throws {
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
            "password": password, "realm": settings.realm])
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
        guard code.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }), let input else {
            throw KVPNError.message("Enter the current six-digit verification code.")
        }
        var data = try JSONSerialization.data(withJSONObject: ["code": code])
        data.append(10)
        try input.write(contentsOf: data)
    }

    func cancel() {
        generation = UUID()
        try? input?.close()
        input = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
    }
}
