import Foundation
import CoreGraphics

/// Turns a downloaded image into the one shown, for example undoing JM's page scrambling.
/// Runs on the full-size image before any downsampling.
public protocol ImageTransform: Sendable {
    /// Part of the image cache key, so transformed and plain images never mix.
    var cacheKey: String { get }
    func apply(to image: CGImage) throws -> CGImage
}

public protocol ImageDataProviding: Sendable {
    func imageData(for url: URL) async throws -> Data
}

/// Everything needed to fetch and display one image.
public struct ImageRequest: Hashable, Sendable {
    public var url: URL
    public var headers: [String: String]
    public var provider: SourceID?
    public var transform: (any ImageTransform)?

    public init(url: URL, headers: [String: String] = [:], transform: (any ImageTransform)? = nil, provider: SourceID? = nil) {
        self.url = url
        self.headers = headers
        self.transform = transform
        self.provider = provider
    }

    /// Identifies the displayed result: the URL plus the transform, if any.
    public var cacheKey: String {
        let key = (provider.map { $0.rawValue + "|" } ?? "") + url.absoluteString
        return key + (transform.map { "#" + $0.cacheKey } ?? "")
    }

    public static func == (lhs: ImageRequest, rhs: ImageRequest) -> Bool {
        lhs.provider == rhs.provider && lhs.url == rhs.url && lhs.headers == rhs.headers && lhs.transform?.cacheKey == rhs.transform?.cacheKey
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(provider)
        hasher.combine(url)
        hasher.combine(headers)
        hasher.combine(transform?.cacheKey)
    }
}

/// What opening a comic chapter yields.
public struct ComicPages: Sendable {
    public var pages: [ImageRequest]
    public init(pages: [ImageRequest]) { self.pages = pages }
}

/// What opening a video episode yields.
public struct VideoStreams: Sendable {
    public var variants: [VideoVariant]
    public init(variants: [VideoVariant]) { self.variants = variants }

    public var preferred: VideoVariant? { variants.first(where: \.isDefault) ?? variants.first }
}

public struct VideoVariant: Hashable, Sendable, Identifiable {
    public enum Format: String, Codable, Sendable { case mp4, hls }

    /// For example "1080p".
    public var label: String
    public var url: URL
    public var headers: [String: String]
    public var format: Format
    /// Links that expire are fetched again by the downloader after this time.
    public var expiresAt: Date?
    public var isDefault: Bool
    /// For HLS sources that require the application to supply segment headers.
    public var downloadHosts: [String] = []

    public var id: String { label }

    public init(label: String, url: URL, headers: [String: String] = [:], format: Format,
                expiresAt: Date? = nil, isDefault: Bool = false) {
        self.label = label
        self.url = url
        self.headers = headers
        self.format = format
        self.expiresAt = expiresAt
        self.isDefault = isDefault
    }
}

/// Local progress: pages for comics, seconds for video.
public enum PlaybackPosition: Codable, Hashable, Sendable {
    case page(index: Int, count: Int)
    case time(seconds: Double, duration: Double)
    case article(ArticleProgress)

    /// 0...1
    public var fraction: Double {
        switch self {
        case let .article(progress): min(1, max(0, progress.fraction))
        case let .page(index, count): count > 0 ? Double(index + 1) / Double(count) : 0
        case let .time(seconds, duration): duration > 0 ? min(1, seconds / duration) : 0
        }
    }
}
