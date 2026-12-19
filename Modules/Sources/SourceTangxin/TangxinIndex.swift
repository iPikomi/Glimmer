import Foundation
import FrameCore
import SwiftSoup

struct TangxinItem: Sendable {
    let id: String
    let title: String
    let artist: String
    let tags: [String]
    let duration: String
    let note: String

    static func valid(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-zA-Z0-9_-]{1,64}/) != nil
    }

    var ref: MediaRef { MediaRef(source: TangxinSource.id, kind: .video, id: id) }

    func summary(_ host: String) -> MediaSummary {
        let cover = TangxinSource.cdn.appending(path: "\(id)/cover.jpg")
        return MediaSummary(ref: ref, title: title, subtitle: artist,
                            cover: ImageRequest(url: cover, headers: TangxinSource.headers(host)),
                            cornerLabel: duration.isEmpty ? nil : duration)
    }

    static func normalized(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.lowercased()
    }
}

struct TangxinIndex: Sendable {
    let version: String
    let rows: [TangxinItem]
    let positions: [String: Int]
    let artists: [BrowseEntry]
    private let artistPreviews: [String: Int]
    let tags: [BrowseEntry]
    private let terms: [String]

    init(data: Data, version: String) throws {
        guard let records = try JSONSerialization.jsonObject(with: data) as? [[Any]], !records.isEmpty else {
            throw SourceError.parsing("流萤索引为空")
        }
        var rows = [TangxinItem](), positions = [String: Int](), terms = [String]()
        var previews = [String: Int]()
        var artists = [String: Int](), tags = [String: Int]()
        var skipped = 0
        for fields in records {
            // One malformed or repeated record must not take the whole source down.
            guard fields.count >= 6, let id = fields[0] as? String, TangxinItem.valid(id),
                  let title = fields[1] as? String, !title.isEmpty, let artist = fields[2] as? String,
                  let labels = fields[3] as? [String], let duration = fields[4] as? String,
                  let note = fields[5] as? String, positions[id] == nil else {
                skipped += 1
                continue
            }
            positions[id] = rows.count
            rows.append(TangxinItem(id: id, title: title, artist: artist, tags: labels, duration: duration, note: note))
            terms.append(TangxinItem.normalized(([title, artist, note] + labels).joined(separator: "\n")))
            if !artist.isEmpty {
                if previews[artist] == nil { previews[artist] = rows.count - 1 }
                artists[artist, default: 0] += 1
            }
            for label in Set(labels) where !label.isEmpty { tags[label, default: 0] += 1 }
        }
        // Mostly unreadable rows mean the format changed; keep the last good snapshot instead.
        guard !rows.isEmpty, skipped <= rows.count else { throw SourceError.parsing("流萤索引格式已变更") }
        self.version = version
        self.rows = rows
        self.positions = positions
        self.terms = terms
        self.artistPreviews = previews
        self.artists = Self.entries(artists, kind: "artist")
        self.tags = Self.entries(tags, kind: "tag")
    }

    static func query(_ kind: String, _ value: String) -> ListQuery {
        ListQuery(id: kind, title: value, params: ["name": value])
    }

    private static func entries(_ counts: [String: Int], kind: String) -> [BrowseEntry] {
        counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { BrowseEntry(query(kind, $0.key), subtitle: "\($0.value) 部") }
    }

    subscript(_ id: String) -> TangxinItem? { positions[id].map { rows[$0] } }

    func preview(_ artist: String, host: String) -> ImageRequest? {
        guard let position = artistPreviews[artist] else { return nil }
        return rows[position].summary(host).cover
    }

    func matching(_ query: SearchQuery) -> [TangxinItem] {
        let words = TangxinItem.normalized(query.keyword).split(whereSeparator: \.isWhitespace).map(String.init)
        let selected = query.selections["tag"]?.filter { !$0.isEmpty } ?? []
        return rows.indices.compactMap { i in
            guard selected.allSatisfy(rows[i].tags.contains), words.allSatisfy(terms[i].contains) else { return nil }
            return rows[i]
        }
    }

    static func indexPath(_ html: String) throws -> String {
        guard let search = try SwiftSoup.parse(html).select("#search[data-index]").first(),
              try search.attr("data-media-base") == TangxinSource.cdn.absoluteString,
              let path = try? search.attr("data-index"),
              path.wholeMatch(of: /\/search-index\.json(\?v=[A-Za-z0-9_-]+)?/) != nil else {
            throw SourceError.parsing("流萤没有提供有效的搜索索引")
        }
        return path
    }
}

/// Coalesce the home, search and directory requests. Only replace a usable snapshot after validation.
actor TangxinCache {
    private struct Snapshot: Codable {
        let version: String
        let data: Data
    }
    private var current: TangxinIndex?
    private var refreshAfter = Date.distantPast
    private var pending: Task<TangxinIndex, Error>?
    private let file: URL?

    init(file: URL?) { self.file = file }

    func get(_ load: @escaping @Sendable (String) async throws -> Data) async throws -> TangxinIndex {
        if let current, Date() < refreshAfter { return current }
        if let pending { return try await pending.value }
        let task = Task { try await self.refresh(load) }
        pending = task
        defer { pending = nil }
        return try await task.value
    }

    private func refresh(_ load: @Sendable (String) async throws -> Data) async throws -> TangxinIndex {
        if current == nil, let file, let bytes = try? Data(contentsOf: file),
           let stored = try? PropertyListDecoder().decode(Snapshot.self, from: bytes) {
            current = try? TangxinIndex(data: stored.data, version: stored.version)
        }
        do {
            let html = try await load("/search/")
            let path = try TangxinIndex.indexPath(String(decoding: html, as: UTF8.self))
            if let current, path.contains("?v="), current.version == path {
                refreshAfter = Date().addingTimeInterval(900)
                return current
            }
            let data = try await load(path)
            let next = try TangxinIndex(data: data, version: path)
            if let file, let encoded = try? PropertyListEncoder().encode(Snapshot(version: path, data: data)) {
                try? encoded.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
            }
            current = next
            refreshAfter = Date().addingTimeInterval(900)
            return next
        } catch {
            guard let current else { throw error }
            refreshAfter = Date().addingTimeInterval(60)
            return current
        }
    }
}
