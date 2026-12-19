import Foundation
import FrameCore

extension MissAVSource: CreatorListing {
    public func isCreatorDirectory(_ query: ListQuery) -> Bool { query.id == "actresses" }

    public func creatorKey(for query: ListQuery) -> String? {
        query.id == "actress" ? query.params["slug"] : nil
    }

    public func searchCreators(_ name: String) async throws -> Page<BrowseEntry> {
        let word = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return try await directory(directories[0].query, cursor: nil) }
        let html = try await page(Self.url(["search", word]))
        // The site returns a single matching people block above paginated video results.
        return try MissAVParser.directory(html, id: "actresses", page: 1, searching: true)
    }
}

extension MissAVSource: RecommendationProviding {
    public func recommendations(for detail: MediaDetail) async -> MediaDetail {
        let code = MissAVParser.workID(detail.ref.id)
        async let versions = try? search(SearchQuery(keyword: code), cursor: nil)
        async let series = relatedWorks(for: detail, code: code)
        var result = detail
        let matches = await versions?.items ?? []
        result.otherVersions = Self.otherVersions(of: detail.ref, in: matches + detail.otherVersions)
        result.series = await series
        let shown = Set((result.otherVersions + (result.series?.items ?? [])).map(\.ref))
        result.related.removeAll { shown.contains($0.ref) }
        return result
    }

    static func otherVersions(of ref: MediaRef, in items: [MediaSummary]) -> [MediaSummary] {
        let code = MissAVParser.workID(ref.id)
        var seen: Set<MediaRef> = [ref]
        return items.compactMap { item in
            guard item.ref.source == ref.source, MissAVParser.workID(item.ref.id) == code,
                  seen.insert(item.ref).inserted else { return nil }
            var edition = item
            edition.cornerLabel = item.cornerLabel ?? MissAVParser.versionLabel(item.ref.id) ?? "普通版"
            return edition
        }
    }

    private func relatedWorks(for detail: MediaDetail, code: String) async -> MediaCollection? {
        let group: [MediaSummary]
        let title: String
        let kind: String
        if let series = detail.seriesList {
            group = (try? await list(series, cursor: nil).items) ?? []
            title = series.title
            kind = "同系列作品"
        } else if let match = code.firstMatch(of: /^([a-z][a-z0-9]{1,15})-([0-9]+)$/) {
            let prefix = String(match.1)
            let results = try? await search(SearchQuery(keyword: prefix), cursor: nil)
            group = results?.items.filter { $0.ref.id.hasPrefix(prefix + "-") } ?? []
            title = prefix.uppercased()
            kind = "同前缀作品"
        } else { return nil }
        var seen: Set<String> = [code]
        let others = group.filter { seen.insert(MissAVParser.workID($0.ref.id)).inserted }
        return others.isEmpty ? nil : MediaCollection(title: title, kind: kind, items: others)
    }
}
