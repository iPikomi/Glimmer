import Foundation
import Testing
import Synchronization
import FrameCore
@testable import FrameDownloads

/// Serves `content`, honouring "Range: bytes=N-". Links whose query contains "expired" get 403.
/// `cutFirstAt` ends the next response early with a dropped connection.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct State {
        var content = Data()
        var cutFirstAt: Int?
        var requests: [URLRequest] = []
    }
    static let state = Mutex(State())

    static func reset(content: Data, cutFirstAt: Int? = nil) {
        state.withLock { $0 = State(content: content, cutFirstAt: cutFirstAt) }
    }
    static var requests: [URLRequest] { state.withLock { $0.requests } }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (content, cut) = Self.state.withLock { state in
            state.requests.append(request)
            defer { state.cutFirstAt = nil }
            return (state.content, state.cutFirstAt)
        }
        let url = request.url!
        if url.query?.contains("expired") == true {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var start = 0
        if let range = request.value(forHTTPHeaderField: "Range"), range.hasPrefix("bytes="), range.hasSuffix("-") {
            start = Int(range.dropFirst(6).dropLast()) ?? 0
        }
        var headers = ["Content-Length": "\(content.count - start)", "Accept-Ranges": "bytes"]
        if start > 0 { headers["Content-Range"] = "bytes \(start)-\(content.count - 1)/\(content.count)" }
        let response = HTTPURLResponse(url: url, statusCode: start > 0 ? 206 : 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = content.subdata(in: start..<content.count)
        if let cut {
            client?.urlProtocol(self, didLoad: body.prefix(cut))
            // Drop the connection after the data has been handed over, like a real network.
            let client = self.client
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            }
        } else {
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@Suite(.serialized)
struct FileDownloaderTests {
    let content = Data((0..<300_000).map { UInt8($0 % 251) })

    func variant(_ query: String, expiresAt: Date? = nil, format: VideoVariant.Format = .mp4) -> VideoVariant {
        VideoVariant(label: "720p", url: URL(string: "https://videos.test/clip.mp4?\(query)")!, format: format, expiresAt: expiresAt)
    }

    @Test func resumesAfterDroppedConnection() async throws {
        StubProtocol.reset(content: content, cutFirstAt: 100_000)
        let target = temporaryDirectory().appending(path: "video.mp4")
        let downloader = FileDownloader(configuration: StubProtocol.configuration(), chunk: 16 * 1024)
        let size = try await downloader.download(variant("token=good"), to: target, refresh: { throw SourceError.notFound },
                                                 progress: { _, _ in })
        #expect(size == content.count)
        #expect(try Data(contentsOf: target) == content)
        #expect(!FileManager.default.fileExists(atPath: FileDownloader.partURL(target).path))
        let ranges = StubProtocol.requests.compactMap { $0.value(forHTTPHeaderField: "Range") }
        #expect(ranges == ["bytes=100000-"])
    }

    @Test func continuesFromExistingPartFile() async throws {
        StubProtocol.reset(content: content)
        let target = temporaryDirectory().appending(path: "video.mp4")
        try content.prefix(1234).write(to: FileDownloader.partURL(target))
        let downloader = FileDownloader(configuration: StubProtocol.configuration())
        try await downloader.download(variant("token=good"), to: target, refresh: { throw SourceError.notFound }, progress: { _, _ in })
        #expect(try Data(contentsOf: target) == content)
        #expect(StubProtocol.requests.first?.value(forHTTPHeaderField: "Range") == "bytes=1234-")
    }

    @Test func refetchesLinkAfter403() async throws {
        StubProtocol.reset(content: content)
        let target = temporaryDirectory().appending(path: "video.mp4")
        let refreshes = Mutex(0)
        let downloader = FileDownloader(configuration: StubProtocol.configuration())
        try await downloader.download(variant("token=expired"), to: target, refresh: {
            refreshes.withLock { $0 += 1 }
            return variant("token=good")
        }, progress: { _, _ in })
        #expect(refreshes.withLock { $0 } == 1)
        #expect(try Data(contentsOf: target) == content)
    }

    @Test func refetchesLinkPastExpiry() async throws {
        StubProtocol.reset(content: content)
        let target = temporaryDirectory().appending(path: "video.mp4")
        let downloader = FileDownloader(configuration: StubProtocol.configuration())
        try await downloader.download(variant("token=old", expiresAt: .now.addingTimeInterval(-5)), to: target,
                                      refresh: { variant("token=new") }, progress: { _, _ in })
        #expect(StubProtocol.requests.map { $0.url?.query } == ["token=new"])
    }

    @Test func refusesHLS() async throws {
        let target = temporaryDirectory().appending(path: "video.mp4")
        let downloader = FileDownloader(configuration: StubProtocol.configuration())
        await #expect(throws: SourceError.self) {
            try await downloader.download(variant("x", format: .hls), to: target, refresh: { throw SourceError.notFound },
                                          progress: { _, _ in })
        }
    }
}
