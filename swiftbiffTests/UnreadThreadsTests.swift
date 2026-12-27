import Synchronization
import Testing
@testable import SwiftBiff

struct UnreadThreadsTests {
    private let list = #"{"threads": [{"id": "a", "historyId": "1"}, {"id": "b", "historyId": "2"}, {"id": "c", "historyId": "3"}]}"#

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

    @Test func fetchesOnlyNewAndChangedThreads() async throws {
        let requests = Mutex<[String]>([])
        let client = StubProtocol.client { [self] path in
            requests.withLock { $0.append(path) }
            return (200, path == "threads" ? list : thread(path))
        }
        let known = [
            UnreadThread(id: "a", historyId: "1", sender: "", subject: "kept"),
            UnreadThread(id: "b", historyId: "1", sender: "", subject: "old"),
        ]
        let threads = try await client.unreadThreads(reusing: known)
        #expect(threads.map(\.subject) == ["kept", "b", "c"])
        #expect(requests.withLock { $0.sorted() } == ["b", "c", "threads"])

        requests.withLock { $0 = [] }
        #expect(try await client.unreadThreads(reusing: threads) == threads)
        #expect(requests.withLock { $0 } == ["threads"])
    }

    @Test func fetchesAgainWithoutHistoryID() async throws {
        let client = StubProtocol.client { [self] path in
            (200, path == "threads" ? #"{"threads": [{"id": "a"}]}"# : thread(path))
        }
        let known = [UnreadThread(id: "a", historyId: nil, sender: "", subject: "old")]
        #expect(try await client.unreadThreads(reusing: known).map(\.subject) == ["a"])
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
