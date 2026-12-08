// Credential permissions and preservation. Only a disposable synthetic Keychain is opened.
import Foundation
import Security
import Testing
@testable import KVPNCore

struct KeychainTests {
    /// A locked Keychain fails without a prompt and reads again after unlocking, and the silent check tells a
    /// saved password that does not read from one that is not saved.
    /// Checks RDY-1.
    @Test func aLockedIsolatedKeychainFailsWithoutPromptAndCanBeReadAfterUnlock() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try withKeychainInteraction(false) {
            var keychain: SecKeychain?
            let path = folder.appendingPathComponent("synthetic.keychain").path
            let created = "fixture-lock".withCString {
                SecKeychainCreate(path, 12, $0, false, nil, &keychain)
            }
            try #require(created == errSecSuccess)
            let isolated = try #require(keychain)
            defer { SecKeychainDelete(isolated) }
            let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "local.auto-kvpn", kSecAttrAccount as String: "synthetic",
                kSecValueData as String: Data("fixture-secret".utf8), kSecUseKeychain as String: isolated]
            try #require(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
            let read: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = { query, result in
                var scoped = query as! [String: Any]
                scoped[kSecMatchSearchList as String] = [isolated]
                return SecItemCopyMatching(scoped as CFDictionary, result)
            }
            #expect(try passwordForAccount("synthetic", read: read) == "fixture-secret")
            // The check round tells a missing password from one that is saved but does not read.
            #expect(savedPasswordCheck(username: "synthetic", read: read) == .readable)
            #expect(savedPasswordCheck(username: "nobody", read: read) == .missing)
            try #require(SecKeychainLock(isolated) == errSecSuccess)
            #expect(throws: (any Error).self) { _ = try passwordForAccount("synthetic", read: read) }
            if case .unreadable = savedPasswordCheck(username: "synthetic", read: read) {} else {
                Issue.record("A locked Keychain's saved password must be unreadable, not missing.")
            }
            let unlocked = "fixture-lock".withCString { SecKeychainUnlock(isolated, 12, $0, true) }
            try #require(unlocked == errSecSuccess)
            #expect(try passwordForAccount("synthetic", read: read) == "fixture-secret")
        }
    }

    /// Checks SGN-8.
    @Test func automaticReadsSuppressLegacyKeychainUIAndRestoreThePolicy() throws {
        try withKeychainInteraction(false) {
            var before = DarwinBoolean(false)
            #expect(SecKeychainGetUserInteractionAllowed(&before) == errSecSuccess)
            for status in [errSecInteractionNotAllowed, errSecUserCanceled, errSecItemNotFound] {
                do {
                    _ = try passwordForAccount("synthetic", read: { query, _ in
                        var allowed = DarwinBoolean(true)
                        #expect(SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess)
                        #expect(!allowed.boolValue)
                        #expect((query as NSDictionary)[kSecReturnData] as? Bool == true)
                        return status
                    })
                    Issue.record("The Keychain failure was not reported")
                } catch let error as CredentialAccessError {
                    #expect(error.problem.status == status)
                }
            }
            var after = DarwinBoolean(false)
            #expect(SecKeychainGetUserInteractionAllowed(&after) == errSecSuccess)
            #expect(after.boolValue == before.boolValue)
        }
    }

    /// Checks SGN-8.
    @Test func deniedOrUnavailableKeychainDoesNotCreateAReplacement() {
        for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecNotAvailable, errSecUserCanceled] {
            var additions = 0
            #expect(throws: (any Error).self) {
                try savePassword("synthetic", username: "example", update: { _, _ in status }, add: { _ in
                    additions += 1
                    return errSecSuccess
                })
            }
            #expect(additions == 0)
        }
    }

    @Test func existingCredentialIsUpdatedAndOnlyAMissingOneIsCreated() throws {
        for status in [errSecSuccess, errSecItemNotFound] {
            var additions = 0
            try savePassword("synthetic", username: "example", update: { _, values in
                let data = (values as NSDictionary)[kSecValueData] as? Data
                #expect(data == Data("synthetic".utf8))
                return status
            }, add: { values in
                additions += 1
                #expect((values as NSDictionary)[kSecAttrAccount] as? String == "example")
                return errSecSuccess
            })
            #expect(additions == (status == errSecItemNotFound ? 1 : 0))
        }
    }
}
