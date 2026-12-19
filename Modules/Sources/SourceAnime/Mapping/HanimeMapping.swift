import Foundation
import FrameCore

/// Parsed pages → the app's models.
enum HanimeMapping {
    static let referer = "https://\(HanimeDefaults.hosts[0])/"

    static func ref(_ code: String) -> MediaRef { MediaRef(source: HanimeSource.id, kind: .video, id: code) }

    static func image(_ url: URL?) -> ImageRequest? {
        url.map { ImageRequest(url: $0, headers: ["Referer": referer]) }
    }

    static func summary(_ card: HanimeParser.Card) -> MediaSummary {
        MediaSummary(ref: ref(card.code), title: card.title, subtitle: card.author, cover: image(card.cover),
                     badges: [card.duration, card.views].compactMap { $0 }, coverShape: shape(card.cover))
    }

    /// 里番 lists use portrait posters under /image/cover/; everything else is a 16:9 thumbnail.
    static func shape(_ url: URL?) -> CoverShape {
        url?.path.contains("/image/cover/") == true ? .portrait : .landscape
    }

    static func comment(_ node: HanimeParser.CommentNode) -> Comment {
        Comment(id: node.id, author: node.author, avatar: image(node.avatar), content: node.content,
                dateText: node.date, likes: node.likes, replyCount: node.replyCount)
    }

    static func detail(_ video: HanimeParser.Video, ref: MediaRef) -> MediaDetail {
        var stats: [Stat] = []
        if let views = video.views { stats.append(Stat(symbol: "eye", label: "观看", value: views)) }
        if let date = video.date { stats.append(Stat(symbol: "calendar", label: "上传", value: shortDate(date))) }

        var tags = video.tags
        if let genre = video.genre, !genre.isEmpty,
           let option = HanimeFilters.genres.first(where: { $0.id == genre }) {
            tags.insert(Tag(title: option.title, query: SearchQuery(keyword: "", selections: [HanimeFilters.genreKey: [option.id]])), at: 0)
        }

        // Each video on the site is its own work. The series playlist gets its own row; related
        // videos leave out the series so nothing shows twice.
        let series = video.playlist.filter { $0.code != video.code }.isEmpty ? nil
            : MediaCollection(title: video.playlistTitle?.nilIfEmpty ?? "系列", kind: video.playlistKind,
                              items: video.playlist.map(HanimeMapping.summary))
        let related = video.related.filter { card in
            card.code != video.code && !video.playlist.contains { $0.code == card.code }
        }

        let summary = MediaSummary(ref: ref, title: video.title, subtitle: video.artist, cover: image(video.cover),
                                   badges: video.sources.first.map { $0.height > 0 ? ["\($0.height)p"] : [] } ?? [],
                                   coverShape: .landscape)
        let creators = video.artist.map { name in
            [Creator(name: name, role: genreTitle(video.genre) ?? "作者", query: SearchQuery(keyword: name),
                     avatar: image(video.artistAvatar))]
        } ?? []
        return MediaDetail(
            summary: summary, description: video.description, tags: tags,
            creators: creators,
            stats: stats,
            units: [MediaUnit(ref: UnitRef(media: ref, id: video.code), title: "正片", index: 0, date: date(video.date))],
            related: related.map(HanimeMapping.summary),
            originalTitle: video.originalTitle == video.title ? nil : video.originalTitle,
            series: series,
            webURL: URL(string: "https://\(HanimeDefaults.hosts[0])/watch?v=\(video.code)"))
    }

    static func genreTitle(_ genre: String?) -> String? {
        guard let genre else { return nil }
        return HanimeFilters.genres.first { $0.id == genre }?.title
    }

    static func streams(_ sources: [HanimeParser.Source]) -> VideoStreams {
        let headers = ["Referer": referer, "User-Agent": HanimeDefaults.userAgent]
        // Prefer 1080p, then the highest below it; the user can switch in the player.
        let preferred = sources.first(where: \.isDefault)
            ?? sources.first(where: { $0.height > 0 && $0.height <= 1080 }) ?? sources.first
        var seen = Set<String>()
        let variants = sources.compactMap { source -> VideoVariant? in
            let label = source.height > 0 ? "\(source.height)p" : "自动"
            guard seen.insert(label).inserted else { return nil }
            let isHLS = source.url.pathExtension.lowercased() == "m3u8"
            return VideoVariant(label: label, url: source.url, headers: headers, format: isHLS ? .hls : .mp4,
                                expiresAt: HanimeParser.expiry(source.url), isDefault: source == preferred)
        }
        return VideoStreams(variants: variants)
    }

    /// "2026-12-10" → "26/12/10", short enough for a stat cell.
    static func shortDate(_ text: String) -> String {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4 else { return text }
        return "\(parts[0].suffix(2))/\(parts[1])/\(parts[2])"
    }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }
}
