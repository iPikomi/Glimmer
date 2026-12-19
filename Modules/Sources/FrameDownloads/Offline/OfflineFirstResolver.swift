import Foundation
import FrameCore
import FrameStorage

/// Content for the reader and player: downloaded files when the unit is complete on disk,
/// otherwise whatever the source returns. Pages need no offline branches.
@MainActor
public struct OfflineFirstResolver {
    let registry: SourceRegistry
    let library: LibraryStore
    let location: DownloadLocation

    public init(registry: SourceRegistry, library: LibraryStore, location: DownloadLocation = DownloadLocation()) {
        self.registry = registry
        self.library = library
        self.location = location
    }

    /// True when the unit can be read without a network.
    public func isOffline(_ unit: UnitRef) -> Bool {
        guard unit.media.kind != .article, let entry = library.download(unit), entry.state == .completed, entry.total > 0 else { return false }
        let file = unit.media.kind == .video ? (location.hlsURL(unit) ?? location.videoURL(unit)) : location.pageURL(unit, index: entry.total - 1)
        return FileManager.default.fileExists(atPath: file.path)
    }

    public func pages(_ unit: UnitRef) async throws -> ComicPages {
        if isOffline(unit), let entry = library.download(unit) {
            return ComicPages(pages: (0..<entry.total).map { ImageRequest(url: location.pageURL(unit, index: $0)) })
        }
        guard let source = registry.source(unit.media.source) as? any ComicProviding else { throw SourceError.notFound }
        return try await source.pages(unit)
    }

    public func streams(_ unit: UnitRef) async throws -> VideoStreams {
        if isOffline(unit) {
            let hls = location.hlsURL(unit)
            return VideoStreams(variants: [VideoVariant(label: "本地", url: hls ?? location.videoURL(unit),
                                                       format: hls == nil ? .mp4 : .hls, isDefault: true)])
        }
        guard let source = registry.source(unit.media.source) as? any VideoProviding else { throw SourceError.notFound }
        return try await source.streams(unit)
    }
}
