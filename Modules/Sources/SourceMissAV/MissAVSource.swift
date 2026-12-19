import Foundation
import FrameCore
import FrameNetwork

public final class MissAVSource: VideoProviding, ChallengeSolving {
    public static let id: SourceID = "missav"
    static let hosts = ["missav.ws", "missav.live"]
    private let mirrors = MirrorSet(mirrors: MissAVSource.hosts)
    static let root = URL(string: "https://missav.ws/")!
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    static let mediaHeaders = ["Referer": root.absoluteString, "User-Agent": userAgent]

    public let descriptor = SourceDescriptor(id: MissAVSource.id, name: "极光", symbol: "play.rectangle.fill", kinds: [.video])
    public let catalog = [
        ListQuery(id: "new", title: "最近更新"),
        ListQuery(id: "weekly-hot", title: "本周热门"),
        ListQuery(id: "today-hot", title: "今日热门"),
        ListQuery(id: "monthly-hot", title: "本月热门"),
        ListQuery(id: "release", title: "最新发行"),
        ListQuery(id: "chinese-subtitle", title: "中文字幕"),
    ]
    private let http: HTTPClient
    private let detailStreams = DetailStreams()

    public init(http: HTTPClient = HTTPClient(cookies: CookieJar())) {
        self.http = http
    }

    public func feed() async throws -> Feed {
        async let popular = try? list(catalog[1], cursor: nil)
        var home: MissAVParser.Home
        do {
            home = try await MissAVParser.home(page(Self.root.appendingPathComponent("cn")))
        } catch let error as SourceError where error.isTransient {
            home = MissAVParser.Home()
        }
        if home.recent.isEmpty { home.recent = try await list(catalog[0], cursor: nil).items }
        guard !home.recent.isEmpty else { throw SourceError.parsing("没有找到极光的视频列表") }

        var sections: [FeedSection] = []
        if !home.recommended.isEmpty {
            sections.append(FeedSection(id: "recommended", title: "推荐", items: home.recommended))
        }
        sections.append(FeedSection(id: "new", title: catalog[0].title, items: home.recent, more: catalog[0]))
        if let page = await popular, !page.items.isEmpty {
            sections.append(FeedSection(id: "weekly-hot", title: catalog[1].title, items: page.items, more: catalog[1]))
        }
        if !home.random.isEmpty {
            sections.append(FeedSection(id: "random", title: "随机", items: home.random, batchSize: 6))
        }
        return Feed(sections: sections)
    }

    public func searchSchema() async throws -> FilterSchema { .empty }

    public func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let number = max(1, cursor?.pageNumber ?? 1)
        return try await MissAVParser.listing(page(listURL(query, number: number)), page: number)
    }

    public func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let word = query.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if word.isEmpty { return try await list(catalog[0], cursor: cursor) }
        if let link = URL(string: word), let id = MissAVParser.videoID(link) {
            guard cursor == nil else { return Page(items: [], next: nil) }
            let result = try await detail(Self.ref(id))
            return Page(items: [result.summary], next: nil)
        }

        let number = max(1, cursor?.pageNumber ?? 1)
        let html = try await page(Self.url(["search", word], number: number))
        return try MissAVParser.listing(html, page: number)
    }

    static func ref(_ id: String) -> MediaRef { MediaRef(source: Self.id, kind: .video, id: id) }

    public func detail(_ ref: MediaRef) async throws -> MediaDetail {
        guard ref == Self.ref(ref.id), MissAVParser.validID(ref.id) else { throw SourceError.notFound }
        let url = try Self.url([ref.id])
        let html = try await page(url)
        let detail = try MissAVParser.detail(html, ref: ref, url: url)
        if let unit = detail.units.first {
            await detailStreams.store(MissAVStreams.parse(html), for: unit.ref)
        }
        return detail
    }

    public func streams(_ unit: UnitRef) async throws -> VideoStreams {
        guard unit.media == Self.ref(unit.id), MissAVParser.validID(unit.id) else { throw SourceError.notFound }
        if let cached = await detailStreams.take(for: unit) { return cached }
        let html = try await page(Self.url([unit.id]))
        let streams = MissAVStreams.parse(html)
        guard !streams.variants.isEmpty else { throw SourceError.parsing("极光未提供可播放的 HLS 地址") }
        return streams
    }

    static func url(_ path: [String], number: Int = 1, sort: String? = nil, filter: String? = nil) throws -> URL {
        var components = URLComponents(url: root, resolvingAgainstBaseURL: false)!
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        let parts = try path.map { part -> String in
            guard !part.isEmpty, part != ".", part != "..",
                  let value = part.addingPercentEncoding(withAllowedCharacters: allowed) else { throw SourceError.notFound }
            return value
        }
        components.percentEncodedPath = "/cn/" + parts.joined(separator: "/")
        var query = [URLQueryItem]()
        if let filter, !filter.isEmpty { query.append(URLQueryItem(name: "filters", value: filter)) }
        if let sort, !sort.isEmpty { query.append(URLQueryItem(name: "sort", value: sort)) }
        if number > 1 { query.append(URLQueryItem(name: "page", value: String(number))) }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw SourceError.notFound }
        return url
    }

    func page(_ url: URL) async throws -> String {
        try await mirrors.perform { host in try await self.fetch(url, host: host) }
    }

    private func fetch(_ original: URL, host: String) async throws -> String {
        var components = URLComponents(url: original, resolvingAgainstBaseURL: false)
        components?.host = host
        guard let url = components?.url else { throw SourceError.notFound }
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh-Hans;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await http.data(for: request, retries: 0)
            guard Self.isSiteHost(response.url?.host) else { throw SourceError.site("极光跳转到了未知站点") }
            let html = String(decoding: data, as: UTF8.self)
            if isChallengePage(html) { throw SourceError.needsChallenge(url) }
            return html
        } catch let failure as HTTPStatusError {
            if isChallengePage(String(decoding: failure.body.prefix(100_000), as: UTF8.self)) {
                throw SourceError.needsChallenge(url)
            }
            if failure.status == 404 { throw SourceError.notFound }
            if failure.isTransient { throw failure }
            throw failure.sourceError
        } catch {
            throw mapNetworkError(error)
        }
    }

    /// A mirror, or its www. name that the site may redirect to.
    static func isSiteHost(_ host: String?) -> Bool {
        guard var host = host?.lowercased() else { return false }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return hosts.contains(host)
    }

    public var challengeUserAgent: String { Self.userAgent }

    public func isChallengePage(_ html: String) -> Bool {
        let head = html.prefix(32_768).lowercased()
        return ["<title>just a moment", "_cf_chl_opt", "id=\"challenge-form\"", "id=\"challenge-running\"",
                "<title>请稍候", "<title>請稍候"].contains { head.contains($0) }
    }

    public func acceptChallengeCookies(_ cookies: [HTTPCookie]) {
        http.cookies?.store(cookies.filter {
            Self.hosts.contains($0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")))
        })
    }
}

extension MissAVSource: EndpointProviding {
    public func endpoints() async throws -> EndpointState { await mirrors.state() }

    public func select(_ id: String?) async throws -> EndpointState {
        if let id, !Self.hosts.contains(id) { throw SourceError.notFound }
        await mirrors.select(id)
        return await mirrors.state()
    }

    public func probe() async throws -> EndpointState {
        let url = try Self.url(["new"])
        return await mirrors.probe { host in
            let html = try await self.fetch(url, host: host)
            guard html.contains("thumbnail group") else { throw SourceError.parsing("无效的影片列表") }
        }
    }
}
