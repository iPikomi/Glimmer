import Foundation
import FrameCore

/// A fake source with sample videos and a generated comic, for previews, tests and checking
/// the video path (playback, resume, download) without a real video site.
///
/// Videos are short open-movie clips (Blender Foundation, CC BY) served by test-videos.co.uk,
/// plus Apple's public HLS example. Covers and comic pages are drawn locally.
public final class MockSource: MediaSource, ComicProviding, VideoProviding, ListFiltering {
    public static let id: SourceID = "mock"

    public let descriptor = SourceDescriptor(id: MockSource.id, name: "示例来源", symbol: "testtube.2", kinds: [.video, .comic])
    let artwork: MockArtwork
    /// Lifetime of stream links, to exercise expiry handling.
    let linkLifetime: TimeInterval

    public init(artworkDirectory: URL = URL.cachesDirectory.appending(path: "SourceMock", directoryHint: .isDirectory),
                linkLifetime: TimeInterval = 30 * 60) {
        artwork = MockArtwork(directory: artworkDirectory)
        self.linkLifetime = linkLifetime
    }

    // MARK: Catalog

    struct Clip {
        let id: String
        let title: String
        let path: String
        let qualities: [(label: String, file: String)]
    }

    struct Work {
        let id: String
        let kind: MediaKind
        let title: String
        let subtitle: String
        let hue: Double
        let description: String
        let tags: [String]
        let creators: [String]
        let badges: [String]
    }

    static let clipBase = URL(string: "https://test-videos.co.uk/vids/")!

    static let clips: [Clip] = [
        Clip(id: "bunny", title: "第 1 集 · Big Buck Bunny", path: "bigbuckbunny/mp4/h264/",
             qualities: [("1080p", "1080/Big_Buck_Bunny_1080_10s_10MB.mp4"),
                         ("720p", "720/Big_Buck_Bunny_720_10s_5MB.mp4"),
                         ("360p", "360/Big_Buck_Bunny_360_10s_1MB.mp4")]),
        Clip(id: "sintel", title: "第 2 集 · Sintel", path: "sintel/mp4/h264/",
             qualities: [("720p", "720/Sintel_720_10s_5MB.mp4"), ("360p", "360/Sintel_360_10s_1MB.mp4")]),
        Clip(id: "jellyfish", title: "第 3 集 · Jellyfish", path: "jellyfish/mp4/h264/",
             qualities: [("720p", "720/Jellyfish_720_10s_5MB.mp4"), ("360p", "360/Jellyfish_360_10s_1MB.mp4")]),
    ]

    static let hls = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/master.m3u8")!

    static let works: [Work] = [
        Work(id: "shorts", kind: .video, title: "开源短片合集", subtitle: "Blender Foundation", hue: 0.75,
             description: "三段 10 秒的开源短片，每段有多个清晰度的 MP4，用来测试播放、切换清晰度、续播和下载。\n影片 © Blender Foundation，CC BY 3.0。",
             tags: ["示例", "MP4", "多清晰度"], creators: ["Blender Foundation"], badges: ["3 集", "MP4"]),
        Work(id: "hls", kind: .video, title: "HLS 自适应码流示例", subtitle: "Apple", hue: 0.55,
             description: "Apple 公开的 HLS 示例码流，时长较长，用来测试续播和自适应码率。支持离线下载。",
             tags: ["示例", "HLS"], creators: ["Apple"], badges: ["HLS"]),
        Work(id: "comic", kind: .comic, title: "示例漫画", subtitle: "Glimmer", hue: 0.95,
             description: "本地生成的漫画页，用来在没有网络和来源配置时测试阅读器和下载。",
             tags: ["示例", "离线"], creators: ["Glimmer"], badges: ["2 话"]),
    ]

    static let comicChapters = 2
    static let comicPages = 8

    func summary(_ work: Work) -> MediaSummary {
        MediaSummary(ref: MediaRef(source: Self.id, kind: work.kind, id: work.id), title: work.title,
                     subtitle: work.subtitle, cover: artwork.cover(id: work.id, title: work.title, hue: work.hue),
                     badges: work.badges)
    }

