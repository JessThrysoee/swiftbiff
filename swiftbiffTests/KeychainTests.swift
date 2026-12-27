import Foundation
import Security
import Testing
@testable import SwiftBiff

struct KeychainTests {
    @Test func returnsStoredValue() throws {
        #expect(try Keychain.string(from: Data("secret".utf8), status: errSecSuccess) == "secret")
    }

    @Test func missingItemIsNil() throws {
        #expect(try Keychain.string(from: nil, status: errSecItemNotFound) == nil)
    }

    @Test(arguments: [errSecInteractionNotAllowed, errSecUserCanceled, errSecAuthFailed])
    func otherErrorsAreThrown(status: OSStatus) {
        #expect(throws: KeychainError(status: status)) { try Keychain.string(from: nil, status: status) }
    }
}
