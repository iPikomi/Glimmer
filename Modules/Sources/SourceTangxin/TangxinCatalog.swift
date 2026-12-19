import Foundation
import FrameCore
import SwiftSoup

extension TangxinSource: CreatorPortraitProviding, RecommendationProviding {
    public var creatorLabel: String { "博主" }
    public var catalog: [ListQuery] { [ListQuery(id: "all", title: "全部作品")] }
    public var directories: [BrowseDirectory] {
        [BrowseDirectory("artists", title: "热门博主", symbol: "person.2.fill"),
         BrowseDirectory("tags", title: "题材分类", symbol: "square.grid.2x2.fill")]
    }
    public var directoriesInMenu: Bool { true }

    public func filters(for query: ListQuery) -> FilterSchema { .empty }

    public func isCreatorDirectory(_ query: ListQuery) -> Bool { query.id == "artists" }
    public func creatorKey(for query: ListQuery) -> String? { query.id == "artist" ? query.params["name"] : nil }

    public func directory(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<BrowseEntry> {
        let db = try await index()
        switch query.id {
        case "artists": return await withPreviews(page(db.artists, cursor), db: db)
        case "tags": return page(db.tags, cursor)
        default: throw SourceError.notFound
        }
    }

    public func searchCreators(_ name: String) async throws -> Page<BrowseEntry> {
        let key = TangxinItem.normalized(name)
        let db = try await index()
        let items = db.artists.filter { TangxinItem.normalized($0.query.title).contains(key) }
        return await withPreviews(Page(items: items, next: nil), db: db)
    }

    private func withPreviews(_ page: Page<BrowseEntry>, db: TangxinIndex) async -> Page<BrowseEntry> {
        let current = await host
        let entries = page.items.map { entry in
            BrowseEntry(entry.query, image: db.preview(entry.query.title, host: current), subtitle: entry.subtitle)
        }
        return Page(items: entries, next: page.next)
    }

    public func feed() async throws -> Feed {
        async let featured = try? featuredIDs()
        let db = try await index()
        let current = await host
        let picks = (await featured ?? []).compactMap { db[$0]?.summary(current) }
        var sections = [FeedSection]()
        if !picks.isEmpty {
            sections.append(FeedSection(id: "featured", title: "精选推荐", items: picks))
        }
        sections.append(FeedSection(id: "latest", title: "最近更新",
                                    items: db.rows.prefix(12).map { $0.summary(current) }, more: catalog.first))
        sections.append(FeedSection(id: "random", title: "随机发现",
                                    items: db.rows.shuffled().prefix(60).map { $0.summary(current) }, batchSize: 6))
        return Feed(sections: sections)
    }

    private func featuredIDs() async throws -> [String] {
        let (data, _) = try await load("/")
        let doc = try SwiftSoup.parse(String(decoding: data, as: UTF8.self))
        guard let section = try doc.select("section.section").first() else { return [] }
        return try section.select("article.card .title a[href]").array().compactMap { node in
            let path = try node.attr("href").split(separator: "/")
            return path.count == 2 && path[0] == "v" ? String(path[1]) : nil
        }
    }

    public func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let db = try await index()
        let rows: [TangxinItem]
        switch query.id {
        case "all": rows = db.rows
        case "artist": rows = db.rows.filter { $0.artist == query.params["name"] }
        case "tag": rows = db.rows.filter { $0.tags.contains(query.params["name"] ?? "") }
        default: throw SourceError.notFound
        }
        return await summaries(rows, cursor)
    }

    public func searchSchema() async throws -> FilterSchema {
        let tags = try await index().tags.prefix(20).map { FilterOption(id: $0.query.title, title: $0.query.title) }
        let options = [FilterOption(id: "", title: "全部题材")] + tags
        return FilterSchema(groups: [FilterGroup(id: "tag", title: "题材", options: options)])
    }

    public func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let text = query.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), url.host != nil {
            guard cursor == nil, let id = try await linkID(url), let row = try await index()[id] else {
                return Page(items: [], next: nil)
            }
            return await summaries([row], nil)
        }
        return try await summaries(index().matching(query), cursor)
    }

    private func page<T: Sendable>(_ items: [T], _ cursor: PageCursor?) -> Page<T> {
        let number = cursor?.pageNumber ?? 1
        guard number > 0, number <= items.count / 24 + 1 else { return Page(items: [], next: nil) }
        let start = (number - 1) * 24
        return Page(items: Array(items.dropFirst(start).prefix(24)),
                    next: start + 24 < items.count ? .page(number + 1) : nil)
    }

    private func summaries(_ rows: [TangxinItem], _ cursor: PageCursor?) async -> Page<MediaSummary> {
        let result = page(rows, cursor)
        let current = await host
        return Page(items: result.items.map { $0.summary(current) }, next: result.next)
    }

    public func recommendations(for detail: MediaDetail) async -> MediaDetail {
        guard let db = try? await index(), let item = db[detail.ref.id] else { return detail }
        var result = detail
        let current = await host
        if result.creators.first?.name == item.artist {
            result.creators[0].avatar = db.preview(item.artist, host: current)
        }
        let others = db.rows.lazy.filter { $0.id != item.id }
        let sameArtist = others.filter { $0.artist == item.artist }.prefix(12).map { $0.summary(current) }
        if !sameArtist.isEmpty {
            result.series = MediaCollection(title: item.artist, kind: "同一博主", items: Array(sameArtist))
            result.seriesList = TangxinIndex.query("artist", item.artist)
        }
        let tags = Set(item.tags)
        result.related = Array(others.filter { $0.artist != item.artist && !tags.isDisjoint(with: $0.tags) }
            .prefix(12).map { $0.summary(current) })
        return result
    }
}
