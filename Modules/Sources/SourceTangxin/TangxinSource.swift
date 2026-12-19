import Foundation
import FrameCore
import FrameNetwork
import SwiftSoup

public final class TangxinSource: VideoProviding, EndpointProviding {
    public static let id: SourceID = "tangxin"
    static let hosts = ["tangxinvlog.app", "tangxin01.xyz"]
    static let legacy = "tangxinvlog.pro"
    static let cdn = URL(string: "https://t.5gcdn.xyz/videos")!
    static func headers(_ host: String) -> [String: String] { ["Referer": "https://\(host)/"] }

    public let descriptor = SourceDescriptor(id: id, name: "流萤", symbol: "sparkles", kinds: [.video])
    private let mirrors = MirrorSet(mirrors: hosts)
    private let http: HTTPClient
    private let cache: TangxinCache
    private let portraits = TangxinPortraits()
    private let detailStreams = DetailStreams()

    public init(http: HTTPClient = HTTPClient(configuration: .ephemeral),
                cacheURL: URL? = URL.cachesDirectory.appending(path: "tangxin-index.plist")) {
        self.http = http
        cache = TangxinCache(file: cacheURL)
    }

    public func portrait(for query: ListQuery) async -> ImageRequest? {
        guard let name = creatorKey(for: query) else { return nil }
        return await portraits.lookup(name) {
            try await self.fetch("/artists/", host: Self.legacy, timeout: 3)
        }
    }

    private func fetch(_ path: String, host: String, timeout: TimeInterval = 12) async throws -> Data {
        guard let url = URL(string: "https://\(host)\(path)"), url.host == host else { throw SourceError.notFound }
        let request = URLRequest(url: url, timeoutInterval: timeout)
        do {
            let (data, response) = try await http.data(for: request, retries: 0)
            guard response.url?.scheme == "https", response.url?.host == host else {
                throw SourceError.site("流萤跳转到了未知站点")
            }
            return data
        } catch let status as HTTPStatusError where status.isTransient {
            throw status
        } catch { throw mapNetworkError(error) }
    }

    func load(_ path: String) async throws -> (Data, String) {
        do {
            return try await mirrors.perform { host in (try await self.fetch(path, host: host), host) }
        } catch { throw mapNetworkError(error) }
    }

    func index() async throws -> TangxinIndex {
        try await cache.get { try await self.load($0).0 }
    }

    var host: String { get async { await mirrors.state().current ?? Self.hosts[0] } }

    public func endpoints() async throws -> EndpointState { await mirrors.state() }

    public func select(_ id: String?) async throws -> EndpointState {
        if let id, !Self.hosts.contains(id) { throw SourceError.notFound }
        await mirrors.select(id)
        return await mirrors.state()
    }

    public func probe() async throws -> EndpointState {
        await mirrors.probe { host in
            let data = try await self.fetch("/search/", host: host)
            _ = try TangxinIndex.indexPath(String(decoding: data, as: UTF8.self))
        }
    }

    func linkID(_ url: URL) async throws -> String? {
        guard url.scheme == "https", let host = url.host?.lowercased(), url.port == nil,
              url.user == nil, url.password == nil else { return nil }
        var parts = url.path.split(separator: "/").map(String.init)
        if parts.first == "zh-tw" { parts.removeFirst() }
        guard parts.count == 2, TangxinItem.valid(parts[1]) else { return nil }
        if Self.hosts.contains(host), parts[0] == "v" { return parts[1] }
        guard host == Self.legacy, parts[0] == "videos" else { return nil }
        let data = try await fetch("/videos/\(parts[1])/", host: host)
        return try TangxinVideo.parse(data).id
    }

    private func video(_ ref: MediaRef) async throws -> (TangxinVideo, String) {
        guard ref.source == Self.id, ref.kind == .video, TangxinItem.valid(ref.id) else { throw SourceError.notFound }
        let (data, host) = try await load("/v/\(ref.id)/")
        let video = try TangxinVideo.parse(data)
        guard video.id == ref.id else { throw SourceError.parsing("流萤作品编号不匹配") }
        return (video, host)
    }

    public func detail(_ ref: MediaRef) async throws -> MediaDetail {
        let (video, host) = try await video(ref)
        let unit = UnitRef(media: ref, id: ref.id)
        await detailStreams.store(video.streams(host), for: unit)
        let artist = video.artist
        let summary = video.item.summary(host)
        let creators = artist.isEmpty ? [] : [
            Creator(name: artist, role: "博主", list: TangxinIndex.query("artist", artist), avatar: summary.cover)
        ]
        let labels = video.labels.map { Tag(title: $0, list: TangxinIndex.query("tag", $0)) }
        let stats = video.date.map { [Stat(symbol: "calendar", label: "发布", value: String($0.prefix(10)))] } ?? []
        return MediaDetail(summary: summary, description: video.note, tags: labels,
                           creators: creators, stats: stats, units: [MediaUnit(ref: unit, title: video.title, index: 0)],
                           webURL: URL(string: "https://\(host)/v/\(ref.id)/"))
    }

    public func streams(_ unit: UnitRef) async throws -> VideoStreams {
        guard unit.id == unit.media.id else { throw SourceError.notFound }
        if let cached = await detailStreams.take(for: unit) { return cached }
        let (video, host) = try await video(unit.media)
        return video.streams(host)
    }
}

struct TangxinVideo {
    let item: TangxinItem
    let url: URL
    let date: String?
    var id: String { item.id }
    var title: String { item.title }
    var artist: String { item.artist }
    var labels: [String] { item.tags }
    var note: String? { item.note == title || item.note.isEmpty ? nil : item.note }

    func streams(_ host: String) -> VideoStreams {
        let variant = VideoVariant(label: "原画", url: url, headers: TangxinSource.headers(host),
                                   format: .hls, isDefault: true)
        return VideoStreams(variants: [variant])
    }

    static func parse(_ data: Data) throws -> TangxinVideo {
        let doc = try SwiftSoup.parse(String(decoding: data, as: UTF8.self))
        for node in try doc.select("script[type=application/ld+json]").array() {
            let json = Data(try node.html().utf8)
            guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                  object["@type"] as? String == "VideoObject",
                  let title = object["name"] as? String, !title.isEmpty,
                  let raw = object["contentUrl"] as? String, let url = URL(string: raw),
                  url.scheme == "https", url.host == TangxinSource.cdn.host, url.user == nil,
                  url.password == nil, url.port == nil,
                  let match = url.path.wholeMatch(of: /\/videos\/([a-zA-Z0-9_-]{1,64})\/index\.m3u8/) else { continue }
            let artist = (object["creator"] as? [String: Any])?["name"] as? String ?? ""
            var seen = Set<String>()
            let tags = (object["keywords"] as? String ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            let duration = object["duration"] as? String ?? ""
            var clock = ""
            if let time = duration.wholeMatch(of: /PT(?:(\d{1,4})H)?(?:(\d{1,5})M)?(?:(\d{1,6})S)?/) {
                let minutes = (Int(time.1 ?? "0") ?? 0) * 60 + (Int(time.2 ?? "0") ?? 0)
                let seconds = minutes * 60 + (Int(time.3 ?? "0") ?? 0)
                if seconds > 0 { clock = String(format: "%d:%02d", seconds / 60, seconds % 60) }
            }
            let item = TangxinItem(id: String(match.1), title: title, artist: artist, tags: tags,
                                   duration: clock, note: object["description"] as? String ?? "")
            return TangxinVideo(item: item, url: url, date: object["uploadDate"] as? String)
        }
        throw SourceError.parsing("流萤未提供可识别的播放信息")
    }
}
