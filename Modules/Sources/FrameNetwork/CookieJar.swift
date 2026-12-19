import Foundation
import Synchronization

/// Cookies of one source, kept apart from every other source and from the shared store.
/// Optionally persisted to a file (for web logins); `clear()` removes them on logout.
public final class CookieJar: Sendable {
    struct Stored: Codable, Hashable {
        var name, value, domain, path: String
        var expires: Date?
        var secure: Bool

        init(_ cookie: HTTPCookie) {
            name = cookie.name
            value = cookie.value
            domain = cookie.domain
            path = cookie.path
            expires = cookie.expiresDate
            secure = cookie.isSecure
        }

        var cookie: HTTPCookie? {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value, .domain: domain, .path: path,
            ]
            if let expires { properties[.expires] = expires }
            if secure { properties[.secure] = "TRUE" }
            return HTTPCookie(properties: properties)
        }

        var isExpired: Bool { expires.map { $0 < Date() } ?? false }
    }

    private let storage: Mutex<[Stored]>
    private let fileURL: URL?

    /// - Parameter fileURL: where to persist cookies; nil keeps them in memory only.
    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        var loaded: [Stored] = []
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            loaded = (try? JSONDecoder().decode([Stored].self, from: data)) ?? []
        }
        storage = Mutex(loaded.filter { !$0.isExpired })
    }

    /// `Cookie` header value for a request to `url`, or nil when nothing matches.
    public func header(for url: URL) -> String? {
        let cookies = cookies(for: url)
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    public func cookies(for url: URL) -> [HTTPCookie] {
        guard let host = url.host?.lowercased() else { return [] }
        let path = url.path.isEmpty ? "/" : url.path
        let secure = url.scheme == "https"
        return storage.withLock { stored in
            stored.filter { cookie in
                !cookie.isExpired && (!cookie.secure || secure)
                    && Self.domainMatches(host, cookie.domain) && path.hasPrefix(cookie.path)
            }
        }.compactMap(\.cookie)
    }

    /// Stores cookies set by `response`.
    public func store(from response: HTTPURLResponse, for url: URL) {
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, item in
            if let key = item.key as? String, let value = item.value as? String { result[key] = value }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        if !cookies.isEmpty { store(cookies) }
    }

    public func store(_ cookies: [HTTPCookie]) {
        let snapshot = storage.withLock { stored in
            for cookie in cookies.map(Stored.init) {
                stored.removeAll { $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path }
                if !cookie.isExpired { stored.append(cookie) }
            }
            return stored
        }
        persist(snapshot)
    }

    /// Every cookie that has not expired.
    public func all() -> [HTTPCookie] {
        storage.withLock { $0.filter { !$0.isExpired } }.compactMap(\.cookie)
    }

    public var isEmpty: Bool { storage.withLock { $0.isEmpty } }

    public func clear() {
        storage.withLock { $0.removeAll() }
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private func persist(_ cookies: [Stored]) {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(cookies).write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            // Losing persisted cookies only means logging in again.
        }
    }

    static func domainMatches(_ host: String, _ domain: String) -> Bool {
        let domain = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host == domain || host.hasSuffix("." + domain)
    }
}
