import Foundation
import FrameCore
import FrameNetwork
import Testing
@testable import SourceTangxin

private final class Fixture: URLProtocol, @unchecked Sendable {
    static let search = #"<div id="search" data-index="/search-index.json?v=demo" data-media-base="https://t.5gcdn.xyz/videos"></div>"#
    static let video = """
    <script type="application/ld+json">{"@type":"BreadcrumbList"}</script>
    <script type="application/ld+json">
    {"@type":"VideoObject","name":"旅行 1","duration":"PT1H2M3S","keywords":"山, 湖, 山",
     "creator":{"name":"Demo"},"contentUrl":"https://t.5gcdn.xyz/videos/001/index.m3u8"}
    </script>
    """
    static var records: Data {
        let rows: [[Any]] = (1...26).map { i in
            [String(format: "%03d", i), "旅行 \(i)", i < 26 ? "Demo" : "Other", ["山","湖"], "1:20", ""]
        }
        return try! JSONSerialization.data(withJSONObject: rows)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let data: Data
        switch url.path {
        case "/artists":
            data = Data(#"<a class="artist-card" href="/artists/Demo/"><div class="artist-avatar"><img src="/avatars/Demo.webp"></div></a>"#.utf8)
        case "/search": data = Data(Self.search.utf8)
        case "/search-index.json": data = Self.records
        case "/v/001", "/videos/legacy": data = Data(Self.video.utf8)
        case "/": data = Data(#"<section class="section"><article class="card"><h3 class="title"><a href="/v/001/">1</a></h3></article></section>"#.utf8)
        default: client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                              headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct TangxinTests {
    private func source() -> TangxinSource {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        return TangxinSource(http: HTTPClient(configuration: config), cacheURL: nil)
    }

    @Test func catalogAndFilters() async throws {
        let source = source()
        let home = try await source.feed()
        #expect(home.sections.map(\.id) == ["featured", "latest", "random"])
        let first = try await source.search(SearchQuery(keyword: "Ｄｅｍｏ 湖"), cursor: nil)
        #expect(first.items.count == 24)
        #expect(first.items.first?.cover?.url.absoluteString == "https://t.5gcdn.xyz/videos/001/cover.jpg")
        let last = try await source.search(SearchQuery(keyword: "demo 湖"), cursor: first.next)
        #expect(last.items.count == 1 && last.next == nil)
        let empty = try await source.search(SearchQuery(keyword: "旅行", selections: ["tag": ["云"]]), cursor: nil)
        #expect(empty.items.isEmpty)
        let artists = try await source.directory(ListQuery(id: "artists"), cursor: nil)
        let query = try #require(artists.items.first?.query)
        #expect(source.creatorKey(for: query) == "Demo")
        #expect(try await source.list(query, cursor: .page(2)).items.count == 1)
        #expect(try await source.searchCreators("OTHER").items.count == 1)
    }

    @Test func legacyAndCurrentLinksUseOneIdentity() async throws {
        let source = source()
        _ = try await source.select("tangxin01.xyz")
        for link in ["tangxinvlog.pro/videos/legacy/", "tangxinvlog.app/v/001/", "tangxin01.xyz/zh-tw/v/001/"] {
            let page = try await source.search(SearchQuery(keyword: "https://" + link), cursor: nil)
            let ref = try #require(page.items.first?.ref)
            #expect(ref.key == "tangxin:video:001")
            let detail = try await source.detail(ref)
            #expect(detail.summary.cornerLabel == "62:03")
            #expect(detail.tags.map(\.title) == ["山","湖"])
            let updated = await source.recommendations(for: detail)
            #expect(updated.series?.items.count == 12 && updated.related.count == 1)
            let unit = try #require(detail.units.first?.ref)
            let stream = try await source.streams(unit).preferred
            #expect(stream?.format == .hls)
            #expect(stream?.headers["Referer"] == "https://tangxin01.xyz/")
            #expect(try await source.streams(unit).preferred == stream)
        }
    }

    @Test func rejectsUnexpectedURLs() async throws {
        let wrong = Fixture.video.replacingOccurrences(of: "t.5gcdn.xyz", with: "t.5gcdn.xyz.invalid")
        #expect(throws: SourceError.self) { try TangxinVideo.parse(Data(wrong.utf8)) }
        #expect(throws: SourceError.self) {
            try TangxinIndex.indexPath(Fixture.search.replacingOccurrences(of: "/search-index", with: "//other.example/search-index"))
        }
        await #expect(throws: SourceError.self) { try await source().select("other.example") }
        await #expect(throws: SourceError.self) {
            try await source().detail(MediaRef(source: "tangxin", kind: .video, id: "../"))
        }
    }

    @Test func invalidUpdateKeepsLastGoodSnapshot() async throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try await TangxinCache(file: file).get { path in
            path == "/search/" ? Data(Fixture.search.utf8) : Fixture.records
        }
        let second = try await TangxinCache(file: file).get { path in
            path == "/search/" ? Data(Fixture.search.replacingOccurrences(of: "demo", with: "other").utf8) : Data("[]".utf8)
        }
        #expect(second.version == first.version && second.rows.count == 26)
    }

    @Test func skipsMalformedAndRepeatedRecords() throws {
        let rows: [[Any]] = [
            ["001", "旅行 1", "Demo", ["山"], "1:20", ""],
            ["001", "重复", "Demo", ["山"], "1:20", ""],
            ["002", "", "Demo", ["山"], "1:20", ""],
            ["bad id!", "旅行 3", "Demo", ["山"], "1:20", ""],
            ["005", "旅行 5", "Other", ["湖"], "2:00", ""],
            ["006", "旅行 6", "Other", ["湖"], "2:00", ""],
        ]
        let index = try TangxinIndex(data: try JSONSerialization.data(withJSONObject: rows), version: "v")
        #expect(index.rows.map(\.id) == ["001", "005", "006"])
        #expect(index["001"]?.title == "旅行 1")
        let broken: [[Any]] = [["001", "旅行 1", "Demo", ["山"], "1:20", ""], ["x"], ["y"]]
        #expect(throws: SourceError.self) {
            try TangxinIndex(data: try JSONSerialization.data(withJSONObject: broken), version: "v")
        }
    }
}

extension TangxinTests {
    @Test func portraitsAndWorkPreviews() async throws {
        let source = source()
        let artists = try await source.directory(ListQuery(id: "artists"), cursor: nil)
        let first = try #require(artists.items.first)
        let portrait = await source.portrait(for: first.query)
        #expect(portrait?.url.absoluteString == "https://tangxinvlog.pro/avatars/Demo.webp")
        #expect(first.image?.url.path == "/videos/001/cover.jpg")
        #expect(first.image?.headers["Referer"] == "https://tangxinvlog.app/")
        let result = try await source.searchCreators("other")
        let other = try #require(result.items.first)
        #expect(await source.portrait(for: other.query) == nil)
        #expect(other.image?.url.path == "/videos/026/cover.jpg")
        let tags = try await source.directory(ListQuery(id: "tags"), cursor: nil)
        #expect(tags.items.allSatisfy { $0.image == nil })
        let detail = try await source.detail(MediaRef(source: "tangxin", kind: .video, id: "001"))
        let creator = try #require(detail.creators.first)
        #expect(creator.avatar == first.image && creator.list == first.query)
    }

