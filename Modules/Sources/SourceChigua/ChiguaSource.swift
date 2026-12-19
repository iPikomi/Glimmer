import Foundation
import FrameCore
import FrameNetwork

public final class ChiguaSource: VideoProviding, DirectoryProviding, EndpointProviding, MediaLinkProviding {
    public static let id: SourceID = "chigua"
    public let descriptor = SourceDescriptor(id: id, name: "掠影", symbol: "newspaper.fill", kinds: [.article])
    static let root = URL(string: "https://chigua.com/")!
    let routes: ChiguaRoutes
    private let clips = ClipCache()
    private let covers = ArticleCovers()

    public init(http: HTTPClient = HTTPClient(configuration: .ephemeral, cookies: CookieJar())) {
        routes = ChiguaRoutes(http: http)
    }

    static func ref(_ id: String) -> MediaRef { MediaRef(source: Self.id, kind: .article, id: id) }

    static func articleID(_ url: URL) -> String? {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), ChiguaRoutes.trusted(host),
              let match = url.path.wholeMatch(of: #/\/archives\/([0-9]{1,18})\/?/#) else { return nil }
        return String(match.1)
    }

    public func reference(for url: URL) -> MediaRef? { Self.articleID(url).map(Self.ref) }

    public let catalog = [ChiguaHome.latest, ChiguaHome.hot, ChiguaHome.chart]
    public let directories = [BrowseDirectory("categories", title: "全部分类", symbol: "square.grid.2x2.fill")]
    public func filters(for query: ListQuery) -> FilterSchema { .empty }
    public func searchSchema() async throws -> FilterSchema { .empty }

    public func directory(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<BrowseEntry> {
        guard query.id == "categories", cursor == nil else { return Page(items: [], next: nil) }
        return try await routes.load("/") { Page(items: try ChiguaParser.categories($0), next: nil) }
    }

    public func feed() async throws -> Feed {
        let (front, categories) = try await routes.load("/") { html in
            let front = try ChiguaParser.listing(html, prefix: "/page/", number: 1)
            return (front, (try? ChiguaParser.categories(html)) ?? [])
        }
        await covers.remember(front.items)
        return ChiguaHome.feed(front, categories: categories, directory: directories[0])
    }

    public func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        if query.id == "latest" { return try await listing("/", cursor) }
        guard query.id == "category", let slug = query.params["slug"],
              ChiguaParser.validSlug(slug) else { throw SourceError.notFound }
        return try await listing("/category/\(slug)/", cursor)
    }

    public func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let keyword = query.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: keyword), let ref = reference(for: url) {
            guard cursor == nil else { return Page(items: [], next: nil) }
            return Page(items: [try await detail(ref).summary], next: nil)
        }
        guard !keyword.isEmpty, keyword != ".", keyword != "..", keyword.count <= 150,
              let term = keyword.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return Page(items: [], next: nil) }
        return try await listing("/search/\(term)/", cursor)
    }

    private func listing(_ base: String, _ cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let n = cursor?.pageNumber ?? 1
        guard (1...100000).contains(n) else { throw SourceError.notFound }
        let prefix = base == "/" ? "/page/" : base
        let page = try await routes.load(n == 1 ? base : prefix + "\(n)/") {
            try ChiguaParser.listing($0, prefix: prefix, number: n)
        }
        await covers.remember(page.items)
        return page
    }

    public func detail(_ ref: MediaRef) async throws -> MediaDetail {
        guard ref == Self.ref(ref.id), ref.id.wholeMatch(of: /[0-9]{1,18}/) != nil else { throw SourceError.notFound }
        let result = try await routes.load("/archives/\(ref.id)/") {
            try ChiguaParser.article($0, ref: ref)
        }
        await clips.store(result.streams, for: ref)
        var detail = result.detail
        detail.related = await covers.fillKnown(detail.related)
        return detail
    }

    public func streams(_ unit: UnitRef) async throws -> VideoStreams {
        if let stored = await clips.take(unit) { return stored }
        _ = try await detail(unit.media)
        guard let fresh = await clips.take(unit) else { throw SourceError.site("视频已失效，请刷新文章") }
        return fresh
    }

    public func endpoints() async throws -> EndpointState { await routes.endpoints() }
    public func select(_ id: String?) async throws -> EndpointState { try await routes.select(id) }
    public func probe() async throws -> EndpointState { await routes.endpoints(force: true) }
}

/// Single-use links, separately for every clip. A playback retry reloads the article.
private actor ClipCache {
    private var entries: [UnitRef: (VideoStreams, Date)] = [:]
    func store(_ streams: [UnitRef: VideoStreams], for ref: MediaRef) {
        entries = entries.filter { $0.key.media != ref && $0.value.1 > .now }
        if entries.count > 128 { entries.removeAll() }
        for (key, value) in streams { entries[key] = (value, Date().addingTimeInterval(60)) }
    }
    func take(_ key: UnitRef) -> VideoStreams? {
        guard let (streams, end) = entries.removeValue(forKey: key), end > .now else { return nil }
        return streams
    }
}

extension ChiguaSource: RelatedCoverProviding {
    public func relatedCover(for ref: MediaRef) async -> ImageRequest? {
        guard ref == Self.ref(ref.id), ref.id.wholeMatch(of: /[0-9]{1,18}/) != nil else { return nil }
        if let known = await covers.lookup(ref) { return known }
        // Parse just this target. Do not open the detail UI, change playback
        // handoffs, or recursively fetch any recommendations on that page.
        let cover = try? await routes.load("/archives/\(ref.id)/") { html -> ImageRequest? in
            // A missing thumbnail must not invalidate a working route.
            guard let article = try? ChiguaParser.article(html, ref: ref) else { return nil }
            if let image = article.detail.summary.cover { return image }
            for block in article.detail.article?.blocks ?? [] {
                if case let .video(_, poster?) = block.content { return poster }
            }
            return nil
        }
        if let cover { await covers.store(cover, for: ref) }
        return cover
    }
}

/// Only cache image requests. The image pipeline already stores their data.
private actor ArticleCovers {
    private var known: [MediaRef: ImageRequest] = [:]

    func lookup(_ ref: MediaRef) -> ImageRequest? { known[ref] }

    func store(_ cover: ImageRequest, for ref: MediaRef) {
        if known.count >= 512, known[ref] == nil, let key = known.keys.first { known[key] = nil }
        known[ref] = cover
    }

    func remember(_ items: [MediaSummary]) {
        for item in items {
            if let cover = item.cover { store(cover, for: item.ref) }
        }
    }

    func fillKnown(_ items: [MediaSummary]) -> [MediaSummary] {
        items.map { item in
            var result = item
            if result.cover == nil { result.cover = known[item.ref] }
            return result
        }
    }
}
