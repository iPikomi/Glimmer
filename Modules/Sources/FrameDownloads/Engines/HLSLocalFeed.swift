import Foundation
import Network
import FrameCore
import FrameNetwork

/// AVAssetDownloadTask runs in a separate process that can drop source-specific HTTP
/// headers. Provide a loopback-only view of a finite MPEG-TS playlist.
/// The system downloader still creates and validates the offline media package.
@MainActor
final class HLSLocalFeed {
    private let token = UUID().uuidString
    private let variant: VideoVariant
    private var listener: NWListener
    private struct Resource: Hashable {
        enum Kind { case playlist, clear, encrypted, key }
        let url: URL
        let kind: Kind
    }
    /// System progress can stay at zero for a standalone media playlist. Count
    /// successful distinct segments, reserving the last percent for packaging.
    private var segmentCount = 0
    private var received = Set<URL>()
    private(set) var receivedBytes = 0
    var segmentFraction: Double {
        segmentCount > 0 ? min(0.99, Double(received.count) / Double(segmentCount)) : 0
    }

    func recordSegment(_ url: URL, bytes: Int) {
        if segmentCount > 0, received.insert(url).inserted { receivedBytes += bytes }
    }

    private var stored = Set<URL>()
    private let keys: OfflineHLSKeys?
    private var paths: [String: Resource] = [:]
    private var indexes: [Resource: String] = [:]
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let client: HTTPClient
    private var ready: CheckedContinuation<NWEndpoint.Port, any Error>?
    /// The port the system downloader was given. A restarted listener binds it again.
    private var port: NWEndpoint.Port?
    private var stopped = false
    var failure: SourceError?

    init(variant: VideoVariant, keys: OfflineHLSKeys? = nil) throws {
        self.keys = keys
        self.variant = variant
        listener = try Self.makeListener(port: .any)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        client = HTTPClient(configuration: config)
    }