    @Test func usesVerifiedSlugsAndRejectsUnrelatedImages() throws {
        let html = """
        <a class="artist-card" href="/artists/Nana/"><div class="artist-avatar"><img src="/avatars/Nana.webp"></div></a>
        <a class="artist-card" href="/artists/%E8%8B%8F%E7%95%85/"><div class="artist-avatar"><img src="/avatars/苏畅.webp"></div></a>
        <a class="artist-card" href="/artists/Bad/"><div class="artist-avatar"><img src="https://other.test/avatars/Bad.webp"></div></a>
        <a class="artist-card" href="/artists/Wrong/"><div class="artist-avatar"><img src="/avatars/Nana.webp"></div></a>
        """
        let requests = try TangxinPortraits.parse(Data(html.utf8))
        #expect(requests.count == 2)
        #expect(requests["Nana_taipei"]?.url.lastPathComponent == "Nana.webp")
        #expect(requests["我是苏畅"]?.url.lastPathComponent == "苏畅.webp")
    }

    @Test func portraitCacheMergesRequestsAndHandlesFailure() async {
        let cache = TangxinPortraits()
        let html = #"<a class="artist-card" href="/artists/Demo/"><div class="artist-avatar"><img src="/avatars/Demo.webp"></div></a>"#
        let first = await cache.lookup("Demo") { Data(html.utf8) }
        let next = await cache.lookup("Demo") { Issue.record("Unexpected second fetch"); return Data() }
        #expect(first != nil && next == first)
        let absent = await TangxinPortraits().lookup("Demo") { throw SourceError.offline }
        #expect(absent == nil)
    }
}
