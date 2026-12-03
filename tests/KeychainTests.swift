// Credential update failures must preserve existing items. These checks never access a real Keychain.
import Foundation
import Security
import Testing
@testable import KVPNCore

struct KeychainTests {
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