    private static func makeListener(port: NWEndpoint.Port) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        return try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        paths["/\(token)/index.m3u8"] = Resource(url: variant.url, kind: .playlist)
        let port = try await listen()
        self.port = port
        return URL(string: "http://127.0.0.1:\(port)/\(token)/index.m3u8")!
    }

    /// iOS can reclaim a listening socket while the app is suspended. Bind the same port
    /// again, so the URLs the system downloader already holds keep working.
    func resumeListening() async throws {
        guard !stopped, let port else { return }
        if case .ready = listener.state { return }
        listener.cancel()
        listener = try Self.makeListener(port: port)
        _ = try await listen()
    }

    private func listen() async throws -> NWEndpoint.Port {
        let current = listener
        current.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        let id = ObjectIdentifier(current)
        current.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                // Ignore a listener that was replaced by resumeListening.
                guard let self, ObjectIdentifier(self.listener) == id, let ready = self.ready else { return }
                switch state {
                case .ready:
                    guard let port = self.listener.port else { return }
                    self.ready = nil
                    ready.resume(returning: port)
                case .failed, .cancelled, .waiting:
                    self.ready = nil
                    ready.resume(throwing: SourceError.site("无法启动本地下载服务"))
                default: break
                }
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            current.start(queue: .main)
        }
    }

    func stop() {
        stopped = true
        listener.cancel()
        client.session.invalidateAndCancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < 32 else { connection.cancel(); return }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .main)
        receive(connection, previous: Data())
    }

    private func receive(_ connection: NWConnection, previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, done, error in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                guard let bytes, error == nil, previous.count + bytes.count <= 16384 else {
                    self.close(connection)
                    return
                }
                let data = previous + bytes
                let text = String(decoding: data, as: UTF8.self)
                if !text.contains("\r\n\r\n"), !done { self.receive(connection, previous: data); return }
                let request = text.prefix(while: { !$0.isNewline }).split(separator: " ")
                guard request.count == 3, request[0] == "GET", let resource = self.paths[String(request[1])] else {
                    self.reply(connection, status: "404 Not Found")
                    return
                }
                await self.serve(resource, to: connection)
            }
        }
    }

    private func serve(_ resource: Resource, to connection: NWConnection) async {
        var request = URLRequest(url: resource.url)
        request.allHTTPHeaderFields = variant.headers
        do {
            let (data, response) = try await client.data(for: request)
            switch resource.kind {
            case .playlist:
                let playlist = try rewrite(String(decoding: data, as: UTF8.self), base: response.url ?? resource.url)
                try await prepareKeys()
                reply(connection, body: Data(playlist.utf8), type: "application/vnd.apple.mpegurl")
            case .key:
                throw SourceError.notFound
            case .clear, .encrypted:
                let valid = resource.kind == .clear ? data.first == 0x47 : !data.isEmpty && data.count.isMultiple(of: 16)
                guard valid else { throw SourceError.parsing("视频分片格式异常") }
                recordSegment(resource.url, bytes: data.count)
                reply(connection, body: data, type: "video/mp2t")
            }
        } catch {
            failure = mapNetworkError(error) as? SourceError ?? .site("无法获取下载分片")
            reply(connection, status: "502 Bad Gateway")
        }
    }

    /// The key never passes through the loopback HTTP server. Only an opaque
    /// reference is persisted in the system package, scoped to this download.
    private func prepareKeys() async throws {
        for (resource, reference) in indexes where resource.kind == .key && !stored.contains(resource.url) {
            guard let keys, let id = URL(string: reference)?.lastPathComponent else { throw SourceError.notFound }
            var request = URLRequest(url: resource.url)
            request.allHTTPHeaderFields = variant.headers
            let (data, response) = try await client.data(for: request)
            guard !stopped, response.url == resource.url else { throw SourceError.site("离线播放信息不可用") }
            try keys.save(data, id: id)
            stored.insert(resource.url)
        }
    }

    private func route(_ path: String, base: URL, kind: Resource.Kind) throws -> String {
        guard let url = URL(string: path, relativeTo: base)?.absoluteURL,
              url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
              let host = url.host?.lowercased(),
              variant.downloadHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              kind != .key || host == base.host?.lowercased() else {
            throw SourceError.site("未识别的下载分片地址")
        }
        let resource = Resource(url: url, kind: kind)
        if let local = indexes[resource] { return local }
        let ext = kind == .playlist ? "m3u8" : (kind == .key ? "key" : "ts")
        let path = "/\(token)/\(indexes.count).\(ext)"
        let local = kind == .key ? "glimmer-hls://local/\(token)-\(indexes.count).key" : path
        if kind != .key { paths[path] = resource }
        indexes[resource] = local
        return local
    }

    func rewrite(_ text: String, base: URL) throws -> String {
        let master = text.contains("#EXT-X-STREAM-INF:")
        guard text.hasPrefix("#EXTM3U"), !text.contains("#EXT-X-BYTERANGE"),
              master || text.contains("#EXT-X-ENDLIST") else {
            throw SourceError.parsing("不支持此下载清单")
        }
        var encrypted = false
        let result = try text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "#EXT-X-KEY:METHOD=NONE" {
                encrypted = false
                return line
            }
            if line.hasPrefix("#EXT-X-KEY:") {
                // Only the standard same-origin identity form. AVFoundation receives the
                // original encrypted segments and handles playback using its resource loader.
                guard !master, let fields = line.wholeMatch(of: /#EXT-X-KEY:METHOD=AES-128,URI="([^"]+)"(,IV=0x[a-fA-F0-9]{1,32})?/) else {
                    throw SourceError.parsing("不支持此 HLS 加密格式")
                }
                encrypted = true
                let local = try route(String(fields.1), base: base, kind: .key)
                return "#EXT-X-KEY:METHOD=AES-128,URI=\"\(local)\"\(fields.2 ?? "")"
            }
            if line.hasPrefix("#") {
                guard !line.contains("URI=") else { throw SourceError.parsing("不支持此外部 HLS 资源") }
                return line
            }
            if line.isEmpty { return line }
            return try route(line, base: base, kind: master ? .playlist : (encrypted ? .encrypted : .clear))
        }.joined(separator: "\n")
        if !master, base == variant.url {
            segmentCount = indexes.keys.count { $0.kind == .clear || $0.kind == .encrypted }
        }
        return result
    }

    private func reply(_ connection: NWConnection, status: String = "200 OK", body: Data = Data(),
                       type: String = "text/plain") {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close(connection) }
        })
    }

    private func close(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = nil
        connection.cancel()
    }
}
