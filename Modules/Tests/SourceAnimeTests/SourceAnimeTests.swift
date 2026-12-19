import Foundation
import Testing
import FrameCore
import FrameNetwork
@testable import SourceAnime

func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "html", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

let base = "https://hanime1.me"

struct HomeParsingTests {
    @Test func rowsBecomeSectionsWithMoreLinks() throws {
        let sections = try HanimeParser.home(fixture("home"), base: base)
        #expect(sections.map(\.title) == ["最新上市", "里番"])
        #expect(sections[0].cards.map(\.code) == ["100001", "100002"])
        let first = sections[0].cards[0]
        #expect(first.title == "Sample One")
        #expect(first.duration == "07:37")
        #expect(first.views == "2.7万次")
        #expect(first.author == "StudioA")
        #expect(first.cover?.absoluteString.hasPrefix("https://vdownload.hembed.com/image/thumbnail/100001l.jpg") == true)

        let more = HanimeFilters.list(title: sections[1].title, items: sections[1].more)
        #expect(more.params == ["genre": "裏番"])
        #expect(HanimeFilters.parameters(more).map { $0.1 } == ["裏番"])
    }
}

struct SearchParsingTests {
    @Test func landscapeResultsSkipAdsAndDuplicates() throws {
        let page = try HanimeParser.search(fixture("search"), base: base, page: 1)
        #expect(page.cards.map(\.code) == ["200001", "200002"])
        #expect(page.cards[0].author == "Peh-koi")
        #expect(page.hasNext)
        let last = try HanimeParser.search(fixture("search"), base: base, page: 48)
        #expect(!last.hasNext)
    }

    @Test func portraitResults() throws {
        let page = try HanimeParser.search(fixture("search-portrait"), base: base, page: 2)
        #expect(page.cards.map(\.code) == ["300001"])
        #expect(page.cards[0].title == "Portrait Title")
        #expect(page.cards[0].cover?.absoluteString.contains("/image/cover/300001.jpg") == true)
        #expect(!page.hasNext)
    }

    @Test func tagGroupsFromPicker() throws {
        let groups = try HanimeParser.tagGroups(fixture("search"))
        #expect(groups.map(\.title) == ["影片属性", "人物关系"])
        #expect(groups[0].options.map { $0.0 } == ["無碼", "中文字幕"])
        #expect(groups[0].options.map { $0.1 } == ["无码", "中文字幕"])
    }

    @Test func searchParametersEncodeTagsAndPlus() throws {
        let query = SearchQuery(keyword: " NTR ", selections: [
            "genre": ["裏番"], "duration": ["1 分鐘 +"], "sort": [""],
            "tags:影片属性": ["無碼"], "tags:人物关系": ["人妻", "無碼"],
        ])
        let items = HanimeFilters.parameters(query)
        #expect(items.map { $0.0 } == ["query", "genre", "duration", "tags[]", "tags[]"])
        #expect(items.filter { $0.0 == "tags[]" }.map { $0.1 } == ["人妻", "無碼"])
        let url = try HanimeClient.url(host: "hanime1.me", path: "/search", query: items)
        #expect(url.absoluteString.contains("duration=1%20%E5%88%86%E9%90%98%20%2B"))
        #expect(url.absoluteString.contains("tags%5B%5D="))
    }

    @Test func listFiltersLeaveOutFixedParameters() {
        let ranking = HanimeFilters.catalog[0]
        #expect(!HanimeFilters.filters(for: ranking).groups.contains { $0.id == "sort" })
        let genre = HanimeFilters.catalog.first { $0.params["genre"] == "MMD" }!
        let ids = HanimeFilters.filters(for: genre).groups.map(\.id)
        #expect(!ids.contains("genre"))
        #expect(ids.contains("sort"))
    }
}