    func units(_ work: Work, ref: MediaRef) -> [MediaUnit] {
        switch work.id {
        case "shorts":
            Self.clips.enumerated().map { MediaUnit(ref: UnitRef(media: ref, id: $1.id), title: $1.title, index: $0) }
        case "hls":
            [MediaUnit(ref: UnitRef(media: ref, id: "bipbop"), title: "完整版", index: 0)]
        default:
            (0..<Self.comicChapters).map { MediaUnit(ref: UnitRef(media: ref, id: "c\($0 + 1)"), title: "第 \($0 + 1) 话", index: $0) }
        }
    }

    func work(_ ref: MediaRef) throws -> Work {
        guard ref.source == Self.id, let work = Self.works.first(where: { $0.id == ref.id && $0.kind == ref.kind }) else {
            throw SourceError.notFound
        }
        return work
    }

    // MARK: MediaSource

    public func feed() async throws -> Feed {
        let all = Self.works.map(summary)
        return Feed(sections: [
            FeedSection(id: "video", title: "示例视频", items: all.filter { $0.ref.kind == .video },
                        more: ListQuery(id: "all", title: "全部示例")),
            FeedSection(id: "comic", title: "示例漫画", items: all.filter { $0.ref.kind == .comic }),
        ])
    }

    public func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let kind = query.params["kind"].flatMap(MediaKind.init(rawValue:))
        return Page(items: Self.works.filter { kind == nil || $0.kind == kind }.map(summary), next: nil)
    }

    public func searchSchema() async throws -> FilterSchema { .empty }

    public func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let keyword = query.keyword.trimmingCharacters(in: .whitespaces).lowercased()
        let hits = Self.works.filter { work in
            keyword.isEmpty || work.title.lowercased().contains(keyword) || work.tags.contains { $0.lowercased().contains(keyword) }
                || work.subtitle.lowercased().contains(keyword)
        }
        return Page(items: hits.map(summary), next: nil)
    }

    public func detail(_ ref: MediaRef) async throws -> MediaDetail {
        let work = try work(ref)
        let units = units(work, ref: ref)
        return MediaDetail(summary: summary(work), description: work.description,
                           tags: work.tags.map { Tag(title: $0, query: SearchQuery(keyword: $0)) },
                           creators: work.creators.map { Creator(name: $0, query: SearchQuery(keyword: $0)) },
                           units: units,
                           related: Self.works.filter { $0.id != work.id }.map(summary))
    }

    // MARK: ListFiltering

    public var catalog: [ListQuery] {
        [ListQuery(id: "all", title: "全部示例"),
         ListQuery(id: "video", title: "视频", params: ["kind": "video"]),
         ListQuery(id: "comic", title: "漫画", params: ["kind": "comic"])]
    }

    public func filters(for query: ListQuery) -> FilterSchema { .empty }

    // MARK: Content

    public func pages(_ unit: UnitRef) async throws -> ComicPages {
        let work = try work(unit.media)
        guard work.kind == .comic, let chapter = Int(unit.id.dropFirst()), (1...Self.comicChapters).contains(chapter) else {
            throw SourceError.notFound
        }
        return ComicPages(pages: (1...Self.comicPages).map {
            artwork.page(chapter: chapter, page: $0, of: Self.comicPages, hue: work.hue)
        })
    }

    public func streams(_ unit: UnitRef) async throws -> VideoStreams {
        let work = try work(unit.media)
        let expires = Date.now.addingTimeInterval(linkLifetime)
        if work.id == "hls", unit.id == "bipbop" {
            return VideoStreams(variants: [VideoVariant(label: "自动", url: Self.hls, format: .hls, isDefault: true)])
        }
        guard work.id == "shorts", let clip = Self.clips.first(where: { $0.id == unit.id }) else { throw SourceError.notFound }
        return VideoStreams(variants: clip.qualities.map { quality in
            VideoVariant(label: quality.label, url: Self.clipBase.appending(path: clip.path + quality.file), format: .mp4,
                         expiresAt: expires, isDefault: quality.label == "720p")
        })
    }
}
