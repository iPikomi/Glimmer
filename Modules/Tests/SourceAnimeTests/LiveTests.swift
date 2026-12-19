import Foundation
import Testing
import FrameCore
@testable import SourceAnime

/// Hits the real site. Off by default; run with GLIMMER_ANIME_LIVE=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_ANIME_LIVE"] != nil))
struct HanimeLiveTests {
    let source = HanimeSource()

    @Test func feedSearchDetailStreams() async throws {
        let feed = try await source.feed()
        #expect(!feed.sections.isEmpty)
        let first = try #require(feed.sections.first?.items.first)
        let page = try await source.search(SearchQuery(keyword: "", selections: ["genre": ["MMD"]]), cursor: nil)
        #expect(!page.items.isEmpty)
        let detail = try await source.detail(first.ref)
        let unit = try #require(detail.units.first)
        let streams = try await source.streams(unit.ref)
        #expect(!streams.variants.isEmpty)
        let schema = try await source.searchSchema()
        #expect(schema.groups.count == 4)
    }

    /// Prints what the real comment endpoints return, so parser changes can be checked by eye.
    @Test func comments() async throws {
        let feed = try await source.feed()
        var checked = 0
        for media in feed.sections.flatMap(\.items).prefix(6) {
            let page = try await source.comments(media.ref, cursor: nil)
            print("LIVE comments \(media.ref.id): \(page.items.count)")
            for comment in page.items.prefix(3) {
                print("LIVE  - \(comment.id) | \(comment.author) | \(comment.dateText ?? "-") | likes \(comment.likes) | replies \(comment.replyCount) | \(comment.content.prefix(40))")
            }
            if let parent = page.items.first(where: { $0.replyCount > 0 }) {
                let replies = try await source.replies(parent.id, cursor: nil)
                print("LIVE  replies of \(parent.id): \(replies.items.count) | \(replies.items.first.map { "\($0.author): \($0.content.prefix(30))" } ?? "-")")
                #expect(!replies.items.isEmpty)
            }
            if !page.items.isEmpty { checked += 1 }
        }
        #expect(checked > 0)
        let detail = try await source.detail(try #require(feed.sections.first?.items.first).ref)
        print("LIVE detail creators: \(detail.creators.map { "\($0.name) [\($0.role ?? "-")] \($0.avatar?.url.absoluteString ?? "-")" })")
        print("LIVE detail series: \(detail.series.map { "\($0.title) (\($0.kind ?? "-")) \($0.items.count)" } ?? "none")")
        print("LIVE detail related: \(detail.related.count) original: \(detail.originalTitle ?? "-")")
    }

    /// Dumps raw markup for parser work: GLIMMER_ANIME_DUMP=<video id>.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_ANIME_DUMP"] != nil))
    func dumpMarkup() async throws {
        let id = ProcessInfo.processInfo.environment["GLIMMER_ANIME_DUMP"] ?? ""
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("glimmer-dump")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let watch = try await source.client.page("/watch", query: [("v", id)])
        try watch.write(to: directory.appendingPathComponent("watch-\(id).html"), atomically: true, encoding: .utf8)
        let comments = try await source.client.xhr("/loadComment", query: [("type", "video"), ("id", id)])
        try comments.write(to: directory.appendingPathComponent("comments-\(id).json"))
        print("LIVE dump written to \(directory.path)")
    }
}