struct CommentParsingTests {
    func json(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func commentsWithReplyCounts() throws {
        let html = try HanimeParser.commentsHTML(json("comments"), key: "comments")
        let comments = try HanimeParser.comments(html, base: base)
        #expect(comments.map(\.author) == ["甲用户", "乙用户"])
        #expect(comments.map(\.id) == ["9001", "9002"])
        #expect(comments[0].content == "第一条评论")
        #expect(comments[0].date == "2 天前")
        #expect(comments[0].likes == 12)
        #expect(comments[0].replyCount == 3)
        #expect(comments[0].avatar?.lastPathComponent == "u1.jpg")
        #expect(comments[1].replyCount == 0)
        #expect(comments[1].avatar?.lastPathComponent == "u2.jpg")
    }

    /// Current markup (2026-12): one `.comment-item-block` per comment.
    @Test func commentBlocks() throws {
        let html = try HanimeParser.commentsHTML(json("comments-blocks"), key: "comments")
        let comments = try HanimeParser.comments(html, base: base)
        #expect(comments.map(\.author) == ["甲用户", "乙用户"])
        #expect(comments.map(\.id) == ["193343", "187201"])
        #expect(comments.map(\.date) == ["1年前", "1年前"])
        #expect(comments.map(\.content) == ["第一条评论", "多久?"])
        #expect(comments.map(\.likes) == [9, 0])
        #expect(comments.map(\.replyCount) == [1, 0])
        #expect(comments[0].avatar?.lastPathComponent == "193343.jpg")
    }

    @Test func replies() throws {
        let html = try HanimeParser.commentsHTML(json("replies"), key: "replies")
        let replies = try HanimeParser.replies(html, base: base)
        #expect(replies.map(\.author) == ["丙用户", "丁用户"])
        #expect(replies.map(\.content) == ["回复一", "回复二"])
        #expect(replies[1].avatar?.lastPathComponent == "u4.jpg")
    }

    @Test func coverShapeFollowsImagePath() throws {
        let portrait = try HanimeParser.search(fixture("search-portrait"), base: base, page: 1).cards.map(HanimeMapping.summary)
        #expect(portrait.first?.coverShape == .portrait)
        let landscape = try HanimeParser.search(fixture("search"), base: base, page: 1).cards.map(HanimeMapping.summary)
        #expect(landscape.first?.coverShape == .landscape)
    }
}

struct WatchParsingTests {
    @Test func detailFieldsAndSeries() throws {
        let video = try HanimeParser.video(fixture("watch"), base: base, code: "409204")
        #expect(video.title == "[中字后补] 中文标题 1")
        #expect(video.originalTitle == "Original Title 第1話")
        #expect(video.description?.contains("第一行简介") == true)
        #expect(video.artist == "鈴木みら乃")
        #expect(video.genre == "裏番")
        #expect(video.views == "152.9万次")
        #expect(video.date == "2026-12-05")
        #expect(video.tags.map(\.title) == ["出轨", "Hololive"])
        #expect(video.tags[0].query?.selections["tags"] == ["出軌"])
        #expect(video.tags[1].query?.keyword == "Hololive")
        #expect(video.playlistTitle == "系列名")
        #expect(video.playlist.map(\.code) == ["409204", "409300"])
        #expect(video.related.map(\.code) == ["405398", "409300"])

        let detail = HanimeMapping.detail(video, ref: HanimeMapping.ref("409204"))
        #expect(detail.units.count == 1)
        #expect(detail.units[0].ref.id == "409204")
        #expect(detail.related.map(\.ref.id) == ["405398"])
        #expect(detail.series?.title == "系列名")
        #expect(detail.series?.kind == "清單")
        #expect(detail.series?.items.map(\.ref.id) == ["409204", "409300"])
        #expect(detail.originalTitle == "Original Title 第1話")
        #expect(detail.description?.contains("Original Title") == false)
        #expect(detail.webURL?.absoluteString == "https://hanime1.me/watch?v=409204")
        #expect(detail.summary.coverShape == .landscape)
        #expect(detail.creators.first?.role == "里番")
        #expect(detail.creators.first?.avatar?.url.absoluteString.contains("artist_avatar_default") == true)
        #expect(detail.tags.first?.title == "里番")
        #expect(detail.tags.first?.query?.selections["genre"] == ["裏番"])
        #expect(detail.creators.map(\.name) == ["鈴木みら乃"])
        #expect(detail.summary.badges == ["1080p"])
    }

