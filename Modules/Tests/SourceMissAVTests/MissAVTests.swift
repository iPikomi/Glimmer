import Foundation
import FrameCore
import FrameNetwork
import Testing
@testable import SourceMissAV

struct MissAVTests {
    let card = """
    <div class="thumbnail group">
      <div><a href="https://missav.ws/dm123/cn/demo-001"><img src="data:image/png;base64,AAAA"
        alt="Demo" data-src="https://d.surrit.com/demo-001/cover-t.jpg"></a>
        <a href="/cn/demo-001"><span>1:23:45</span></a></div>
      <div class="truncate"><a class="text-secondary" href="/cn/demo-001">DEMO-001 Title</a></div>
    </div>
    """

    @Test func homepageSeparatesRailsAndIncludesPreloadedRandomItems() throws {
        func video(_ index: Int) -> String {
            card.replacingOccurrences(of: "demo-001", with: "demo-\(index)")
        }
        func group(_ title: String, _ items: String) -> String {
            "<div><div><div><h2>\(title)</h2></div></div><div>\(items)</div></div>"
        }
        let html = group("推荐给你", "<div class='thumbnail'><a href='#'></a></div>")
            + group("新作上市", video(1) + video(2) + video(3))
            + group("最近更新", video(1))
            + group("无码影片", video(4) + video(2))
            + group("随机", video(5) + "<div id='preload_1'>\(video(6))\(video(5))</div>")
        let result = try MissAVParser.home(html)
        #expect(result.recent.map(\.ref.id) == ["demo-1"])
        #expect(result.recommended.map(\.ref.id) == ["demo-4", "demo-2", "demo-3"])
        #expect(result.random.map(\.ref.id).sorted() == ["demo-5", "demo-6"])
    }

    @Test func actressFiltersPreserveSortAndPage() throws {
        let source = MissAVSource()
        var query = ListQuery(id: "actress", params: ["slug": "example", "sort": "views"])
        let groups = source.filters(for: query).groups
        #expect(groups.map(\.id) == ["filters", "sort"])
        let options = try #require(groups.first?.options)
        #expect(options.map(\.title) == ["所有", "单人作品", "多人作品", "中文字幕"])
        #expect(options.map(\.id) == ["", "individual", "multiple", "chinese-subtitle"])
        for option in options.dropFirst() {
            query.params["filters"] = option.id
            #expect(try source.listURL(query, number: 2).query == "filters=\(option.id)&sort=views&page=2")
        }
        query.params["filters"] = ""
        #expect(try source.listURL(query, number: 1).query == "sort=views")
        query.id = "genre"
        query.params["filters"] = "multiple"
        #expect(try source.listURL(query, number: 1).query == "sort=views")
        #expect(source.filters(for: query).groups.map(\.id) == ["sort"])
    }

    @Test func rankingUsesTheMonthChartAndLinksToWorks() throws {
        let source = MissAVSource()
        let query = ListQuery(id: "actresses", params: ["sort": "ranking"])
        #expect(source.filters(for: query).groups.first?.options.map(\.id) == ["videos", "debut", "ranking"])
        #expect(try source.directoryURL(query, number: 1).absoluteString == "https://missav.ws/cn/actresses/ranking")
        let debut = ListQuery(id: "actresses", params: ["sort": "debut"])
        #expect(try source.directoryURL(debut, number: 2).query == "sort=debut&page=2")
        // No choice yet: request the order the filter bar shows as selected.
        #expect(try source.directoryURL(ListQuery(id: "actresses"), number: 1).query == "sort=videos")
        #expect(try source.directoryURL(ListQuery(id: "genres"), number: 1).query == nil)
        #expect(MissAVSource.isSiteHost("www.missav.ws"))
        #expect(MissAVSource.isSiteHost("MISSAV.LIVE"))
        #expect(!MissAVSource.isSiteHost("missav.ws.example.com"))
        #expect(!MissAVSource.isSiteHost(nil))
        let html = """
        <ul><li><div><a href="/cn/actresses/example"><img src="https://d.surrit.com/actress/1.jpg"></a>
        <div><a href="/dm123/cn/actresses/example"><h4>Example</h4><span>第 1 名</span></a></div>
        </div></li></ul>
        """
        let result = try MissAVParser.directory(html, id: query.id, page: 1)
        let entry = try #require(result.items.first)
        #expect(entry.subtitle == "第 1 名")
        #expect(try source.listURL(entry.query, number: 1).path == "/cn/actresses/example")
        #expect(result.next == nil)
    }

