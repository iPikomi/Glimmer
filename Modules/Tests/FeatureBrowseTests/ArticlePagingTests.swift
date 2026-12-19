import FrameCore
import Testing
@testable import FeatureBrowse

private final class NewsSource: MediaSource {
    let descriptor = SourceDescriptor(id: "news", name: "测试", symbol: "newspaper", kinds: [.article])
    func feed() async throws -> Feed { Feed(sections: []) }
    func detail(_ ref: MediaRef) async throws -> MediaDetail { throw SourceError.notFound }
    func searchSchema() async throws -> FilterSchema { .empty }
    func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> { throw SourceError.notFound }

    func article(_ id: Int) -> MediaSummary {
        MediaSummary(ref: MediaRef(source: descriptor.id, kind: .article, id: String(id)), title: "文章 \(id)")
    }

    func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        switch (query.id, cursor?.pageNumber) {
        case ("latest", 2): Page(items: [article(1), article(2)], next: .page(3))
        case ("latest", 3): Page(items: [article(3), article(4), article(5)], next: nil)
        case ("topic", nil): Page(items: [article(1), article(6)], next: nil)
        default: throw SourceError.notFound
        }
    }
}

@MainActor @Test func timelineResumesAndSkipsPagesAlreadyFeatured() async {
    let source = NewsSource()
    let edition = ArticleFeed(focus: [source.article(1)], shortcuts: [],
                              trending: FeedSection(id: "hot", title: "", items: [source.article(2)]),
                              suggestions: [source.article(3)], topics: [], latest: ListQuery(id: "latest"),
                              firstPage: Page(items: [source.article(4)], next: .page(2)))
    let all = ArticlePaging.paginator(edition: edition, source: source, topic: nil)
    await all.loadIfNeeded()
    #expect(all.items.map(\.ref.id) == ["4"])
    await all.loadMore()
    #expect(all.items.map(\.ref.id) == ["4", "5"])
    #expect(!all.hasMore)
    let filtered = ArticlePaging.paginator(edition: edition, source: source, topic: ListQuery(id: "topic"))
    await filtered.loadIfNeeded()
    #expect(filtered.items.map(\.ref.id) == ["6"])
}
