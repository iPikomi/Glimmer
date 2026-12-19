import Foundation
import Testing
import UIKit
import FrameCore
import FrameStorage
import FrameImages
@testable import FrameDownloads

func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "FrameDownloadsTests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Writes `count` small PNGs and returns requests for them.
func samplePages(_ count: Int) -> [ImageRequest] {
    let directory = temporaryDirectory()
    let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 12)).image { context in
        UIColor.purple.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 12))
    }
    return (0..<count).map { index in
        let url = directory.appending(path: "p\(index).png")
        try! image.pngData()!.write(to: url)
        return ImageRequest(url: url)
    }
}

final class FakeComicSource: ComicProviding, @unchecked Sendable {
    let pagesToReturn: [ImageRequest]
    let descriptor = SourceDescriptor(id: "fake", name: "Fake", symbol: "book", kinds: [.comic])
    init(pages: [ImageRequest]) { pagesToReturn = pages }
    func feed() async throws -> Feed { Feed(sections: []) }
    func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> { Page(items: [], next: nil) }
    func searchSchema() async throws -> FilterSchema { .empty }
    func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> { Page(items: [], next: nil) }
    func detail(_ ref: MediaRef) async throws -> MediaDetail { throw SourceError.notFound }
    func pages(_ unit: UnitRef) async throws -> ComicPages { ComicPages(pages: pagesToReturn) }
}

struct DownloadLocationTests {
    @Test func pathsStayInsideRoot() {
        let location = DownloadLocation(root: URL(fileURLWithPath: "/tmp/root"))
        let unit = UnitRef(media: MediaRef(source: "jm", kind: .comic, id: "../x"), id: "a/b")
        #expect(location.directory(for: unit).path == "/tmp/root/jm/.._x/a_b")
        #expect(DownloadLocation.safe("..") == "_")
        #expect(DownloadLocation.pageName(0) == "0001.jpg")
    }
}

struct ImageSetDownloaderTests {
    @Test func downloadsAllPagesAndSkipsExisting() async throws {
        let pages = samplePages(6)
        let target = temporaryDirectory()
        let downloader = ImageSetDownloader(pipeline: ImagePipeline(diskDirectory: nil), concurrency: 2)
        try await downloader.download(pages, into: target) { _, _ in }
        let files = try FileManager.default.contentsOfDirectory(atPath: target.path).sorted()
        #expect(files == (0..<6).map(DownloadLocation.pageName))

        // Remove one page; a second run fetches only that one.
        try FileManager.default.removeItem(at: target.appending(path: DownloadLocation.pageName(3)))
        let counter = Counter()
        try await downloader.download(pages, into: target) { done, _ in await counter.record(done) }
        #expect(await counter.values == [5, 6])
    }
}

actor Counter {
    var values: [Int] = []
    func record(_ value: Int) { values.append(value) }
}

@MainActor
struct DownloadManagerTests {
    @Test func downloadsUnitAndResolverReadsItOffline() async throws {
        let pages = samplePages(3)
        let source = FakeComicSource(pages: pages)
        let registry = SourceRegistry([source])
        let library = LibraryStore(inMemory: true)
        let location = DownloadLocation(root: temporaryDirectory())
        let manager = DownloadManager(registry: registry, library: library, pipeline: ImagePipeline(diskDirectory: nil),
                                      location: location)
        let media = MediaSummary(ref: MediaRef(source: "fake", kind: .comic, id: "1"), title: "Work")
        let unit = MediaUnit(ref: UnitRef(media: media.ref, id: "u1"), title: "第1话", index: 0)
        let resolver = OfflineFirstResolver(registry: registry, library: library, location: location)
        #expect(!resolver.isOffline(unit.ref))

        manager.enqueue(media, units: [unit])
        for _ in 0..<100 where library.download(unit.ref)?.state != .completed {
            try await Task.sleep(for: .milliseconds(50))
        }
        let entry = try #require(library.download(unit.ref))
        #expect(entry.state == .completed)
        #expect(entry.total == 3)
        #expect(entry.bytes > 0)
        #expect(resolver.isOffline(unit.ref))
        let offline = try await resolver.pages(unit.ref)
        #expect(offline.pages.allSatisfy { $0.url.isFileURL && $0.url.path.hasPrefix(location.root.path) })

        manager.delete(unit.ref)
        #expect(library.download(unit.ref) == nil)
        #expect(!FileManager.default.fileExists(atPath: location.directory(for: unit.ref).path))
        // Not downloaded any more: the resolver asks the source again.
        #expect(try await resolver.pages(unit.ref).pages == pages)
    }
}

@MainActor
struct OfflineHLSTests {
    @Test func localPackageIsPreferredAndRemovedWithEntry() async throws {
        let source = MediaRef(source: "sample", kind: .video, id: "sample-1")
        let unit = MediaUnit(ref: UnitRef(media: source, id: "1"), title: "Sample", index: 0)
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let location = DownloadLocation(root: root)
        _ = try location.prepare(unit.ref)
        let package = root.appending(path: "sample.movpkg")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try location.storeHLS(package, for: unit.ref)
        let store = LibraryStore(inMemory: true)
        let resolver = OfflineFirstResolver(registry: SourceRegistry([]), library: store, location: location)
        #expect(!resolver.isOffline(unit.ref))
        store.saveDownload(DownloadEntry(media: MediaSummary(ref: source, title: "sample"), unit: unit,
                                         state: .completed, completed: 20, total: 20, bytes: 20))
        let variant = try await resolver.streams(unit.ref).preferred
        #expect(variant?.url.isFileURL == true)
        #expect(variant?.format == .hls)
        location.remove(unit.ref)
        #expect(!FileManager.default.fileExists(atPath: package.path))
        #expect(!resolver.isOffline(unit.ref))
    }

