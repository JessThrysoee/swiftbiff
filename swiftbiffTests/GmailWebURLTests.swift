import Testing
@testable import SwiftBiff

struct GmailWebURLTests {
    @Test func opensInboxOfAccount() {
        let url = gmailWebURL(fragment: "inbox", email: "jane@example.com")
        #expect(url?.absoluteString == "https://mail.google.com/mail/?authuser=jane@example.com#inbox")
    }

    @Test func opensThreadWithoutAccount() {
        let url = gmailWebURL(fragment: "inbox/18f1", email: nil)
        #expect(url?.absoluteString == "https://mail.google.com/mail/#inbox/18f1")
    }
}
