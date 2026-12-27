import Foundation

extension URLSession {
    // The shared session saves mail headers and access tokens to a cache file on disk.
    static let uncached: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
}
