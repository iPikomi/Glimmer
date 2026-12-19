import Foundation
import FrameCore
import FrameNetwork

/// Downloads one MP4 with resume: bytes go to `<target>.part` and a later run continues
/// from its size with a Range request. Expired links (past `expiresAt`, or answered with
/// 403/410) are fetched again through `refresh`. Uses a foreground session on purpose:
/// background sessions fail to hand files over in self-signed builds.
struct FileDownloader: Sendable {
    let session: URLSession
    /// Bytes buffered before each write and progress report.
    let chunk: Int

    init(configuration: URLSessionConfiguration = HTTPClient.defaultConfiguration(), chunk: Int = 256 * 1024) {
        configuration.timeoutIntervalForRequest = 60
        session = URLSession(configuration: configuration)
        self.chunk = chunk
    }

    static func partURL(_ target: URL) -> URL {
        target.deletingLastPathComponent().appending(path: target.lastPathComponent + ".part")
    }

    /// - Parameters:
    ///   - refresh: a fresh link for the same video, used once per expiry.
    ///   - progress: (bytes on disk, expected total or 0 when unknown).
    /// - Returns: the size of the finished file.
    @discardableResult
    func download(_ variant: VideoVariant, to target: URL,
                  refresh: @escaping @Sendable () async throws -> VideoVariant,
                  progress: @escaping @Sendable (Int, Int) async -> Void) async throws -> Int {
        var variant = variant
        if let expiry = variant.expiresAt, expiry < .now.addingTimeInterval(60) {
            variant = try await refresh()
        }
        guard variant.format == .mp4 else { throw SourceError.site("暂不支持下载 HLS 视频") }

        let part = Self.partURL(target)
        if !FileManager.default.fileExists(atPath: part.path) {
            FileManager.default.createFile(atPath: part.path, contents: nil)
        }
        var refreshed = false
        var transientRetries = 1

        while true {
            let offset = Self.size(part)
            var request = URLRequest(url: variant.url)
            for (name, value) in variant.headers { request.setValue(value, forHTTPHeaderField: name) }
            if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }

            let bytes: URLSession.AsyncBytes
            let response: HTTPURLResponse
            do {
                let (stream, raw) = try await session.bytes(for: request)
                guard let http = raw as? HTTPURLResponse else { throw SourceError.parsing("不是 HTTP 响应") }
                bytes = stream
                response = http
            } catch {
                let mapped = SourceError.from(error)
                if let source = mapped as? SourceError, source.isTransient, transientRetries > 0 {
                    transientRetries -= 1
                    try await Task.sleep(for: .seconds(2))
                    continue
                }
                throw mapped
            }

            let handle: FileHandle
            var written = offset
            var total = 0
            switch response.statusCode {
            case 206:
                total = Self.totalFromContentRange(response) ?? (offset + max(0, Int(response.expectedContentLength)))
                handle = try FileHandle(forWritingTo: part)
                try handle.seekToEnd()
            case 200:
                // The server ignored the range: start over.
                total = max(0, Int(response.expectedContentLength))
                handle = try FileHandle(forWritingTo: part)
                try handle.truncate(atOffset: 0)
                written = 0
            case 416 where offset > 0:
                // Nothing left to fetch: the part file is already complete.
                return try finish(part, target)
            case 403 where !refreshed, 410 where !refreshed:
                refreshed = true
                variant = try await refresh()
                continue
            default:
                throw HTTPStatusError(status: response.statusCode).sourceError
            }

            await progress(written, total)
            var buffer = Data()
            buffer.reserveCapacity(chunk)
            do {
                defer { try? handle.close() }
                for try await byte in bytes {
                    buffer.append(byte)
                    if buffer.count >= chunk {
                        try handle.write(contentsOf: buffer)
                        written += buffer.count
                        buffer.removeAll(keepingCapacity: true)
                        await progress(written, total)
                    }
                }
                try handle.write(contentsOf: buffer)
                written += buffer.count
            } catch {
                // Keep what arrived so the next run resumes from there.
                if !buffer.isEmpty { try? Self.append(buffer, to: part) }
                let mapped = SourceError.from(error)
                if let source = mapped as? SourceError, source.isTransient, transientRetries > 0 {
                    transientRetries -= 1
                    try await Task.sleep(for: .seconds(2))
                    continue
                }
                throw mapped
            }
            if total > 0, written < total { throw SourceError.offline }
            await progress(written, max(total, written))
            return try finish(part, target)
        }
    }

    private func finish(_ part: URL, _ target: URL) throws -> Int {
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
        return Self.size(target)
    }

    private static func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    static func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// "bytes 100-199/1000" → 1000.
    static func totalFromContentRange(_ response: HTTPURLResponse) -> Int? {
        guard let range = response.value(forHTTPHeaderField: "Content-Range"),
              let slash = range.lastIndex(of: "/") else { return nil }
        return Int(range[range.index(after: slash)...])
    }
}
