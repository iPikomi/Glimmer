import Foundation
import CryptoKit
import ImageIO
import UIKit
import UniformTypeIdentifiers
import FrameCore
import FrameNetwork

/// Loads images with their request headers, keeps the raw bytes on disk, applies the
/// source's `ImageTransform` (for example JM page descrambling) on the full-size image,
/// downsamples to the size shown and keeps decoded bitmaps in memory.
public actor ImagePipeline {
    private let providers: [SourceID: any ImageDataProviding]
    private let client: HTTPClient
    private let memory = MemoryCache()
    private let disk: DiskCache?
    private var inflight: [String: Task<UIImage, any Error>] = [:]

    /// - Parameter diskDirectory: where raw image bytes are cached; nil disables the disk cache.
    public init(client: HTTPClient = HTTPClient(), diskDirectory: URL? = ImagePipeline.defaultDiskDirectory,
                providers: [SourceID: any ImageDataProviding] = [:]) {
        self.providers = providers
        self.client = client
        disk = diskDirectory.map { DiskCache(directory: $0) }
    }

    public static var defaultDiskDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FrameImages", isDirectory: true)
    }

    // MARK: Loading

    public nonisolated func cached(_ request: ImageRequest, maxPixel: Int) -> UIImage? {
        memory.object(Self.key(request, maxPixel))
    }

    public func image(_ request: ImageRequest, maxPixel: Int, prefetch: Bool = false) async throws -> UIImage {
        let key = Self.key(request, maxPixel)
        if let image = memory.object(key) { return image }
        if let task = inflight[key] { return try await task.value }
        let client = self.client
        let providers = self.providers
        let disk = self.disk
        let task = Task<UIImage, any Error>(priority: prefetch ? .utility : .userInitiated) {
            let data = try await Self.bytes(request, client: client, providers: providers, disk: disk)
            return try Self.decode(data, transform: request.transform, maxPixel: maxPixel)
        }
        inflight[key] = task
        defer { inflight[key] = nil }
        let image = try await task.value
        memory.set(image, for: key)
        return image
    }

    public func prefetch(_ request: ImageRequest, maxPixel: Int) {
        Task { _ = try? await image(request, maxPixel: maxPixel, prefetch: true) }
    }

    /// The image as it should be stored offline: the raw bytes when there is no transform,
    /// otherwise the transformed image encoded as JPEG.
    /// - Parameter cache: read and fill the disk cache. Downloads pass false so pages are not
    ///   stored twice.
    public func renderedData(_ request: ImageRequest, cache: Bool = true) async throws -> Data {
        let data = try await Self.bytes(request, client: client, providers: providers, disk: cache ? disk : nil)
        guard let transform = request.transform else { return data }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw SourceError.parsing("图片无法解码") }
        if Self.isAnimatedOrGIF(source) { return data }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw SourceError.parsing("图片无法解码") }
        return try Self.encodeJPEG(try transform.apply(to: image))
    }

    /// Only keep preview frames in memory. Keys are stable across refreshed
    /// playback URLs and different for every clip in a multi-video article.
    public nonisolated func cachedVideoPoster(for unit: UnitRef) -> UIImage? {
        memory.object("video-poster|" + unit.key)
    }

    public func videoPoster(for unit: UnitRef, variant: VideoVariant) async throws -> UIImage {
        let key = "video-poster|" + unit.key
        if let cached = memory.object(key) { return cached }
        try Task.checkCancellation()
        let image = try await VideoPoster.frame(variant)
        try Task.checkCancellation()
        memory.set(image, for: key)
        return image
    }

    // MARK: Legacy URL API

    public nonisolated func cached(_ url: URL, maxPixel: Int) -> UIImage? {
        cached(ImageRequest(url: url), maxPixel: maxPixel)
    }

    public func image(_ url: URL, maxPixel: Int, prefetch: Bool = false) async throws -> UIImage {
        try await image(ImageRequest(url: url), maxPixel: maxPixel, prefetch: prefetch)
    }

    public func prefetch(_ url: URL, maxPixel: Int) {
        prefetch(ImageRequest(url: url), maxPixel: maxPixel)
    }

    // MARK: Cache management

    public func clearMemory() { memory.removeAll() }

    public func clearDisk() { disk?.removeAll() }

    public nonisolated var diskBytes: Int { disk?.size() ?? 0 }

    // MARK: Internals

    private static func key(_ request: ImageRequest, _ maxPixel: Int) -> String { "\(maxPixel)|\(request.cacheKey)" }

    private static func bytes(_ request: ImageRequest, client: HTTPClient, providers: [SourceID: any ImageDataProviding], disk: DiskCache?) async throws -> Data {
        if let id = request.provider {
            guard let provider = providers[id] else { throw SourceError.notFound }
            let token = SHA256.hash(data: Data(request.cacheKey.utf8)).map { String(format: "%02x", $0) }.joined()
            let key = URL(fileURLWithPath: "/provider-v1/" + token)
            if let data = disk?.data(for: key) { return data }
            let data = try await provider.imageData(for: request.url)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete else {
                throw SourceError.parsing("图片无法解码")
            }
            disk?.store(data, for: key)
            return data
        }
        // Downloaded pages: read straight from disk, never through the cache.
        if request.url.isFileURL {
            do { return try Data(contentsOf: request.url) } catch { throw SourceError.notFound }
        }
        if let data = disk?.data(for: request.url) { return data }
        var urlRequest = URLRequest(url: request.url)
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let data: Data
        do {
            data = try await client.data(for: urlRequest).0
        } catch {
            throw mapNetworkError(error)
        }
        disk?.store(data, for: request.url)
        return data
    }

    static func decode(_ data: Data, transform: (any ImageTransform)?, maxPixel: Int) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw SourceError.parsing("图片无法解码")
        }
        if let transform, !isAnimatedOrGIF(source) {
            // Transforms work on the original pixel grid, so decode at full size first.
            guard let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw SourceError.parsing("图片无法解码") }
            let transformed = try transform.apply(to: full)
            return UIImage(cgImage: downsample(transformed, maxPixel: maxPixel))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw SourceError.parsing("图片无法解码")
        }
        return UIImage(cgImage: image)
    }

    /// JM never scrambles GIFs; a page named `.webp` can still be a GIF, so check the bytes.
    static func isAnimatedOrGIF(_ source: CGImageSource) -> Bool {
        if CGImageSourceGetCount(source) > 1 { return true }
        guard let type = CGImageSourceGetType(source) as String? else { return false }
        return type == UTType.gif.identifier
    }

    static func downsample(_ image: CGImage, maxPixel: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard maxPixel > 0, longest > maxPixel else { return image }
        let scale = Double(maxPixel) / Double(longest)
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    static func encodeJPEG(_ image: CGImage, quality: Double = 0.85) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw SourceError.parsing("图片无法编码")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw SourceError.parsing("图片无法编码") }
        return data as Data
    }
}

