import Testing
@testable import SwiftBiff

@MainActor
struct MailCheckerTests {
    @Test func staysSignedOutDuringTests() {
        #expect(MailChecker().status == .signedOut)
    }
}
