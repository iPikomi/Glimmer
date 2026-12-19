import Foundation
import Testing
import FrameCore
@testable import SourceMock

struct MockSourceTests {
    let source = MockSource(artworkDirectory: FileManager.default.temporaryDirectory.appending(path: "MockSourceTests-\(UUID().uuidString)"))

    func ref(_ id: String, _ kind: MediaKind) -> MediaRef { MediaRef(source: MockSource.id, kind: kind, id: id) }

    @Test func feedHasVideosAndComic() async throws {
        let feed = try await source.feed()
        #expect(feed.sections.flatMap(\.items).count == 3)
        #expect(feed.sections.flatMap(\.items).allSatisfy { $0.cover?.url.isFileURL == true })
    }

    @Test func videoStreamsOfferQualities() async throws {
        let detail = try await source.detail(ref("shorts", .video))
        #expect(detail.units.count == 3)
        let streams = try await source.streams(detail.units[0].ref)
        #expect(streams.variants.map(\.label) == ["1080p", "720p", "360p"])
        #expect(streams.preferred?.label == "720p")
        #expect(streams.variants.allSatisfy { $0.format == .mp4 && $0.expiresAt != nil })
    }

    @Test func hlsWork() async throws {
        let detail = try await source.detail(ref("hls", .video))
        let streams = try await source.streams(detail.units[0].ref)
        #expect(streams.preferred?.format == .hls)
    }

    @Test func comicPagesAreLocalFiles() async throws {
        let detail = try await source.detail(ref("comic", .comic))
        let pages = try await source.pages(detail.units[1].ref).pages
        #expect(pages.count == MockSource.comicPages)
        #expect(pages.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
    }

    @Test func searchAndErrors() async throws {
        #expect(try await source.search(SearchQuery(keyword: "hls"), cursor: nil).items.map(\.ref.id) == ["hls"])
        await #expect(throws: SourceError.self) { try await source.detail(ref("nope", .video)) }
        await #expect(throws: SourceError.self) {
            try await source.streams(UnitRef(media: ref("shorts", .video), id: "missing"))
        }
    }
}