    @Test func streamsSortedWithExpiry() throws {
        let video = try HanimeParser.video(fixture("watch"), base: base, code: "409204")
        let streams = HanimeMapping.streams(video.sources)
        #expect(streams.variants.map(\.label) == ["1080p", "720p", "480p"])
        #expect(streams.preferred?.label == "1080p")
        #expect(streams.variants.allSatisfy { $0.format == .mp4 })
        #expect(streams.variants[0].expiresAt == Date(timeIntervalSince1970: 1_797_037_263))
        #expect(streams.variants[0].headers["Referer"] == "https://hanime1.me/")
    }

    @Test func scriptSourceFallback() throws {
        let video = try HanimeParser.video(fixture("watch-script-source"), base: base, code: "500001")
        #expect(video.title == "Script Only")
        let streams = HanimeMapping.streams(video.sources)
        #expect(streams.variants.count == 1)
        #expect(streams.variants[0].format == .hls)
        #expect(streams.variants[0].label == "自动")
    }

    @Test func videoCodes() {
        #expect(HanimeSource.videoCode("https://hanime1.me/watch?v=409710") == "409710")
        #expect(HanimeSource.videoCode("v=244") == "244")
        #expect(HanimeSource.videoCode("409710") == "409710")
        #expect(HanimeSource.videoCode("2025") == nil)
        #expect(HanimeSource.videoCode("NTR") == nil)
    }
}

struct CloudflareTests {
    @Test func challengeAndBlockAreTold() throws {
        #expect(HanimeParser.cloudflare(try fixture("cloudflare-challenge")) == .challenge)
        #expect(HanimeParser.cloudflare(try fixture("cloudflare-blocked")) == .blocked)
        // Real pages carry Cloudflare's probe script; that is not a challenge.
        #expect(HanimeParser.cloudflare(try fixture("home")) == nil)
    }

    @Test func challengeSolvingAcceptsOnlySiteCookies() throws {
        let jar = CookieJar()
        let source = HanimeSource(http: HTTPClient(cookies: jar))
        #expect(source.isChallengePage(try fixture("cloudflare-challenge")))
        #expect(!source.isChallengePage(try fixture("home")))
        func cookie(_ name: String, _ domain: String) -> HTTPCookie {
            HTTPCookie(properties: [.name: name, .value: "v", .domain: domain, .path: "/"])!
        }
        source.acceptChallengeCookies([cookie("cf_clearance", ".hanime1.me"), cookie("other", ".example.com")])
        #expect(jar.header(for: URL(string: "https://hanime1.me/search")!) == "cf_clearance=v")
        #expect(jar.header(for: URL(string: "https://example.com/")!) == nil)
    }

    @Test func statusErrorsMapToSourceErrors() throws {
        let url = URL(string: "https://hanime1.me/")!
        let challenge = HTTPStatusError(status: 403, body: Data(try fixture("cloudflare-challenge").utf8))
        #expect(HanimeClient.map(challenge, url: url) as? SourceError == .needsChallenge(url))
        let blocked = HTTPStatusError(status: 403, body: Data(try fixture("cloudflare-blocked").utf8))
        if case .site = HanimeClient.map(blocked, url: url) as? SourceError {} else { Issue.record("expected .site") }
        #expect(HanimeClient.map(HTTPStatusError(status: 404), url: url) as? SourceError == .notFound)
    }
}

struct DetailStreamTests {
    @Test func reusedOnceForTheSameEpisodeBeforeExpiry() async throws {
        let video = try HanimeParser.video(fixture("watch"), base: base, code: "409204")
        let streams = HanimeMapping.streams(video.sources)
        let unit = UnitRef(media: HanimeMapping.ref(video.code), id: video.code)
        let other = UnitRef(media: HanimeMapping.ref("409300"), id: "409300")
        let now = try #require(streams.preferred?.expiresAt).addingTimeInterval(-120)
        let cache = DetailStreams()
        await cache.store(streams, for: unit, now: now)
        #expect(await cache.take(for: other, now: now) == nil)
        let hit = await cache.take(for: unit, now: now)
        #expect(hit?.variants == streams.variants)
        #expect(await cache.take(for: unit, now: now) == nil)
        await cache.store(streams, for: unit, now: now)
        #expect(await cache.take(for: unit, now: now.addingTimeInterval(61)) == nil)
        let nearExpiry = now.addingTimeInterval(100)
        await cache.store(streams, for: unit, now: nearExpiry)
        #expect(await cache.take(for: unit, now: nearExpiry) == nil)
    }
}
