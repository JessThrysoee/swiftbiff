import AppKit
import Foundation
import Observation
import os

private let logger = Logger(subsystem: "dk.thrysoee.swiftbiff", category: "checker")

@Observable @MainActor
final class MailChecker {
    enum Status {
        case signedOut
        case ok
        case failed
    }

    static let intervals = [1, 2, 5, 10, 15, 30]

    private(set) var status = Status.signedOut
    private(set) var unreadCount: Int?
    private(set) var threads: [UnreadThread] = []
    private(set) var lastCheck: Date?
    private(set) var sessionExpired = false
    private(set) var revokeFailed = false
    private(set) var email: String? {
        didSet { UserDefaults.standard.set(email, forKey: "email") }
    }

    var interval: Int {
        didSet {
            UserDefaults.standard.set(interval, forKey: "checkInterval")
            if status != .signedOut { startPolling(after: .seconds(interval * 60)) }
        }
    }

    var savedClientID: String { (try? Keychain.string(for: .clientID)) ?? "" }
    var savedClientSecret: String { (try? Keychain.string(for: .clientSecret)) ?? "" }

    private var accessToken: AccessToken?
    private var polling: Task<Void, Never>?
    private var recheck: Task<Void, Never>?
    private var running: Task<Void, Never>?
    private var isUserInitiated = false
    private var failedChecks = 0
    private var session = 0

    init() {
        let interval = UserDefaults.standard.integer(forKey: "checkInterval")
        self.interval = Self.intervals.contains(interval) ? interval : 5
        email = UserDefaults.standard.string(forKey: "email")
        // The unit tests run inside the app and must not use the real account.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        do {
            guard try Keychain.string(for: .refreshToken) != nil else { return }
        } catch {
            // The keychain may only be locked, so let the checks try again.
            logger.error("Reading the refresh token failed: \(error)")
        }
        status = .ok
        startPolling()
    }

    func check(userInitiated: Bool = false) async {
        if userInitiated {
            isUserInitiated = true
        }
        // Check Now during a background check joins it instead of starting another.
        // The check has its own task, so restarting the polling does not cancel it.
        let task = running ?? Task { await runCheck() }
        running = task
        await task.value
    }

    private func runCheck() async {
        let session = session
        defer {
            if session == self.session {
                running = nil
                isUserInitiated = false
            }
        }
        do {
            guard let client = try oauthClient(), let refreshToken = try Keychain.string(for: .refreshToken) else {
                clearState()
                return
            }
            let mail: Mail
            do {
                mail = try await fetchMail(client: client, refreshToken: refreshToken)
            } catch GmailError.unauthorized where session == self.session {
                accessToken = nil
                mail = try await fetchMail(client: client, refreshToken: refreshToken)
            }
            guard session == self.session else { return }
            unreadCount = mail.unreadCount
            threads = mail.threads
            email = mail.email
            status = .ok
            failedChecks = 0
            lastCheck = .now
        } catch {
            guard session == self.session else { return }
            if error as? OAuthError == .invalidGrant {
                logger.notice("Refresh token was rejected, signing out")
                deleteRefreshToken()
                clearState()
                sessionExpired = true
                return
            }
            logger.error("Check failed: \(error)")
            failedChecks += 1
            // A single background failure, e.g. right after wake before the network is up,
            // should not change the icon. Check Now always shows its result.
            if isUserInitiated || failedChecks >= 2 {
                status = .failed
            }
        }
    }

    func signIn(clientID: String, clientSecret: String) async throws {
        let client = OAuthClient(
            clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines),
            clientSecret: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        try Keychain.set(client.clientID, for: .clientID)
        try Keychain.set(client.clientSecret, for: .clientSecret)

        let tokens = try await client.authorize { NSWorkspace.shared.open($0) }
        try Keychain.set(tokens.refreshToken, for: .refreshToken)
        accessToken = tokens.accessToken
        sessionExpired = false
        revokeFailed = false
        status = .ok
        startPolling()
    }

    func signOut() async {
        let refreshToken = Result { try Keychain.string(for: .refreshToken) }
        deleteRefreshToken()
        clearState()
        do {
            if let refreshToken = try refreshToken.get() {
                try await OAuthClient.revoke(refreshToken)
            }
        } catch {
            logger.error("Revoking access failed: \(error)")
            revokeFailed = true
        }
    }

    func openInbox() {
        openGmail(fragment: "inbox")
    }

    func openThread(_ thread: UnreadThread) {
        openGmail(fragment: "inbox/\(thread.id)")
    }

    private func openGmail(fragment: String) {
        if let url = gmailWebURL(fragment: fragment, email: email) {
            NSWorkspace.shared.open(url)
        }
        // The user is probably reading the mail now, so do not show it as unread for a whole interval.
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            await self?.check()
        }
    }

    private func startPolling(after delay: Duration = .zero) {
        polling?.cancel()
        polling = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled {
                await self?.check()
                guard let minutes = self?.interval else { return }
                try? await Task.sleep(for: .seconds(minutes * 60))
            }
        }
    }

    private struct Mail {
        let unreadCount: Int
        let threads: [UnreadThread]
        let email: String?
    }

    private func fetchMail(client: OAuthClient, refreshToken: String) async throws -> Mail {
        let gmail = GmailClient(accessToken: try await validAccessToken(client: client, refreshToken: refreshToken))
        async let count = gmail.unreadCount()
        async let threads = gmail.unreadThreads(reusing: self.threads)
        var address = email
        if address == nil {
            address = try await gmail.emailAddress()
        }
        return Mail(unreadCount: try await count, threads: try await threads, email: address)
    }

    private func validAccessToken(client: OAuthClient, refreshToken: String) async throws -> String {
        if let accessToken, accessToken.expiresAt > .now.addingTimeInterval(60) {
            return accessToken.value
        }
        let session = session
        let token = try await client.refresh(refreshToken)
        guard session == self.session else { throw CancellationError() }
        accessToken = token
        return token.value
    }

    private func oauthClient() throws -> OAuthClient? {
        guard let id = try Keychain.string(for: .clientID), let secret = try Keychain.string(for: .clientSecret) else {
            return nil
        }
        return OAuthClient(clientID: id, clientSecret: secret)
    }

    private func deleteRefreshToken() {
        do {
            try Keychain.delete(.refreshToken)
        } catch {
            logger.error("Deleting the refresh token failed: \(error)")
        }
    }

    private func clearState() {
        // A check that is still running must not bring the old state back.
        session += 1
        polling?.cancel()
        polling = nil
        recheck?.cancel()
        recheck = nil
        running?.cancel()
        running = nil
        isUserInitiated = false
        accessToken = nil
        failedChecks = 0
        sessionExpired = false
        revokeFailed = false
        status = .signedOut
        unreadCount = nil
        threads = []
        lastCheck = nil
        email = nil
    }
}
