import Foundation
import os

struct UnreadThread: Identifiable, Equatable, Sendable {
    let id: String
    let historyId: String?
    let sender: String
    let subject: String
}

enum GmailError: Error, Equatable {
    case unauthorized
    case http(Int)
}

private let logger = Logger(subsystem: "dk.thrysoee.swiftbiff", category: "gmail")

struct GmailClient: Sendable {
    let accessToken: String
    var session = URLSession.uncached

    private static let baseURL = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me")!

    func emailAddress() async throws -> String {
        let profile: Profile = try await get("profile")
        return profile.emailAddress
    }

    func unreadCount() async throws -> Int {
        let label: GmailLabel = try await get("labels/INBOX")
        return label.threadsUnread
    }

    func unreadThreadEntries(limit: Int) async throws -> [ThreadList.Entry] {
        let list: ThreadList = try await get("threads", query: [
            URLQueryItem(name: "labelIds", value: "INBOX"),
            URLQueryItem(name: "labelIds", value: "UNREAD"),
            URLQueryItem(name: "maxResults", value: String(limit)),
        ])
        return list.threads ?? []
    }

    func thread(id: String) async throws -> GmailThread {
        try await get("threads/\(id)", query: [
            URLQueryItem(name: "format", value: "metadata"),
            URLQueryItem(name: "metadataHeaders", value: "From"),
            URLQueryItem(name: "metadataHeaders", value: "Subject"),
        ])
    }

    func unreadThreads(reusing known: [UnreadThread] = [], limit: Int = 15) async throws -> [UnreadThread] {
        let entries = try await unreadThreadEntries(limit: limit)
        return try await withThrowingTaskGroup(of: (Int, UnreadThread?).self) { group in
            for (index, entry) in entries.enumerated() {
                group.addTask { (index, try await unreadThread(for: entry, reusing: known)) }
            }
            var threads = [UnreadThread?](repeating: nil, count: entries.count)
            for try await (index, thread) in group {
                threads[index] = thread
            }
            return threads.compactMap { $0 }
        }
    }

    private func unreadThread(for entry: ThreadList.Entry, reusing known: [UnreadThread]) async throws -> UnreadThread? {
        // Gmail changes the history ID whenever the thread changes.
        if let historyId = entry.historyId,
           let match = known.first(where: { $0.id == entry.id && $0.historyId == historyId }) {
            return match
        }
        do {
            return try await thread(id: entry.id).unreadThread(historyId: entry.historyId)
        } catch GmailError.http(404) {
            // The thread was deleted after it was listed.
            return nil
        }
    }

    private func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Response {
        var request = URLRequest(url: Self.baseURL.appending(path: path).appending(queryItems: query))
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return try JSONDecoder().decode(Response.self, from: data)
        case 401:
            throw GmailError.unauthorized
        default:
            logger.error("Gmail request failed with status \(status)")
            throw GmailError.http(status)
        }
    }
}

struct Profile: Decodable {
    let emailAddress: String
}

struct GmailLabel: Decodable {
    let threadsUnread: Int
}

struct ThreadList: Decodable {
    struct Entry: Decodable {
        let id: String
        let historyId: String?
    }

    let threads: [Entry]?
}

struct GmailThread: Decodable {
    struct Message: Decodable {
        struct Payload: Decodable {
            let headers: [Header]?
        }

        struct Header: Decodable {
            let name: String
            let value: String
        }

        let labelIds: [String]?
        let payload: Payload

        func header(_ name: String) -> String? {
            payload.headers?.first { $0.name.lowercased() == name.lowercased() }?.value
        }
    }

    let id: String
    let messages: [Message]

    // Gmail lists the messages of a thread oldest first.
    func unreadThread(historyId: String?) -> UnreadThread? {
        let unread = messages.last { $0.labelIds?.contains("UNREAD") == true }
        guard let message = unread ?? messages.last else { return nil }
        return UnreadThread(
            id: id,
            historyId: historyId,
            sender: senderName(fromHeader: message.header("From") ?? ""),
            subject: message.header("Subject") ?? ""
        )
    }
}

func senderName(fromHeader from: String) -> String {
    guard let open = from.lastIndex(of: "<") else {
        return from.trimmingCharacters(in: .whitespaces)
    }
    let name = from[..<open].trimmingCharacters(in: CharacterSet.whitespaces.union(["\""]))
    if !name.isEmpty {
        return name
    }
    return from[from.index(after: open)...].trimmingCharacters(in: CharacterSet.whitespaces.union([">"]))
}
