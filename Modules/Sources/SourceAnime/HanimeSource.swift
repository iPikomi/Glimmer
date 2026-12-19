import Foundation
import FrameCore
import FrameNetwork

/// The 月晕 anime source. It reads the site's public web pages; nothing here needs an
/// account. All site knowledge (addresses, selectors, parameters) lives in this module.
public final class HanimeSource: VideoProviding, ListFiltering, EndpointProviding, ChallengeSolving, @unchecked Sendable {
    // @unchecked: all stored properties are immutable and Sendable.
    public static let id: SourceID = "hanime"

    let client: HanimeClient
    private let detailStreams = DetailStreams()

    public init(http: HTTPClient = HTTPClient(cookies: CookieJar())) {
        client = HanimeClient(http: http)
    }

    public let descriptor = SourceDescriptor(id: HanimeSource.id, name: "月晕", symbol: "moon.stars", kinds: [.video])

    // MARK: MediaSource

    public func feed() async throws -> Feed {
        let html = try await client.page("/")
        let base = await baseURL()
        let sections = try HanimeParser.home(html, base: base)
        return Feed(sections: sections.enumerated().map { index, section in
            FeedSection(id: "\(index)-\(section.title)", title: section.title, items: section.cards.map(summary),
                        more: section.more.isEmpty ? nil : HanimeFilters.list(title: section.title, items: section.more))
        })
    }

    public func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        guard query.id == HanimeFilters.searchList else { throw SourceError.notFound }
        return try await searchPage(HanimeFilters.parameters(query), cursor: cursor)
    }

    /// Genre, sort, date and duration. The site's tag groups (`HanimeParser.tagGroups`) are
    /// left out until the search page has a picker suited to hundreds of tags; tapping a tag on
    /// a detail page still searches by it.
    public func searchSchema() async throws -> FilterSchema { HanimeFilters.searchSchema(tagGroups: []) }

    public func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let keyword = query.keyword.trimmingCharacters(in: .whitespaces)
        if cursor == nil, let code = Self.videoCode(keyword), let detail = try? await detail(ref(code)) {
            return Page(items: [detail.summary], next: nil)
        }
        return try await searchPage(HanimeFilters.parameters(query), cursor: cursor)
    }

    public func detail(_ ref: MediaRef) async throws -> MediaDetail {
        let video = try await video(ref.id)
        let detail = HanimeMapping.detail(video, ref: ref)
        if let unit = detail.units.first {
            await detailStreams.store(HanimeMapping.streams(video.sources), for: unit.ref)
        }
        return detail
    }

    // MARK: VideoProviding

    public func streams(_ unit: UnitRef) async throws -> VideoStreams {
        if let streams = await detailStreams.take(for: unit) { return streams }
        let video = try await video(unit.id)
        let streams = HanimeMapping.streams(video.sources)
        guard !streams.variants.isEmpty else { throw SourceError.parsing("没有找到播放地址") }
        return streams
    }

    // MARK: ListFiltering

    public var catalog: [ListQuery] { HanimeFilters.catalog }

    public func filters(for query: ListQuery) -> FilterSchema { HanimeFilters.filters(for: query) }

    // MARK: EndpointProviding

    public func endpoints() async throws -> EndpointState { await client.mirrors.state() }

    public func select(_ id: String?) async throws -> EndpointState {
        await client.mirrors.select(id)
        return await client.mirrors.state()
    }

    public func probe() async throws -> EndpointState {
        let client = self.client
        return await client.mirrors.probe { host in try await client.check(host) }
    }

    // MARK: ChallengeSolving

    public var challengeUserAgent: String { HanimeDefaults.userAgent }

    public func isChallengePage(_ html: String) -> Bool {
        // A page is done once it is no longer the check; a block page also counts as done,
        // the next request then reports the block.
        HanimeParser.cloudflare(html) == .challenge
    }

    public func acceptChallengeCookies(_ cookies: [HTTPCookie]) {
        let sites = cookies.filter { cookie in
            HanimeDefaults.hosts.contains { host in
                let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return host == domain || host.hasSuffix("." + domain)
            }
        }
        client.http.cookies?.store(sites)
    }

    // MARK: Helpers

    func video(_ code: String) async throws -> HanimeParser.Video {
        guard Self.isCode(code) else { throw SourceError.notFound }
        let html = try await client.page("/watch", query: [("v", code)])
        return try HanimeParser.video(html, base: await baseURL(), code: code)
    }

    func searchPage(_ parameters: [(String, String)], cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let page = cursor?.pageNumber ?? 1
        let html = try await client.page("/search", query: parameters + (page > 1 ? [("page", String(page))] : []))
        let result = try HanimeParser.search(html, base: await baseURL(), page: page)
        return Page(items: result.cards.map(summary), next: result.hasNext ? .page(page + 1) : nil)
    }

    func summary(_ card: HanimeParser.Card) -> MediaSummary {
        HanimeMapping.summary(card)
    }

    func ref(_ code: String) -> MediaRef { HanimeMapping.ref(code) }

    func baseURL() async -> String {
        "https://" + (await client.mirrors.candidates().first ?? HanimeDefaults.hosts[0])
    }

    /// A watch link, "v=409710" or a bare number of five or more digits → "409710".
    /// Shorter bare numbers are searched as keywords (years, episode numbers…).
    static func videoCode(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let code = HanimeParser.code(text.hasPrefix("v=") ? "?" + text : text) { return code }
        return text.count >= 5 && text.count <= 9 && text.allSatisfy({ $0.isASCII && $0.isNumber }) ? text : nil
    }

    static func isCode(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 9 && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
