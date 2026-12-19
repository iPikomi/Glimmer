import Foundation
import Testing
import FrameCore
@testable import FrameImages

struct VideoPosterTests {
    static let sample = ProcessInfo.processInfo.environment["GLIMMER_TEST_POSTER_HLS"].flatMap(URL.init(string:))

    @Test(.enabled(if: sample != nil)) func previewWithoutStartingPlayback() async throws {
        let url = try #require(Self.sample)
        let media = MediaRef(source: "test", kind: .article, id: "article")
        let unit = UnitRef(media: media, id: "first")
        let pipeline = ImagePipeline(diskDirectory: nil)
        let variant = VideoVariant(label: "sample", url: url, format: .hls)
        let image = try await pipeline.videoPoster(for: unit, variant: variant)
        #expect(image.size.width > 0 && image.size.height > 0)
        #expect(pipeline.cachedVideoPoster(for: unit) === image)
        #expect(pipeline.cachedVideoPoster(for: UnitRef(media: media, id: "second")) == nil)
        var refreshed = variant
        refreshed.url = url.appending(queryItems: [URLQueryItem(name: "refresh", value: "1")])
        let cached = try await pipeline.videoPoster(for: unit, variant: refreshed)
        #expect(cached === image)
    }
}
