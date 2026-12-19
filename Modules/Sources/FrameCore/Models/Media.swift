import Foundation

/// Shape of a cover image: comic covers are portrait (3:4), video thumbnails landscape (16:9).
public enum CoverShape: String, Codable, Sendable, CaseIterable {
    case portrait, landscape

    /// Width over height.
    public var aspectRatio: Double { self == .portrait ? 3.0 / 4.0 : 16.0 / 9.0 }

    /// The usual shape for a kind when the source does not say.
    public static func `default`(for kind: MediaKind) -> CoverShape { kind == .comic ? .portrait : .landscape }
}

public struct MediaSummary: Hashable, Sendable, Identifiable {
    public let ref: MediaRef
    public var title: String
    /// Author, circle or studio.
    public var subtitle: String?
    public var cover: ImageRequest?
    /// Short labels such as "完结", "1080p" or a duration.
    public var badges: [String]
    public var coverShape: CoverShape
    public var cornerLabel: String?
    public var publishedAt: Date?

    public var id: MediaRef { ref }

    public init(ref: MediaRef, title: String, subtitle: String? = nil,
                cover: ImageRequest? = nil, badges: [String] = [], coverShape: CoverShape? = nil, cornerLabel: String? = nil) {
        self.ref = ref
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.badges = badges
        self.cornerLabel = cornerLabel
        self.coverShape = coverShape ?? .default(for: ref.kind)
    }
}

/// A named run of works shown together on a detail page, such as a series playlist.
public struct MediaCollection: Sendable {
    public var title: String
    /// "清单", "社团"… chosen by the source.
    public var kind: String?
    public var items: [MediaSummary]

    public init(title: String, kind: String? = nil, items: [MediaSummary]) {
        self.title = title
        self.kind = kind
        self.items = items
    }
}

public struct MediaDetail: Sendable {
    public var summary: MediaSummary
    public var description: String?
    public var tags: [Tag]
    public var creators: [Creator]
    /// Views, likes, upload date… chosen by the source.
    public var stats: [Stat]
    /// Chapters or episodes. A one-shot comic or single video still has one unit.
    public var units: [MediaUnit]
    public var related: [MediaSummary]
    /// State on the site itself (favorite etc.), when the source has accounts.
    public var remote: RemoteState?
    /// Title in the original language, when it differs from `summary.title`.
    public var originalTitle: String?
    /// The series or playlist this work belongs to, shown above related works.
    public var series: MediaCollection?
    public var seriesList: ListQuery?
    public var otherVersions: [MediaSummary] = []
    /// The work's page on the site, for sharing.
    public var webURL: URL?
    public var article: ArticleBody?

    public init(summary: MediaSummary, description: String? = nil, tags: [Tag] = [],
                creators: [Creator] = [], stats: [Stat] = [], units: [MediaUnit] = [],
                related: [MediaSummary] = [], remote: RemoteState? = nil,
                originalTitle: String? = nil, series: MediaCollection? = nil, webURL: URL? = nil) {
        self.summary = summary
        self.description = description
        self.tags = tags
        self.creators = creators
        self.stats = stats
        self.units = units
        self.related = related
        self.remote = remote
        self.originalTitle = originalTitle
        self.series = series
        self.webURL = webURL
    }

    public var ref: MediaRef { summary.ref }
}

public struct MediaUnit: Hashable, Sendable, Identifiable {
    public let ref: UnitRef
    public var title: String
    public var index: Int
    public var date: Date?

    public var id: UnitRef { ref }

    public init(ref: UnitRef, title: String, index: Int, date: Date? = nil) {
        self.ref = ref
        self.title = title
        self.index = index
        self.date = date
    }
}

/// A tag. When it carries a query, tapping it searches for it.
public struct Tag: Hashable, Sendable, Identifiable {
    public var title: String
    public var query: SearchQuery?
    public var list: ListQuery?
    public var id: String { title }

    public init(title: String, query: SearchQuery? = nil, list: ListQuery? = nil) {
        self.title = title
        self.query = query
        self.list = list
    }
}

public struct Creator: Hashable, Sendable, Identifiable {
    public var name: String
    public var role: String?
    public var query: SearchQuery?
    public var list: ListQuery?
    public var avatar: ImageRequest?
    public var id: String { (role ?? "") + "|" + name }

    public init(name: String, role: String? = nil, query: SearchQuery? = nil, list: ListQuery? = nil, avatar: ImageRequest? = nil) {
        self.name = name
        self.role = role
        self.query = query
        self.list = list
        self.avatar = avatar
    }
}

public struct Stat: Hashable, Sendable, Identifiable {
    /// SF Symbol name.
    public var symbol: String
    public var label: String
    public var value: String
    public var id: String { label }

    public init(symbol: String, label: String, value: String) {
        self.symbol = symbol
        self.label = label
        self.value = value
    }
}

public struct RemoteState: Hashable, Sendable {
    public var isFavorite: Bool?
    public var commentCount: Int?

    public init(isFavorite: Bool? = nil, commentCount: Int? = nil) {
        self.isFavorite = isFavorite
        self.commentCount = commentCount
    }
}
