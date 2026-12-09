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

    var problem: KeychainProblem {
        switch self {
        case .interactionPolicy(let status): return .interactionPolicy(status)
        case .passwordMissing: return .missing
        case .passwordUnavailable(let status): return .denied(status)
        case .unreadablePassword: return .unreadable
        }
    }

    var errorDescription: String? { Problem.keychain(problem).sentence }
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

/// The saved KAIST password of `username`. Without `allowInteraction` a read that needs a Keychain dialog fails
/// instead of showing it (SGN-8). `read` is the Keychain query, which tests replace.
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

/// Whether the actual secret reads, not just the item's public attributes, and if not, whether none is saved or
/// a saved one needs permission. Never prompts or signs in.
func savedPasswordCheck(username: String,
                        read: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching) -> PasswordCheck {
    do {
        _ = try passwordForAccount(username, read: read)
        return .readable
    } catch let error as CredentialAccessError {
        return error.problem == .missing ? .missing : .unreadable(error.problem)
    } catch {
        return .unreadable(.unreadable)
    }
}

/// The item that holds `password` for `username`, as Save and Allow Keychain Access add it.
private func passwordItem(_ password: String, username: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.auto-kvpn",
     kSecAttrAccount as String: username, kSecValueData as String: Data(password.utf8),
     kSecAttrLabel as String: "Auto KVPN KAIST password"]
}

/// The query that finds the item of `username`.
private func passwordQuery(username: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.auto-kvpn",
     kSecAttrAccount as String: username]
}

/// Only an explicit Account Save permits interaction. Access failures never delete an existing item.
func savePassword(_ password: String, username: String,
                  update: (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) },
                  add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }) throws {
    try withKeychainInteraction(true) {
        let changes = [kSecValueData as String: Data(password.utf8)]
        var status = update(passwordQuery(username: username) as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            // The default ACL trusts the creating application, not every local executable.
            status = add(passwordItem(password, username: username) as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw KVPNError.message("The KAIST password could not be saved (Keychain error \(status)). Existing items were not deleted. "
                + "Unlock your login Keychain and allow Auto KVPN access, then try Save again.")
        }
    }
}

/// The Keychain calls of Allow Keychain Access, which tests replace.
struct KeychainCalls {
    var read: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    var update: (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }
    var delete: (CFDictionary) -> OSStatus = { SecItemDelete($0) }
    var add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
}

/// What Allow Keychain Access led to. Closed, so that each outcome has one sentence and each layer maps from it.
enum KeychainAllowance: Equatable {
    /// The password reads without a dialog now and after Auto KVPN restarts.
    case lasting
    /// macOS allowed the read, and later silent reads still fail after saving the item again and replacing it.
    case thisRunOnly
    /// The item was removed to be replaced, and adding it again failed with this status. The password is in hand,
    /// so it is kept in memory until Auto KVPN quits, and the next Allow Keychain Access adds it again.
    case notSaved(OSStatus)
    /// The person chose Deny in the macOS dialog.
    case denied
    /// The person closed the macOS dialog without a choice.
    case cancelled
    /// No password is saved for the account.
    case missing
    /// An item is saved, but its value is not a password.
    case unreadable
    /// Another Keychain error, with its status.
    case failed(OSStatus)

    /// The one sentence Account shows for the outcome.
    var sentence: String {
        switch self {
        case .lasting:
            // Short, because it stands in the one line of the saved account's page (STA-18).
            return "Keychain access is ready, also after Auto KVPN restarts."
        case .thisRunOnly:
            return "macOS allowed one read, but later reads still ask for permission. Choose Allow Keychain Access… again, "
                + "and choose Always Allow in the macOS dialog."
        case .notSaved(let status):
            return "The KAIST password could not be saved again (Keychain error \(status)). Auto KVPN keeps it in memory until "
                + "it quits. Choose Allow Keychain Access… to save it again."
        case .denied: return "macOS denied access to the KAIST password. Choose Allow Keychain Access… again, and choose Allow."
        case .cancelled: return "The macOS dialog closed without a choice. Nothing changed."
        case .missing: return "No KAIST password is saved for this account. Enter it in Account."
        case .unreadable: return Problem.keychain(.unreadable).sentence
        case .failed(let status): return "Keychain access failed (Keychain error \(status)). Nothing changed."
        }
    }

    /// The outcome of a read that failed in its dialog.
    init(failedRead error: Error) {
        switch error as? CredentialAccessError {
        case .passwordMissing?: self = .missing
        case .unreadablePassword?: self = .unreadable
        case .passwordUnavailable(let status)?, .interactionPolicy(let status)?:
            switch status {
            case errSecAuthFailed: self = .denied
            case errSecUserCanceled: self = .cancelled
            default: self = .failed(status)
            }
        case nil: self = .failed(errSecInternalError)
        }
    }
}

/// Allow Keychain Access: read the saved password once in macOS's dialog, then make later reads silent, so that
/// Allow and Always Allow in the dialog both end in lasting access. `kept` is a password already in hand from an
/// earlier attempt whose add failed, which is added again without a dialog first. Returns the outcome and the
/// password whenever one is in hand, so a requested connection can continue with it.
func allowPasswordAccess(username: String, kept: String? = nil, keychain: KeychainCalls = KeychainCalls())
    -> (outcome: KeychainAllowance, password: String?) {
    let password: String
    if let kept {
        password = kept
    } else {
        do {
            password = try passwordForAccount(username, allowInteraction: true, read: keychain.read)
        } catch {
            return (KeychainAllowance(failedRead: error), nil)
        }
    }
    func readsSilently() -> Bool { (try? passwordForAccount(username, read: keychain.read)) == password }
    // "Allow" in the dialog grants one read only. Saving the item again from this build makes macOS list this build
    // in the item's access list, so later reads need no dialog: observed live after a reinstall had denied them.
    // A failed save changes nothing, so the replacement below is still tried.
    _ = try? savePassword(password, username: username, update: keychain.update, add: keychain.add)
    if readsSilently() { return (.lasting, password) }
    // When saving again did not make reads silent, the item is replaced: removed, then added with the same password,
    // which is in hand. A new item's access list trusts the build that adds it.
    let removed = (try? withKeychainInteraction(true) { keychain.delete(passwordQuery(username: username) as CFDictionary) })
        ?? errSecInternalError
    // An item that could not be removed is kept as it is, because adding a second one beside it would fail.
    guard removed == errSecSuccess || removed == errSecItemNotFound else { return (.thisRunOnly, password) }
    let added = (try? withKeychainInteraction(true) { keychain.add(passwordItem(password, username: username) as CFDictionary) })
        ?? errSecInternalError
    guard added == errSecSuccess else { return (.notSaved(added), password) }
    return (readsSilently() ? .lasting : .thisRunOnly, password)
}