    @Test func listingKeepsStableIDsAndPaginates() throws {
        let html = """
        \(card)
        \(card.replacingOccurrences(of: "/dm123/cn", with: "/cn"))
        \(card.replacingOccurrences(of: "missav.ws/dm123/cn/demo-001", with: "ads.invalid/cn/other-001"))
        <div class="thumbnail"><a href="#">Loading</a></div>
        <a href="/dm123/cn/new?page=2">2</a>
        """
        let page = try MissAVParser.listing(html, page: 1)
        #expect(page.items.map(\.ref.id) == ["demo-001"])
        #expect(page.items.first?.badges == ["1:23:45"])
        #expect(page.items.first?.title == "DEMO-001 Title")
        #expect(page.items.first?.cover?.url.lastPathComponent == "cover-t.jpg")
        #expect(page.next == .page(2))
        #expect(try MissAVParser.listing(html, page: 2).next == nil)
        #expect(try MissAVParser.listing("<main></main>", page: 1).items.isEmpty)
    }

    @Test func detailMapsVideoAndExcludesCurrentCard() throws {
        let html = """
        <meta property="og:image" content="https://d.surrit.com/demo-001/cover.jpg">
        <meta property="og:video:release_date" content="2026-12-10">
        <meta property="og:video:duration" content="5025">
        <h1>Demo</h1><video class="player"></video>
        <a href="/cn/actresses/ranking">排行榜</a>
        <nav><a href="/cn/genres/VR">VR</a></nav>
        <div class="text-secondary"><a href="/dm1/cn/actresses/%E4%BA%BA%E7%89%A9">Demo Artist</a></div>
        <div class="text-secondary"><a href="/cn/genres/sample">Sample</a></div>
        \(card)
        \(card.replacingOccurrences(of: "demo-001", with: "demo-002"))
        """
        let ref = MissAVSource.ref("demo-001")
        let detail = try MissAVParser.detail(html, ref: ref, url: MissAVSource.url([ref.id]))
        #expect(detail.summary.title == "Demo")
        #expect(detail.units.first?.ref == UnitRef(media: ref, id: ref.id))
        #expect(detail.creators.map(\.name) == ["Demo Artist"])
        #expect(detail.tags.map(\.title) == ["Sample"])
        let source = MissAVSource()
        var creator = try #require(detail.creators.first?.list)
        creator.params["sort"] = "views"
        let url = try source.listURL(creator, number: 2)
        #expect(url.absoluteString == "https://missav.ws/cn/actresses/%E4%BA%BA%E7%89%A9?sort=views&page=2")
        let tag = try #require(detail.tags.first?.list)
        #expect(try source.listURL(tag, number: 1).path == "/cn/genres/sample")
        #expect(detail.stats.map(\.value) == ["DEMO-001", "2026-12-10", "1:23:45"])
        #expect(detail.related.map(\.ref.id) == ["demo-002"])
    }

