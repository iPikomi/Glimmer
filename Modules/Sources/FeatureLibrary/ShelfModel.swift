import Foundation
import FrameCore

/// The three collections on the shelf. Each one has a rail on the overview and a full grid.
enum ShelfCollection: String, Hashable, CaseIterable, Identifiable {
    case history, favorites, downloads
    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: "继续看"
        case .favorites: "收藏"
        case .downloads: "已下载"
        }
    }

    /// Title of the full grid. History there includes finished works, so it is not 继续看.
    var gridTitle: String { self == .history ? "观看历史" : title }

    var sorts: [ShelfSort] {
        switch self {
        case .history: [.recent, .title]
        case .favorites: [.recent, .title]
        case .downloads: [.recent, .title, .size]
        }
    }
}

/// Pages pushed from the shelf. Kept inside this module so the app's `Route` stays unchanged.
enum ShelfDestination: Hashable {
    case collection(ShelfCollection)
    case downloadedWork(MediaSummary)
}

enum ShelfSort: String, Hashable, CaseIterable, Identifiable {
    case recent, title, size
    var id: String { rawValue }

    func name(in collection: ShelfCollection) -> String {
        switch self {
        case .recent:
            switch collection {
            case .history: "最近看过"
            case .favorites: "最近收藏"
            case .downloads: "最近下载"
            }
        case .title: "标题"
        case .size: "占用空间"
        }
    }
}

extension MediaKind {
    var shelfName: String {
        switch self {
        case .comic: "漫画"
        case .video: "视频"
        case .article: "图文"
        }
    }

    /// Unit word for counts on cards: 话 for comics, 集 for videos.
    var unitWord: String { self == .video ? "集" : "话" }
}

/// One item of any collection, reduced to what filtering and sorting need.
protocol ShelfItem {
    var media: MediaSummary { get }
}

/// Kind, source and search filters for a collection grid. Empty values mean everything.
struct ShelfFilter: Equatable {
    var kind: MediaKind?
    var sources: Set<SourceID> = []
    var query: String = ""

    func includes(_ media: MediaSummary) -> Bool {
        (kind == nil || media.ref.kind == kind)
            && (sources.isEmpty || sources.contains(media.ref.source))
            && Self.matches(media, query)
    }

    /// Title, subtitle, badges or id (番号) contain every word of the query, ignoring case and width.
    static func matches(_ media: MediaSummary, _ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = ([media.title, media.subtitle ?? "", media.ref.id] + media.badges).joined(separator: " ")
        return words.allSatisfy {
            haystack.range(of: $0, options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// Hiding nothing, so the empty state can tell "nothing yet" from "nothing matches".
    var isEmpty: Bool { kind == nil && sources.isEmpty && query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Items split into one section per kind, comics first, so covers of one shape share a grid.
    /// Sources never get their own sections: adding a source only adds cards.
    func sections<Item: ShelfItem>(_ items: [Item]) -> [ShelfSection<Item>] {
        let kept = items.filter { includes($0.media) }
        return MediaKind.allCases.compactMap { kind in
            let group = kept.filter { $0.media.ref.kind == kind }
            return group.isEmpty ? nil : ShelfSection(kind: kind, items: group)
        }
    }
}

struct ShelfSection<Item: ShelfItem> {
    var kind: MediaKind
    var items: [Item]
}

extension Array where Element: ShelfItem {
    /// Sorted by title, keeping the store's order (most recent first) for everything else.
    func shelfSorted(_ sort: ShelfSort, size: (Element) -> Int = { _ in 0 }) -> [Element] {
        switch sort {
        case .recent: self
        case .title: sorted { $0.media.title.localizedStandardCompare($1.media.title) == .orderedAscending }
        case .size: sorted { size($0) > size($1) }
        }
    }
}

/// A work found by searching the whole shelf, with every collection it is in.
struct ShelfHit: ShelfItem {
    var media: MediaSummary
    var places: [ShelfCollection]

    var placesText: String {
        places.map { place in
            switch place {
            case .history: "看过"
            case .favorites: "收藏"
            case .downloads: "已下载"
            }
        }
        .joined(separator: " · ")
    }

    /// Matching works from all collections, each once, in history, favorites, downloads order.
    static func search(_ query: String, history: [MediaSummary], favorites: [MediaSummary],
                       downloads: [MediaSummary]) -> [ShelfHit] {
        var hits: [ShelfHit] = []
        var index: [MediaRef: Int] = [:]
        for (place, items) in [(ShelfCollection.history, history), (.favorites, favorites), (.downloads, downloads)] {
            for media in items where ShelfFilter.matches(media, query) {
                if let at = index[media.ref] {
                    if !hits[at].places.contains(place) { hits[at].places.append(place) }
                } else {
                    index[media.ref] = hits.count
                    hits.append(ShelfHit(media: media, places: [place]))
                }
            }
        }
        return hits
    }
}
