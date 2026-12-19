import Foundation

/// The only error the UI understands. Sources map their own errors into it.
public enum SourceError: Error, Sendable, Equatable {
    case offline, timeout
    case notFound
    case needsLogin
    /// Cloudflare and similar: the app shows a web page, then retries.
    case needsChallenge(URL)
    /// Lists the missing configuration keys.
    case needsConfig([String])
    case rateLimited(retryAfter: TimeInterval?)
    /// The site changed its format.
    case parsing(String)
    /// An error message from the site.
    case site(String)

    /// Maps any error into a `SourceError`. Cancellation is passed through unchanged.
    public static func from(_ error: any Error) -> any Error {
        if error is CancellationError { return error }
        if let error = error as? SourceError { return error }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return CancellationError()
            case .timedOut: return SourceError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
                return SourceError.offline
            default: return SourceError.site(error.localizedDescription)
            }
        }
        if error is DecodingError { return SourceError.parsing(String(describing: error).prefix(300).description) }
        return SourceError.site(error.localizedDescription)
    }

    /// True when trying again (possibly on another mirror) may help.
    public var isTransient: Bool {
        switch self {
        case .offline, .timeout, .rateLimited: true
        default: false
        }
    }
}

extension SourceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .offline: "网络连接失败"
        case .timeout: "请求超时"
        case .notFound: "内容不存在"
        case .needsLogin: "需要先登录"
        case .needsChallenge: "需要完成网页验证"
        case .needsConfig(let keys): keys.isEmpty ? "来源尚未配置" : "来源缺少配置：\(keys.joined(separator: "、"))"
        case .rateLimited: "请求太频繁，请稍后再试"
        case .parsing(let detail): "数据解析失败：\(detail)"
        case .site(let message): message
        }
    }
}

extension SourceError {
    /// Text shown to the user for any error.
    public static func message(_ error: any Error) -> String {
        let mapped = SourceError.from(error)
        return (mapped as? LocalizedError)?.errorDescription ?? mapped.localizedDescription
    }
}