    @Test func acceptsHLSAndPrefersExistingMP4() throws {
        let url = URL(string: "https://example.org/master.m3u8")!
        let hls = VideoVariant(label: "自动", url: url, format: .hls, isDefault: true)
        let mp4 = VideoVariant(label: "720p", url: url.deletingPathExtension().appendingPathExtension("mp4"), format: .mp4)
        #expect(try DownloadManager.downloadable(VideoStreams(variants: [hls])) == hls)
        #expect(try DownloadManager.downloadable(VideoStreams(variants: [hls, mp4])) == mp4)
    }
}

@MainActor
struct HLSLocalFeedTests {
    @Test func keepsOnlyOpaquePathsOnDevice() throws {
        let base = URL(string: "https://cdn.example.org/master.m3u8")!
        var variant = VideoVariant(label: "自动", url: base, format: .hls)
        variant.downloadHosts = ["example.org"]
        let feed = try HLSLocalFeed(variant: variant)
        defer { feed.stop() }
        let master = try feed.rewrite("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\n720/index.m3u8", base: base)
        #expect(master.hasSuffix("0.m3u8"))
        let playlist = "#EXTM3U\n#EXTINF:2,\nclip.jpeg?signature=demo\n#EXT-X-ENDLIST"
        let result = try feed.rewrite(playlist, base: base)
        #expect(result.contains("1.ts"))
        #expect(!result.contains("signature"))
        #expect(try feed.rewrite(playlist, base: base) == result)
        for path in ["file:///tmp/private", "https://example.org.other.invalid/a", "https://localhost/a"] {
            #expect(throws: SourceError.self) { try feed.rewrite("#EXTM3U\n\(path)\n#EXT-X-ENDLIST", base: base) }
        }
        #expect(throws: SourceError.self) { try feed.rewrite("#EXTM3U\n#EXT-X-KEY:URI=\"key\"\n#EXT-X-ENDLIST", base: base) }
    }
}

extension HLSLocalFeedTests {
    @Test func routesIdentityHLSAndPreservesKeyChanges() throws {
        let base = URL(string: "https://cdn.example.org/video/index.m3u8")!
        var variant = VideoVariant(label: "自动", url: base, format: .hls)
        variant.downloadHosts = ["example.org"]
        let feed = try HLSLocalFeed(variant: variant)
        defer { feed.stop() }
        let text = """
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="first.key?token=private",IV=0x01
        #EXTINF:4,
        1.ts
        #EXT-X-KEY:METHOD=AES-128,URI="second.key"
        #EXTINF:4,
        2.ts
        #EXT-X-KEY:METHOD=NONE
        #EXTINF:4,
        3.ts
        #EXT-X-ENDLIST
        """
        let result = try feed.rewrite(text, base: base)
        #expect(result.contains("0.key\",IV=0x01"))
        #expect(result.contains("2.key\""))
        #expect(result.contains("#EXT-X-KEY:METHOD=NONE"))
        #expect(!result.contains("private"))
        #expect(result.contains("glimmer-hls://local/"))
        let segment = base.deletingLastPathComponent().appending(path: "1.ts")
        feed.recordSegment(segment, bytes: 123)
        feed.recordSegment(segment, bytes: 123)
        #expect(feed.receivedBytes == 123)
        #expect(feed.segmentFraction == 1.0 / 3.0)
        #expect(try feed.rewrite(text, base: base) == result)
        for bad in ["file:///tmp/test", "https://other.example.org/key", "http://cdn.example.org/key", "skd://demo"] {
            #expect(throws: SourceError.self) {
                try feed.rewrite(text.replacingOccurrences(of: "second.key", with: bad), base: base)
            }
        }
        for bad in ["SAMPLE-AES", "AES-128,KEYFORMAT=\"unsupported\""] {
            #expect(throws: SourceError.self) {
                try feed.rewrite(text.replacingOccurrences(of: "AES-128", with: bad), base: base)
            }
        }
    }
}

struct OfflineHLSKeyTests {
    @Test func localPlaybackIsScopedToOneDownload() throws {
        let store = MemorySecretStore()
        let media = MediaRef(source: "demo", kind: .video, id: "demo")
        let first = OfflineHLSKeys(unit: UnitRef(media: media, id: "1"), store: store)
        let other = OfflineHLSKeys(unit: UnitRef(media: media, id: "2"), store: store)
        let url = try #require(URL(string: "glimmer-hls://local/demo-0.key"))
        let sample = Data(repeating: 42, count: 16)
        #expect(throws: SourceError.self) { try first.save(Data(), id: url.lastPathComponent) }
        try first.save(sample, id: url.lastPathComponent)
        #expect(try first.read(url) == sample)
        #expect(throws: SourceError.self) { try other.read(url) }
        #expect(throws: SourceError.self) { try first.read(URL(string: "https://local/demo-0.key")!) }
        first.remove()
        #expect(throws: SourceError.self) { try first.read(url) }
    }
}
