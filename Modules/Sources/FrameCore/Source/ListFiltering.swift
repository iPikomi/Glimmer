import Foundation

/// Optional capability: named lists the browse page can open directly, and the filters
/// each list accepts. Selected option ids are written into `ListQuery.params[group.id]`.
public protocol ListFiltering: Sendable {
    /// Lists offered from the browse menu (rankings, weekly updates, …).
    var catalog: [ListQuery] { get }
    /// Filters for `query`; empty when the list has none.
    func filters(for query: ListQuery) -> FilterSchema
}

/// A directory contains links to lists, rather than playable works.
public protocol DirectoryProviding: ListFiltering {
    var directories: [BrowseDirectory] { get }
    func directory(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<BrowseEntry>
    /// True puts the directories in the home page's top-right menu instead of under the poster.
    var directoriesInMenu: Bool { get }
}

public extension DirectoryProviding {
    var directoriesInMenu: Bool { false }
}

public struct BrowseDirectory: Sendable, Identifiable {
    public let query: ListQuery
    public let symbol: String
    public var id: String { query.id }

    public init(query: ListQuery, symbol: String) {
        self.query = query
        self.symbol = symbol
    }

    public init(_ id: String, title: String, symbol: String) {
        query = ListQuery(id: id, title: title)
        self.symbol = symbol
    }
}

public struct BrowseEntry: Sendable, Identifiable {
    public let query: ListQuery
    public let image: ImageRequest?
    public let subtitle: String?
    public let group: String?
    public var id: ListQuery { query }

    public init(_ query: ListQuery, image: ImageRequest? = nil, subtitle: String? = nil, group: String? = nil) {
        self.query = query
        self.image = image
        self.subtitle = subtitle
        self.group = group
    }
}

/// A source may expose searchable people and stable links to their works.
public protocol CreatorListing: DirectoryProviding {
    var creatorLabel: String { get }
    func isCreatorDirectory(_ query: ListQuery) -> Bool
    func creatorKey(for query: ListQuery) -> String?
    func searchCreators(_ name: String) async throws -> Page<BrowseEntry>
}

public extension CreatorListing {
    var creatorLabel: String { "创作者" }
}

/// Fetched after the primary detail so a slow recommendation never delays playback.
public protocol RecommendationProviding: Sendable {
    func recommendations(for detail: MediaDetail) async -> MediaDetail
}

/// Sources whose site keeps a ranking that is redrawn every day. The home poster shows its top ten.
public protocol DailyRankingProviding: MediaSource {
    var dailyRanking: ListQuery { get }
}

/// A directory whose primary portraits live separately from its work previews.
/// The UI can resolve portraits lazily, without delaying navigation or playback.
public protocol CreatorPortraitProviding: CreatorListing {
    func portrait(for query: ListQuery) async -> ImageRequest?
}

/// Some sites return only text links for recommendations. Resolve their
/// missing artwork when the card is visible, independently of the detail.
public protocol RelatedCoverProviding: Sendable {
    func relatedCover(for ref: MediaRef) async -> ImageRequest?
}
