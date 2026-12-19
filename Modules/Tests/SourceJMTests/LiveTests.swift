import Foundation
import Testing
import FrameCore
import FrameImages
@testable import SourceJM

/// Hits the real site. Runs only when GLIMMER_JM_LIVE=1 (built-in values) or GLIMMER_JM_CONFIG
/// names a local override file. Pass them to xcodebuild with the TEST_RUNNER_ prefix.
/// Prints counts only, never configuration values.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_JM_LIVE"] != nil
                || ProcessInfo.processInfo.environment["GLIMMER_JM_CONFIG"] != nil), .serialized)
struct LiveTests {
    func configuredSource() throws -> JMSource {
        let source = JMSource()
        if let path = ProcessInfo.processInfo.environment["GLIMMER_JM_CONFIG"] {
            let (_, config) = try SourceConfig.parse(json: Data(contentsOf: URL(fileURLWithPath: path)))
            try source.apply(config)
        }
        return source
    }

    @Test func browseSearchDetailAndRead() async throws {
        let source = try configuredSource()
        let feed = try await source.feed()
        print("live: feed sections", feed.sections.count, feed.sections.map(\.items.count))
        #expect(!feed.sections.isEmpty)
        let first = try #require(feed.sections.first?.items.first)
        #expect(first.cover != nil)

        if let more = feed.sections.compactMap(\.more).first {
            let page = try await source.list(more, cursor: nil)
            print("live: list", more.id, page.items.count, page.next?.value ?? "end")
            #expect(!page.items.isEmpty)
        }

        let results = try await source.search(SearchQuery(keyword: "恋爱"), cursor: nil)
        print("live: search", results.items.count, results.next?.value ?? "end")
        #expect(!results.items.isEmpty)

        let detail = try await source.detail(first.ref)
        print("live: detail units", detail.units.count, "tags", detail.tags.count)
        let unit = try #require(detail.units.first)
        let pages = try await source.pages(unit.ref)
        print("live: pages", pages.pages.count, "scrambled", pages.pages.filter { $0.transform != nil }.count)
        #expect(!pages.pages.isEmpty)

        let pipeline = ImagePipeline(diskDirectory: nil)
        let image = try await pipeline.image(try #require(pages.pages.first), maxPixel: 1200)
        print("live: first page", Int(image.size.width), "x", Int(image.size.height))
        #expect(image.size.width > 0)
        let cover = try await pipeline.image(try #require(first.cover), maxPixel: 300)
        #expect(cover.size.width > 0)
    }

    @Test func probeEndpoints() async throws {
        let source = try configuredSource()
        let state = try await source.probe()
        print("live: endpoints", state.endpoints.count, "available", state.endpoints.filter { $0.available == true }.count)
        #expect(state.endpoints.contains { $0.available == true })
    }

    @Test func comments() async throws {
        let source = try configuredSource()
        let first = try #require(try await source.feed().sections.first?.items.first)
        let json = try await source.client.get("forum", query: ["page": "1", "aid": first.ref.id, "mode": "manhua"])
        let spoilers = json["list"].array.map { "\($0["spoiler"].raw.map { "\(type(of: $0)):\($0)" } ?? "nil")" }
        print("live: comment spoiler raw values", Set(spoilers))
        let page = try await source.comments(first.ref, cursor: nil)
        print("live: comments", page.items.count, "spoilers", page.items.filter(\.isSpoiler).count,
              "avatars", page.items.filter { $0.avatar != nil }.count)
        #expect(!page.items.isEmpty)
    }
}
