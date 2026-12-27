import Foundation
import Synchronization
@testable import SwiftBiff

final class StubProtocol: URLProtocol {
    typealias Handler = @Sendable (_ path: String) -> (status: Int, body: String)

    // Tests run in parallel, so each client finds its own handler by its access token.
    private static let handlers = Mutex<[String: Handler]>([:])

    static func client(handler: @escaping Handler) -> GmailClient {
        let token = UUID().uuidString
        handlers.withLock { $0["Bearer \(token)"] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return GmailClient(accessToken: token, session: URLSession(configuration: configuration))
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let token = request.value(forHTTPHeaderField: "Authorization") ?? ""
        guard let url = request.url,
              let handler = Self.handlers.withLock({ $0[token] })
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (status, body) = handler(url.lastPathComponent)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
