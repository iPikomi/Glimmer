import Foundation
import FrameCore
import FrameNetwork

/// Fetches site pages as HTML. Reads go through the mirror set, which fails over to the
/// next mirror on network errors and server errors.
final class HanimeClient: Sendable {
    let http: HTTPClient
    let mirrors: MirrorSet

    init(http: HTTPClient, hosts: [String] = HanimeDefaults.hosts) {
        self.http = http
        mirrors = MirrorSet(mirrors: hosts)
    }

    /// The page at `path` with `query`, on the current mirror.
    func page(_ path: String, query: [(String, String)] = []) async throws -> String {
        do {
            return try await mirrors.perform { host in
                let url = try Self.url(host: host, path: path, query: query)
                let (data, _) = try await self.http.data(for: Self.request(url))
                return String(decoding: data, as: UTF8.self)
            }
        } catch {
            let host = await mirrors.candidates().first ?? HanimeDefaults.hosts[0]
            throw Self.map(error, url: (try? Self.url(host: host, path: path, query: query)) ?? URL(string: "https://\(host)/")!)
        }
    }

    /// An XHR endpoint (comments) on the current mirror, as raw data.
    func xhr(_ path: String, query: [(String, String)] = []) async throws -> Data {
        do {
            return try await mirrors.perform { host in
                var request = Self.request(try Self.url(host: host, path: path, query: query))
                request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
                request.setValue("https://\(host)/", forHTTPHeaderField: "Referer")
                return try await self.http.data(for: request).0
            }
        } catch {
            let host = await mirrors.candidates().first ?? HanimeDefaults.hosts[0]
            throw Self.map(error, url: URL(string: "https://\(host)/")!)
        }
    }

    /// Whether `host` answers its home page, for the line picker.
    func check(_ host: String) async throws {
        let (data, _) = try await http.data(for: Self.request(try Self.url(host: host, path: "/", query: [])), retries: 0)
        guard HanimeParser.isSitePage(String(decoding: data, as: UTF8.self)) else {
            throw SourceError.parsing("不是站点页面")
        }
    }

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(HanimeDefaults.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(HanimeDefaults.accept, forHTTPHeaderField: "Accept")
        request.setValue(HanimeDefaults.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        return request
    }

    /// Builds the URL. `+` and other reserved characters in values are percent-encoded,
    /// because the site reads a bare `+` as a space ("1 分鐘 +").
    static func url(host: String, path: String, query: [(String, String)]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        if !query.isEmpty {
            components.percentEncodedQuery = query.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        }
        guard let url = components.url else { throw SourceError.parsing("无效地址 \(path)") }
        return url
    }

    private static let queryAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? value
    }

    /// Maps network errors, telling Cloudflare challenges and blocks apart from other refusals.
    static func map(_ error: any Error, url: URL) -> any Error {
        if let status = error as? HTTPStatusError {
            let body = String(decoding: status.body.prefix(200_000), as: UTF8.self)
            switch HanimeParser.cloudflare(body) {
            case .blocked: return SourceError.site("当前网络被站点的 Cloudflare 拦截，请换个网络或线路再试")
            case .challenge: return SourceError.needsChallenge(url)
            case nil: break
            }
            if status.status == 404 { return SourceError.notFound }
        }
        return mapNetworkError(error)
    }
}
