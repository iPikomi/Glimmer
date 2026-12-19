import Foundation
import Observation
import FrameCore
import FrameStorage
import FrameImages
import FrameNetwork

/// The download queue. Records live in `LibraryStore`; this object runs them one unit at a
/// time (pages within a unit download in parallel) and publishes live progress.
@MainActor @Observable
public final class DownloadManager {
    public struct Progress: Equatable, Sendable {
        public var completed: Int
        public var total: Int
        public var bytes: Int
        public var fraction: Double { total > 0 ? Double(completed) / Double(total) : 0 }
    }

    @ObservationIgnored private let registry: SourceRegistry
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let downloader: ImageSetDownloader
    @ObservationIgnored private let files: FileDownloader
    @ObservationIgnored private let hls: HLSDownloader
    public let location: DownloadLocation
    /// Units downloading at once.
    @ObservationIgnored public var maxActive = 1

    /// Progress of running units, updated per page.
    public private(set) var live: [UnitRef: Progress] = [:]
    @ObservationIgnored private var tasks: [UnitRef: Task<Void, Never>] = [:]

    public init(registry: SourceRegistry, library: LibraryStore, pipeline: ImagePipeline,
                location: DownloadLocation = DownloadLocation(),
                fileConfiguration: URLSessionConfiguration = HTTPClient.defaultConfiguration()) {
        self.registry = registry
        self.library = library
        self.location = location
        hls = HLSDownloader(location: location)
        downloader = ImageSetDownloader(pipeline: pipeline)
        files = FileDownloader(configuration: fileConfiguration)
    }

    /// Continues downloads interrupted by the app quitting.
    public func restore() {
        for entry in library.downloads() where entry.state == .running {
            var entry = entry
            entry.state = .queued
            library.saveDownload(entry)
        }
        pump()
    }

    // MARK: Queue

    /// Adds units that are not downloaded or queued yet.
    public func enqueue(_ media: MediaSummary, units: [MediaUnit]) {
        guard media.ref.kind != .article else { return }
        for unit in units {
            if let existing = library.download(unit.ref) {
                if existing.state == .failed || existing.state == .paused { resume(unit.ref) }
                continue
            }
            library.saveDownload(DownloadEntry(media: media, unit: unit))
        }
        pump()
    }

    public func pause(_ unit: UnitRef) {
        guard var entry = library.download(unit), entry.state == .queued || entry.state == .running else { return }
        hls.pause(unit)
        tasks[unit]?.cancel()
        tasks[unit] = nil
        live[unit] = nil
        entry.state = .paused
        library.saveDownload(entry)
        pump()
    }

    public func resume(_ unit: UnitRef) {
        guard var entry = library.download(unit), entry.state == .paused || entry.state == .failed else { return }
        entry.state = .queued
        entry.error = nil
        library.saveDownload(entry)
        pump()
    }

    public func delete(_ unit: UnitRef) {
        hls.delete(unit)
        tasks[unit]?.cancel()
        tasks[unit] = nil
        live[unit] = nil
        library.removeDownload(unit)
        location.remove(unit)
        pump()
    }

    public func delete(media: MediaRef) {
        for entry in library.downloads(of: media) { delete(entry.unit.ref) }
    }

    /// Progress to show for a unit: live while running, stored otherwise.
    public func progress(_ entry: DownloadEntry) -> Progress {
        live[entry.unit.ref] ?? Progress(completed: entry.completed, total: entry.total, bytes: entry.bytes)
    }

    // MARK: Running

    private func pump() {
        let queued = library.downloads().filter { $0.state == .queued && tasks[$0.unit.ref] == nil }
        for entry in queued.prefix(max(0, maxActive - tasks.count)) {
            start(entry)
        }
    }

    private func start(_ entry: DownloadEntry) {
        var entry = entry
        entry.state = .running
        library.saveDownload(entry)
        let unit = entry.unit.ref
        tasks[unit] = Task { [weak self] in
            await self?.run(entry)
        }
    }

