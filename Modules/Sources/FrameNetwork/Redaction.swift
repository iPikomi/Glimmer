import Foundation

/// Removes secrets from things that might be logged: query values, cookies, tokens.
public enum Redaction {
    static let sensitiveHeaders: Set<String> = [
        "cookie", "set-cookie", "authorization", "token", "tokenparam", "x-api-key", "proxy-authorization",
    ]

    /// The URL with every query value replaced by `***`.
    public static func url(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "<url>" }
        components.user = nil
        components.password = nil
        components.queryItems = components.queryItems?.map { URLQueryItem(name: $0.name, value: $0.value == nil ? nil : "***") }
        return components.string ?? "<url>"
    }

    /// Headers with sensitive values replaced by `***`.
    public static func headers(_ headers: [String: String]) -> [String: String] {
        headers.reduce(into: [:]) { result, item in
            result[item.key] = sensitiveHeaders.contains(item.key.lowercased()) ? "***" : item.value
        }
    }
}
