import Foundation
import FrameCore

/// A non-2xx HTTP response.
public struct HTTPStatusError: Error, Sendable, CustomStringConvertible {
    public let status: Int
    public let body: Data

    public init(status: Int, body: Data = Data()) {
        self.status = status
        self.body = body
    }

    /// Worth trying again, possibly on another mirror.
    public var isTransient: Bool { status == 408 || status == 429 || status >= 500 }

    public var description: String { "HTTP \(status)" }

    public var sourceError: SourceError {
        switch status {
        case 401, 403: .site("服务器拒绝访问（\(status)）")
        case 404: .notFound
        case 429: .rateLimited(retryAfter: nil)
        case 408: .timeout
        default: .site("服务器返回 \(status)")
        }
    }
}

/// True when the error is a network failure or a transient server status,
/// so another attempt (or another mirror) may succeed.
public func isTransientNetworkError(_ error: any Error) -> Bool {
    if let error = error as? HTTPStatusError { return error.isTransient }
    if let error = error as? SourceError { return error.isTransient }
    if let error = error as? URLError { return error.code != .cancelled }
    return false
}

/// Maps network-layer errors into `SourceError`.
public func mapNetworkError(_ error: any Error) -> any Error {
    if let error = error as? HTTPStatusError { return error.sourceError }
    return SourceError.from(error)
}

/// Thin wrapper over `URLSession`: optional per-source cookies, status checking and
/// a retry for idempotent requests.
public final class HTTPClient: Sendable {
    public let session: URLSession
    public let cookies: CookieJar?

    public init(configuration: URLSessionConfiguration = HTTPClient.defaultConfiguration(), cookies: CookieJar? = nil) {
        if cookies != nil {
            // Cookies are managed per source by `CookieJar`, never by the shared store.
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpCookieStorage = nil
        }
        session = URLSession(configuration: configuration)
        self.cookies = cookies
    }

    public static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.waitsForConnectivity = false
        return configuration
    }

    /// Sends `request` and returns the body of a 2xx response.
    /// Throws `HTTPStatusError` for other statuses and `URLError` for network failures;
    /// callers map them with `mapNetworkError`.
    /// GET requests are retried `retries` times after transient failures.
    public func data(for request: URLRequest, retries: Int = 1) async throws -> (Data, HTTPURLResponse) {
        var request = request
        if let cookies, let url = request.url, let header = cookies.header(for: url) {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        let idempotent = (request.httpMethod ?? "GET") == "GET"
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if let cookies, let url = request.url { cookies.store(from: http, for: url) }
                guard (200..<300).contains(http.statusCode) else {
                    throw HTTPStatusError(status: http.statusCode, body: data)
                }
                return (data, http)
            } catch {
                try Task.checkCancellation()
                attempt += 1
                guard idempotent, attempt <= retries, isTransientNetworkError(error) else { throw error }
                try await Task.sleep(for: .milliseconds(300 * attempt))
            }
        }
    }
}
