import Foundation

/// Only playable blocks have a corresponding MediaDetail.units entry.
public struct ArticleBody: Sendable {
    public let blocks: [ArticleBlock]
    /// Transient URLs already returned by the article. Previewing a clip must
    /// not consume the source's single-use playback handoff.
    public let previewSources: [UnitRef: VideoVariant]
    public init(blocks: [ArticleBlock], previewSources: [UnitRef: VideoVariant] = [:]) {
        self.blocks = blocks
        self.previewSources = previewSources
    }
}

/// Site-specific links are classified by the source, never by the UI.
public struct ArticleLink: Sendable {
    public enum Destination: Sendable {
        case article(MediaRef)
        case category(ListQuery)
        case search(SearchQuery)
        case web
    }
    public let url: URL
    public let title: String
    public let destination: Destination

    public init(url: URL, title: String, destination: Destination) {
        self.url = url
        self.title = title
        self.destination = destination
    }
}

public enum ArticleSpan: Sendable {
    case text(String)
    case link(ArticleLink)
}

public struct ArticleBlock: Identifiable, Sendable {
    public enum Content: Sendable {
        case heading(String)
        case paragraph(String)
        case linkedText([ArticleSpan], heading: Bool)
        case image(ImageRequest, aspectRatio: Double?)
        case video(UnitRef, poster: ImageRequest?)
        case unavailable(String)
    }
    public let id: String
    public let content: Content
    public let imageLink: ArticleLink?
    public init(id: String, content: Content, imageLink: ArticleLink? = nil) {
        self.id = id
        self.content = content
        self.imageLink = imageLink
    }
}

public struct ArticleProgress: Hashable, Codable, Sendable {
    public struct Clip: Hashable, Codable, Sendable {
        public let seconds: Double
        public let duration: Double
        public init(seconds: Double, duration: Double) {
            self.seconds = seconds
            self.duration = duration
        }
    }

    public struct Viewport: Hashable, Codable, Sendable {
        public let width: Double
        public let height: Double
        public let offset: Double
        public init(width: Double, height: Double, offset: Double) {
            self.width = width
            self.height = height
            self.offset = offset
        }
    }
    public var viewport: Viewport?
    public var blockID: String?
    public var fraction: Double = 0
    public var clips: [String: Clip] = [:]
    public init() {}
}

/// Recognize pasted links locally before a query goes to all sources.
public protocol MediaLinkProviding: MediaSource {
    func reference(for url: URL) -> MediaRef?
}