/// Decoded images in memory, bounded by pixel bytes.
final class MemoryCache: @unchecked Sendable {
    // NSCache is thread-safe.
    private let cache = NSCache<NSString, UIImage>()

    init(limit: Int = 160 << 20) { cache.totalCostLimit = limit }

    func object(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    func set(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func removeAll() { cache.removeAllObjects() }
}

/// Raw image bytes on disk, named by the SHA-256 of the URL. The system may purge it.
/// Kept under `limit`: once it grows past it, the files used least recently are deleted until
/// it is back to 90% of the limit. A file counts as used when it is read, at most once a day.
struct DiskCache: Sendable {
    let directory: URL
    let limit: Int
    private let pending = PendingBytes()

    /// 5 GB.
    static let defaultLimit = 5 << 30
    /// Writes between two checks of the total size, so the folder is not listed on every image.
    static let checkEvery = 256 << 20

    init(directory: URL, limit: Int = DiskCache.defaultLimit) {
        self.directory = directory
        self.limit = limit
        let cache = self
        Task.detached(priority: .background) { cache.trim() }
    }

    private func file(_ url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest)
    }

    func data(for url: URL) -> Data? {
        let file = file(url)
        guard let data = try? Data(contentsOf: file) else { return nil }
        touch(file)
        return data
    }

    func store(_ data: Data, for url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(url), options: .atomic)
        if pending.add(data.count, threshold: Self.checkEvery) {
            let cache = self
            Task.detached(priority: .background) { cache.trim() }
        }
    }

    /// Marks a file as recently used. Skipped when it was marked within the last day.
    private func touch(_ file: URL) {
        let manager = FileManager.default
        let modified = (try? manager.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
        guard let modified, modified < Date(timeIntervalSinceNow: -86_400) else { return }
        try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    /// Deletes the least recently used files while the cache is over its limit.
    func trim() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else {
            return
        }
        var entries = files.compactMap { file -> (url: URL, size: Int, date: Date)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        entries.sort { $0.date < $1.date }
        let target = limit / 10 * 9
        for entry in entries {
            guard total > target else { break }
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { total -= entry.size }
        }
    }

    func removeAll() { try? FileManager.default.removeItem(at: directory) }

    func size() -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// Bytes written since the last size check.
private final class PendingBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = 0

    /// Adds `count`; returns true, and starts over, once `threshold` is reached.
    func add(_ count: Int, threshold: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        bytes += count
        guard bytes >= threshold else { return false }
        bytes = 0
        return true
    }
}
