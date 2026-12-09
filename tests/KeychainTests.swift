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

    /// A stand-in login Keychain: one item, whether this build may read it without a dialog, and which calls change
    /// that. `dialog` is what the person chooses in macOS's dialog, as the status the read returns.
    final class StandIn {
        var password: String? = "fixture-secret"
        var silent = false
        var dialog = errSecSuccess
        /// Whether saving the item again gives this build silent access, and whether a new item does.
        var updateGrants = true
        var addGrants = true
        var addStatus = errSecSuccess
        var calls: [String] = []

        var keychain: KeychainCalls {
            KeychainCalls(read: { [self] _, result in
                var allowed = DarwinBoolean(false)
                _ = SecKeychainGetUserInteractionAllowed(&allowed)
                calls.append(allowed.boolValue ? "dialog" : "silent read")
                guard let password else { return errSecItemNotFound }
                if !silent {
                    guard allowed.boolValue else { return errSecInteractionNotAllowed }
                    guard dialog == errSecSuccess else { return dialog }
                }
                result?.pointee = Data(password.utf8) as CFData
                return errSecSuccess
            }, update: { [self] _, _ in
                calls.append("update")
                guard password != nil else { return errSecItemNotFound }
                if updateGrants { silent = true }
                return errSecSuccess
            }, delete: { [self] _ in
                calls.append("delete")
                password = nil
                silent = false
                return errSecSuccess
            }, add: { [self] item in
                calls.append("add")
                guard addStatus == errSecSuccess else { return addStatus }
                password = ((item as NSDictionary)[kSecValueData] as? Data).flatMap { String(data: $0, encoding: .utf8) }
                silent = addGrants
                return errSecSuccess
            })
        }
    }

    /// Allow and Always Allow both end in lasting access: after the one read in macOS's dialog, the item is saved
    /// again from this build, and replaced when that is not enough, while the password is in hand. Each outcome is
    /// one of a closed set, and the password is returned whenever it is in hand.
    /// Checks INS-4.
    @Test func allowingAccessOnceEndsInLastingAccess() {
        // Saving the item again gives this build access, as observed live after a reinstall.
        let saved = StandIn()
        let first = allowPasswordAccess(username: "synthetic", keychain: saved.keychain)
        #expect(first.outcome == .lasting && first.password == "fixture-secret")
        #expect(saved.calls == ["dialog", "update", "silent read"])

        // An update that keeps the old access list leads to a replacement, which a new item's access list ends.
        let replaced = StandIn()
        replaced.updateGrants = false
        #expect(allowPasswordAccess(username: "synthetic", keychain: replaced.keychain).outcome == .lasting)
        #expect(replaced.calls == ["dialog", "update", "silent read", "delete", "add", "silent read"])
        #expect(replaced.password == "fixture-secret")

        // Neither lasts: the password is in hand for this run, and the sentence says what to do.
        let once = StandIn()
        once.updateGrants = false
        once.addGrants = false
        let thisRun = allowPasswordAccess(username: "synthetic", keychain: once.keychain)
        #expect(thisRun.outcome == .thisRunOnly && thisRun.password == "fixture-secret")
        #expect(KeychainAllowance.thisRunOnly.sentence.contains("Always Allow"))

        // The add fails after the removal: nothing is lost, because the password is returned, and the next attempt
        // adds it again without a dialog.
        let failing = StandIn()
        failing.updateGrants = false
        failing.addStatus = errSecNotAvailable
        let unsaved = allowPasswordAccess(username: "synthetic", keychain: failing.keychain)
        #expect(unsaved.outcome == .notSaved(errSecNotAvailable) && unsaved.password == "fixture-secret")
        #expect(failing.password == nil)
        failing.addStatus = errSecSuccess
        failing.calls = []
        let again = allowPasswordAccess(username: "synthetic", kept: unsaved.password, keychain: failing.keychain)
        #expect(again.outcome == .lasting && failing.password == "fixture-secret")
        #expect(!failing.calls.contains("dialog"))
    }

    /// A dialog that is denied or closed, a missing item and another error change nothing and say so.
    /// Checks INS-4.
    @Test func aRefusedAllowanceChangesNothing() {
        for (dialog, outcome) in [(errSecAuthFailed, KeychainAllowance.denied), (errSecUserCanceled, .cancelled),
                                  (errSecNotAvailable, .failed(errSecNotAvailable))] {
            let keychain = StandIn()
            keychain.dialog = dialog
            let result = allowPasswordAccess(username: "synthetic", keychain: keychain.keychain)
            #expect(result.outcome == outcome && result.password == nil)
            #expect(keychain.calls == ["dialog"] && keychain.password == "fixture-secret")
        }
        let none = StandIn()
        none.password = nil
        #expect(allowPasswordAccess(username: "synthetic", keychain: none.keychain).outcome == .missing)
        #expect(none.calls == ["dialog"])
        // Every outcome has its own sentence.
        let all: [KeychainAllowance] = [.lasting, .thisRunOnly, .notSaved(errSecNotAvailable), .denied, .cancelled, .missing,
                                        .unreadable, .failed(errSecNotAvailable)]
        #expect(Set(all.map(\.sentence)).count == all.count)
    }

    /// On a disposable Keychain, an item that this process saves again, or replaces, reads without a dialog afterwards.
    /// It cannot show the case it exists for: an item whose access list names another build, because a test cannot
    /// sign as another build.
    /// Checks INS-4.
    @Test func anItemThisProcessSavesReadsSilently() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var keychain: SecKeychain?
        let path = folder.appendingPathComponent("synthetic.keychain").path
        let created = "fixture-lock".withCString { SecKeychainCreate(path, 12, $0, false, nil, &keychain) }
        try #require(created == errSecSuccess)
        let isolated = try #require(keychain)
        defer { SecKeychainDelete(isolated) }
        // A name of its own, so that no call can match an item of the login Keychain, and every call scoped to the
        // disposable Keychain.
        let account = "synthetic-" + UUID().uuidString
        func scoped(_ query: CFDictionary) -> CFDictionary {
            var scoped = query as! [String: Any]
            scoped[kSecMatchSearchList as String] = [isolated]
            return scoped as CFDictionary
        }
        let calls = KeychainCalls(read: { SecItemCopyMatching(scoped($0), $1) }, update: { SecItemUpdate(scoped($0), $1) },
                                  delete: { SecItemDelete(scoped($0)) }, add: { item in
                                      var added = item as! [String: Any]
                                      added[kSecUseKeychain as String] = isolated
                                      return SecItemAdd(added as CFDictionary, nil)
                                  })
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.auto-kvpn",
                                   kSecAttrAccount as String: account, kSecValueData as String: Data("fixture-secret".utf8),
                                   kSecUseKeychain as String: isolated]
        try #require(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
        let allowed = allowPasswordAccess(username: account, keychain: calls)
        #expect(allowed.outcome == .lasting && allowed.password == "fixture-secret")
        #expect(try passwordForAccount(account, read: calls.read) == "fixture-secret")
        // A replacement, as when saving again is not enough, also reads without a dialog. The first silent read is
        // refused here, as macOS refuses it for an item of another build, so that the item is replaced.
        var silentReads = 0
        let refusingOnce = KeychainCalls(read: { query, result in
            var allowed = DarwinBoolean(false)
            _ = SecKeychainGetUserInteractionAllowed(&allowed)
            if !allowed.boolValue {
                silentReads += 1
                if silentReads == 1 { return errSecInteractionNotAllowed }
            }
            return calls.read(query, result)
        }, update: { _, _ in errSecAuthFailed }, delete: calls.delete, add: calls.add)
        let replaced = allowPasswordAccess(username: account, kept: "fixture-secret", keychain: refusingOnce)
        #expect(replaced.outcome == .lasting && silentReads == 2)
        #expect(try passwordForAccount(account, read: calls.read) == "fixture-secret")
    }
}