    private func run(_ entry: DownloadEntry) async {
        var entry = entry
        let unit = entry.unit.ref
        do {
            if unit.media.kind == .video {
                entry = try await runVideo(entry)
            } else {
                entry = try await runComic(entry)
            }
        } catch {
            // Paused or deleted: those paths already updated the record.
            if Task.isCancelled || error is CancellationError { return }
            entry = library.download(unit) ?? entry
            entry.state = .failed
            entry.error = SourceError.message(error)
        }
        guard !Task.isCancelled, tasks[unit] != nil else { return }
        library.saveDownload(entry)
        tasks[unit] = nil
        live[unit] = nil
        pump()
    }

    private func runComic(_ entry: DownloadEntry) async throws -> DownloadEntry {
        var entry = entry
        let unit = entry.unit.ref
        guard let source = registry.source(unit.media.source) as? any ComicProviding else { throw SourceError.notFound }
        let pages = try await source.pages(unit).pages
        guard !pages.isEmpty else { throw SourceError.parsing("这一话没有图片") }
        entry.total = pages.count
        library.saveDownload(entry)
        let directory = try location.prepare(unit)
        live[unit] = Progress(completed: entry.completed, total: pages.count, bytes: entry.bytes)
        try await downloader.download(pages, into: directory) { [weak self] done, bytes in
            await self?.report(unit, completed: done, total: pages.count, bytes: bytes)
        }
        try Task.checkCancellation()
        entry = library.download(unit) ?? entry
        entry.state = .completed
        entry.completed = pages.count
        entry.bytes = ImageSetDownloader.size(of: directory)
        entry.error = nil
        return entry
    }

    /// HLS reports a normalized fraction, while MP4 reports bytes.
    private func runVideo(_ entry: DownloadEntry) async throws -> DownloadEntry {
        var entry = entry
        let unit = entry.unit.ref
        guard let source = registry.source(unit.media.source) as? any VideoProviding else { throw SourceError.notFound }
        if let size = hls.offlineSize(unit) {
            entry.state = .completed
            entry.completed = size
            entry.total = size
            entry.bytes = size
            entry.error = nil
            return entry
        }
        let variant = try Self.downloadable(try await source.streams(unit))
        try Task.checkCancellation()
        _ = try location.prepare(unit)
        let size: Int
        if variant.format == .hls {
            size = try await hls.download(variant, entry: entry) { [weak self] fraction, bytes in
                self?.report(unit, completed: Int(fraction * 1000), total: 1000, bytes: bytes)
            }
        } else {
            let label = variant.label
            size = try await files.download(variant, to: location.videoURL(unit), refresh: {
                // Same quality again when the link has expired.
                let fresh = try await source.streams(unit)
                return try fresh.variants.first { $0.label == label && $0.format == .mp4 } ?? Self.downloadable(fresh)
            }, progress: { [weak self] done, total in
                await self?.report(unit, completed: done, total: total, bytes: done)
            })
        }
        try Task.checkCancellation()
        entry = library.download(unit) ?? entry
        entry.state = .completed
        entry.completed = size
        entry.total = size
        entry.bytes = size
        entry.error = nil
        return entry
    }

    /// Preserve file download and resume for sources that offer an MP4.
    nonisolated static func downloadable(_ streams: VideoStreams) throws -> VideoVariant {
        if let preferred = streams.preferred, preferred.format == .mp4 { return preferred }
        guard let choice = streams.variants.first(where: { $0.format == .mp4 }) ?? streams.preferred else {
            throw SourceError.parsing("没有可下载的视频")
        }
        return choice
    }

    private func report(_ unit: UnitRef, completed: Int, total: Int, bytes: Int) {
        guard !Task.isCancelled, tasks[unit] != nil else { return }
        live[unit] = Progress(completed: completed, total: total, bytes: bytes)
        // Persist now and then so a quit app resumes with a sensible count.
        // Bytes for MP4 (4 MB when the size is unknown), thousandths for HLS.
        let step = unit.media.kind != .video ? 5 : (total > 0 ? max(1, min(total / 100, 4 * 1024 * 1024)) : 4 * 1024 * 1024)
        let previous = library.download(unit)?.completed ?? 0
        if completed - previous >= step || completed == total, var entry = library.download(unit) {
            entry.total = total
            entry.completed = completed
            entry.bytes = bytes
            library.saveDownload(entry)
        }
    }
}
