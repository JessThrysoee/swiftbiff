import Foundation

func gmailWebURL(fragment: String, email: String?) -> URL? {
    var components = URLComponents(string: "https://mail.google.com/mail/")!
    if let email {
        components.queryItems = [URLQueryItem(name: "authuser", value: email)]
    }
    components.fragment = fragment
    return components.url
}
