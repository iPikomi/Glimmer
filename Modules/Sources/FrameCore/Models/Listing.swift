import Foundation

/// A page of results. `next` is nil on the last page.
public struct Page<T: Sendable>: Sendable {
    public var items: [T]
    public var next: PageCursor?

    public init(items: [T], next: PageCursor?) {
        self.items = items
        self.next = next
    }
}

/// A page number or an opaque cursor; only the source that made it interprets it.
public struct PageCursor: Hashable, Codable, Sendable {
    public var value: String
    public init(_ value: String) { self.value = value }

    /// Convenience for sources that page by number, starting at 1.
    public static func page(_ number: Int) -> PageCursor { PageCursor(String(number)) }
    public var pageNumber: Int? { Int(value) }
}

public struct Feed: Sendable {
    public var sections: [FeedSection]
    public let articles: ArticleFeed?

    public init(sections: [FeedSection], articles: ArticleFeed? = nil) {
        self.sections = sections
        self.articles = articles
    }
}

/// A single edition of an article home. The first page is already available
/// when the poster loads; only subsequent pages and filters need another GET.
public struct ArticleFeed: Sendable {
    public let id = UUID()
    public let focus: [MediaSummary]
    public let shortcuts: [BrowseDirectory]
    public let trending: FeedSection
    public let suggestions: [MediaSummary]
    public let topics: [ListQuery]
    public let latest: ListQuery
    public let firstPage: Page<MediaSummary>

    public init(focus: [MediaSummary], shortcuts: [BrowseDirectory], trending: FeedSection,
                suggestions: [MediaSummary], topics: [ListQuery], latest: ListQuery, firstPage: Page<MediaSummary>) {
        self.focus = focus
        self.shortcuts = shortcuts
        self.trending = trending
        self.suggestions = suggestions
        self.topics = topics
        self.latest = latest
        self.firstPage = firstPage
    }
}

public struct FeedSection: Sendable, Identifiable {
    public let id: String
    public var title: String
    public var items: [MediaSummary]
    /// The list that "查看更多" opens.
    public var more: ListQuery?

    /// When set, show one batch at a time and offer a local “换一批” action.
    public var batchSize: Int?

    public init(id: String, title: String, items: [MediaSummary], more: ListQuery? = nil, batchSize: Int? = nil) {
        self.id = id
        self.title = title
        self.items = items
        self.more = more
        self.batchSize = batchSize
    }
}

/// A list a source can page through, such as a category or ranking.
public struct ListQuery: Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var params: [String: String]

    public init(id: String, title: String = "", params: [String: String] = [:]) {
        self.id = id
        self.title = title
        self.params = params
    }
}

/// Keyword plus selected filter options, keyed by `FilterGroup.id`.
public struct SearchQuery: Hashable, Codable, Sendable {
    public var keyword: String
    public var selections: [String: [String]]

    public init(keyword: String, selections: [String: [String]] = [:]) {
        self.keyword = keyword
        self.selections = selections
    }
}

/// Describes the search filters a source supports; the search page builds its UI from it.
public struct FilterSchema: Sendable {
    public var groups: [FilterGroup]
    public init(groups: [FilterGroup]) { self.groups = groups }

    public static let empty = FilterSchema(groups: [])
}

public struct FilterGroup: Sendable, Identifiable {
    public var id: String
    public var title: String
    public var options: [FilterOption]
    public var multiple: Bool
    /// Option ids selected when the user has not chosen anything.
    public var defaults: [String]

    public init(id: String, title: String, options: [FilterOption], multiple: Bool = false, defaults: [String] = []) {
        self.id = id
        self.title = title
        self.options = options
        self.multiple = multiple
        self.defaults = defaults
    }
}

public struct FilterOption: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}
