// Login-Keychain credentials. Background reads cannot display permission or unlock dialogs.
import Foundation
import Security

private let keychainLock = NSRecursiveLock()

/// Keep the OSStatus available as a diagnostic without parsing a message or reading account data.
enum CredentialAccessError: LocalizedError {
    case interactionPolicy(OSStatus)
    case passwordMissing
    case passwordUnavailable(OSStatus)
    case unreadablePassword

    var keychainStatus: OSStatus? {
        switch self {
        case .interactionPolicy(let status), .passwordUnavailable(let status): return status
        case .passwordMissing: return errSecItemNotFound
        case .unreadablePassword: return nil
        }
    }

    var errorDescription: String? {
        switch self {
        case .interactionPolicy:
            return "Keychain access could not be prepared. Open Account Settings and try again."
        case .passwordMissing:
            return "No KAIST password is saved. Save it in Account Settings."
        case .passwordUnavailable(let status):
            return "The saved KAIST password is unavailable (Keychain error \(status)). "
                + "Open Account Settings and choose Allow Keychain Access. In the macOS dialog, choose Always Allow for future app launches. You do not need to re-enter the KAIST password."
        case .unreadablePassword:
            return "The saved KAIST password could not be read. Save it again in Account Settings."
        }
    }
}

/// File-based Keychain interaction is process-wide. Serialize every credential operation and restore
/// its previous policy. LAContext alone does not suppress legacy Keychain access-control dialogs.
func withKeychainInteraction<T>(_ allowed: Bool, operation: () throws -> T) throws -> T {
    keychainLock.lock()
    defer { keychainLock.unlock() }
    var previous = DarwinBoolean(false)
    let readPolicy = SecKeychainGetUserInteractionAllowed(&previous)
    guard readPolicy == errSecSuccess else { throw CredentialAccessError.interactionPolicy(readPolicy) }
    let setPolicy = SecKeychainSetUserInteractionAllowed(allowed)
    guard setPolicy == errSecSuccess else { throw CredentialAccessError.interactionPolicy(setPolicy) }
    defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
    return try operation()
}

func passwordForAccount(_ username: String, allowInteraction: Bool = false,
                        read: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching) throws -> String {
    try withKeychainInteraction(allowInteraction) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = read(query as CFDictionary, &item)
        guard status != errSecItemNotFound else { throw CredentialAccessError.passwordMissing }
        guard status == errSecSuccess else { throw CredentialAccessError.passwordUnavailable(status) }
        guard let data = item as? Data, let password = String(data: data, encoding: .utf8), !password.isEmpty else {
            throw CredentialAccessError.unreadablePassword
        }
        return password
    }
}

/// Readability of the actual secret, not just the item's public attributes. Never prompts or signs in.
func hasSavedPassword(username: String) -> Bool { (try? passwordForAccount(username)) != nil }

/// Only an explicit Account Save permits interaction. Access failures never delete an existing item.
func savePassword(_ password: String, username: String,
                  update: (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) },
                  add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }) throws {
    try withKeychainInteraction(true) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: username]
        let changes = [kSecValueData as String: Data(password.utf8)]
        var status = update(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var addition = query
            addition[kSecValueData as String] = Data(password.utf8)
            addition[kSecAttrLabel as String] = "Auto KVPN KAIST password"
            // The default ACL trusts the creating application, not every local executable.
            status = add(addition as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw KVPNError.message("The KAIST password could not be saved (Keychain error \(status)). Existing items were not deleted. "
                + "Unlock your login Keychain and allow Auto KVPN access, then try Save again.")
        }
    }
}