    @Test func packedPlayerReadsTheTemplateAndPreservesEmptySlots() throws {
        let html = #"""
        <script>eval(function(p,a,c,k,e,d){}('g=\'8://c.7.6/5-4-3-2-1/f.0\';e=\'8://c.7.6/5-4-3-2-1/d/9.0\';b=\'8://c.7.6/5-4-3-2-1/a/9.0\';',17,17,'m3u8|111111111111|2222|3333|4444|55555555|com|surrit|https|video|1080p|source1280||720p|source842|playlist|source'.split('|'),0,{}))</script>
        """#
        let streams = MissAVStreams.parse(html)
        #expect(streams.variants.map(\.label) == ["自动", "720p", "1080p"])
        let master = try #require(streams.preferred)
        #expect(master.url.absoluteString == "https://c.surrit.com/55555555-4444-3333-2222-111111111111/playlist.m3u8")
        #expect(master.format == .hls)
        #expect(master.headers["Referer"] == "https://missav.ws/")
    }

    @Test func directSourcesExcludeAdsAndPreviews() {
        let html = #"""
        <video><source src="https://ads.invalid/ad.m3u8"></video>
        <script>source = 'https:\/\/surrit.com\/demo\/playlist.m3u8?a=1&amp;b=2';</script>
        <source src="https://surrit.com/demo/preview.m3u8">
        <source src="https://surrit.com/demo/1280x720/video.m3u8">
        """#
        let streams = MissAVStreams.parse(html)
        #expect(streams.variants.map(\.label) == ["自动", "720p"])
        #expect(streams.preferred?.url.query == "a=1&b=2")
        #expect(MissAVStreams.parse("<script>broken</script>").variants.isEmpty)
    }

    @Test func searchPathIsOneEncodedComponent() throws {
        let url = try MissAVSource.url(["search", "中文 A/B+?#"], number: 2)
        #expect(url.absoluteString.hasSuffix("/%E4%B8%AD%E6%96%87%20A%2FB%2B%3F%23?page=2"))
        #expect(MissAVParser.videoID(URL(string: "https://missav.ws/en/DEMO-001?foo=1")!) == "demo-001")
        #expect(MissAVParser.videoID(URL(string: "https://missav.ws/cn/search/test-001")!) == nil)
        #expect(!MissAVParser.validID("../other-001"))
    }

    @Test func directoriesUseSiteSlugsAndDropNavigation() throws {
        let html = """
        <nav><a href="/cn/actresses/ranking">Ranking</a><a href="/cn/genres/VR">VR</a></nav>
        <ul><li><div>
        <a href="/dm234/cn/actresses/original"><img src="https://d.surrit.com/actress/1.jpg"></a>
        <div><a href="/dm234/cn/actresses/original"><h4>Translated</h4><p>86 条影片</p></a></div>
        </div></li></ul>
        <div class="grid">
        <div><a class="text-nord13" href="/dm99/cn/genres/genre-1">Genre</a><p>12 条影片</p></div>
        <div><a class="text-nord13" href="https://example.org/cn/genres/other">Ad</a></div>
        </div>
        <a href="?page=2">Next</a>
        """
        let people = try MissAVParser.directory(html, id: "actresses", page: 1)
        #expect(people.next == .page(2))
        #expect(people.items.first?.image?.url.lastPathComponent == "1.jpg")
        #expect(people.items.first?.subtitle == "86 条影片")
        #expect(people.items.map(\.query) == [ListQuery(id: "actress", title: "Translated", params: ["slug": "original"])])
        let genres = try MissAVParser.directory(html, id: "genres", page: 2)
        #expect(genres.next == nil)
        #expect(genres.items.map(\.query) == [ListQuery(id: "genre", title: "Genre", params: ["slug": "genre-1"])])
    }

    @Test func channelEntriesLeadToLists() async throws {
        let source = MissAVSource()
        for group in ["uncensored", "asia"] {
            let page = try await source.directory(ListQuery(id: group), cursor: nil)
            #expect(!page.items.isEmpty)
            for entry in page.items {
                #expect(try source.listURL(entry.query, number: 1).path == "/cn/" + entry.query.id)
                #expect(source.filters(for: entry.query).groups.first?.id == "sort")
            }
        }
    }

    @Test func versionsUseExactCodeAndHonorLabelsAcrossMirrors() throws {
        let html = ["demo-001", "demo-001-chinese-subtitle", "demo-001-uncensored-leak", "demo-0010"].map {
            card.replacingOccurrences(of: "demo-001", with: $0).replacingOccurrences(of: "missav.ws", with: "missav.live")
        }.joined()
        let all = try MissAVParser.listing(html, page: 1).items
        try #require(all.count == 4)
        let original = MissAVSource.otherVersions(of: all[0].ref, in: all + all)
        #expect(original.compactMap(\.cornerLabel) == ["中文字幕", "无码影片"])
        let sub = MissAVSource.otherVersions(of: all[1].ref, in: all)
        #expect(sub.compactMap(\.cornerLabel) == ["普通版", "无码影片"])
        let badge = card.replacingOccurrences(of: "<span>", with: "<span>英文字幕</span><span>")
        #expect(try MissAVParser.listing(badge, page: 1).items.first?.cornerLabel == "英文字幕")
        #expect(MissAVParser.workID("demo-001-2") == "demo-001-2")
    }

    @Test func actualSeriesIsDistinctFromNumberPrefix() throws {
        let html = """
        <h1>Work</h1><video class="player"></video>
        <div class="text-secondary"><a href="/dm8/cn/series/Series%20One">Series One</a></div>
        <a href="/cn/demo-001-uncensored-leak" role="menuitem">切换无码</a>
        """
        let source = MissAVSource()
        let detail = try MissAVParser.detail(html, ref: MissAVSource.ref("demo-001"), url: MissAVSource.root)
        let series = try #require(detail.seriesList)
        #expect(try source.listURL(series, number: 1).absoluteString == "https://missav.ws/cn/series/Series%20One")
        #expect(detail.otherVersions.first?.cornerLabel == "无码影片")
        #expect(try MissAVParser.directory("<main></main>", id: "actresses", page: 1, searching: true).items.isEmpty)
    }

    @Test func mirrorSelectionOnlyAcceptsKnownDomains() async throws {
        let source = MissAVSource()
        #expect(try await source.endpoints().endpoints.map(\.id) == ["missav.ws", "missav.live"])
        #expect(try await source.select("missav.live").selected == "missav.live")
        #expect(try await source.select(nil).isAutomatic)
        await #expect(throws: SourceError.notFound) { try await source.select("example.org") }
    }

    @Test func challengeCookiesAreIsolated() {
        let jar = CookieJar()
        let source = MissAVSource(http: HTTPClient(cookies: jar))
        #expect(source.isChallengePage("<title>Just a moment...</title>"))
        #expect(!source.isChallengePage("<script src='/cdn-cgi/challenge-platform/scripts/jsd/main.js'></script>"))
        let cookies = [".missav.ws", ".example.com", ".ws"].compactMap { domain in
            HTTPCookie(properties: [.name: "test", .value: "1", .domain: domain, .path: "/"])
        }
        source.acceptChallengeCookies(cookies)
        #expect(jar.all().count == 1)
        #expect(jar.header(for: MissAVSource.root) == "test=1")
    }
}

/// Opt in locally. The public site may require the interactive verification sheet.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_MISSAV_LIVE"] == "1"))
struct MissAVLiveTests {
    @Test func browseSearchAndResolve() async throws {
        let source = MissAVSource()
        let feed = try await source.feed()
        let first = try #require(feed.sections.first?.items.first)
        let next = try await source.list(source.catalog[0], cursor: .page(2))
        #expect(!next.items.isEmpty)
        let results = try await source.search(SearchQuery(keyword: first.ref.id), cursor: nil)
        #expect(!results.items.isEmpty)
        let detail = try await source.detail(first.ref)
        let unit = try #require(detail.units.first)
        let streams = try await source.streams(unit.ref)
        #expect(streams.preferred?.format == .hls)
    }
}
