import FrameCore
import Testing
@testable import FeatureBrowse

private final class TestSource: MediaSource {
    let descriptor: SourceDescriptor
    init(_ id: SourceID) {
        descriptor = SourceDescriptor(id: id, name: id.rawValue, symbol: "book", kinds: [.comic])
    }
    func feed() async throws -> Feed { Feed(sections: []) }
    func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> { Page(items: [], next: nil) }
    func searchSchema() async throws -> FilterSchema { .empty }
    func detail(_ ref: MediaRef) async throws -> MediaDetail { throw SourceError.notFound }
    func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        if descriptor.id == "failed" { throw SourceError.timeout }
        if descriptor.id == "empty" { return Page(items: [], next: nil) }
        let item = MediaSummary(ref: MediaRef(source: descriptor.id, kind: .comic, id: "42"), title: query.keyword)
        return Page(items: [item, item], next: nil)
    }
}

@MainActor
struct AllSourceSearchTests {
    @Test func keepsNonemptyMatchesSeparateAndHandlesPartialErrors() async {
        let search = AllSourceSearch()
        await search.run(["a", "b", "empty", "failed"].map(TestSource.init), keyword: "demo")
        #expect(search.matches.count == 2)
        #expect(search.matches["a"]?.count == 1)
        #expect(search.matches["b"]?.first?.title == "demo")
        #expect(search.errors["failed"] == .timeout)
        #expect(search.pending.isEmpty)
        await search.run([TestSource("empty")], keyword: "none")
        #expect(search.matches.isEmpty)
        #expect(search.errors.isEmpty)
    }
}
