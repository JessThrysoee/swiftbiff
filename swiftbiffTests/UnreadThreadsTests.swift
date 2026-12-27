import Testing
@testable import SwiftBiff

struct UnreadThreadsTests {
    private let list = #"{"threads": [{"id": "a"}, {"id": "b"}, {"id": "c"}]}"#

    private func thread(_ id: String) -> String {
        #"{"id": "\#(id)", "messages": [{"payload": {"headers": [{"name": "Subject", "value": "\#(id)"}]}}]}"#
    }

    @Test func skipsThreadThatIsGone() async throws {
        let client = StubProtocol.client { [self] path in
            switch path {
            case "threads": (200, list)
            case "b": (404, "{}")
            default: (200, thread(path))
            }
        }
        #expect(try await client.unreadThreads().map(\.id) == ["a", "c"])
    }

    @Test func otherThreadErrorsFailTheCheck() async {
        let client = StubProtocol.client { [self] path in
            switch path {
            case "threads": (200, list)
            case "b": (500, "{}")
            default: (200, thread(path))
            }
        }
        await #expect(throws: GmailError.http(500)) { try await client.unreadThreads() }
    }
}
