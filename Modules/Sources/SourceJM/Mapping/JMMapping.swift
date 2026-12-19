import Foundation
import FrameCore

/// DTO → FrameCore models.
struct JMMapping: Sendable {
    /// Image host for covers and pages, nil when unknown (covers are then omitted).
    var imageHost: String?
    var referer: String?

    static let source: SourceID = "jm"

    static func ref(_ id: String) -> MediaRef { MediaRef(source: source, kind: .comic, id: id) }

    var imageHeaders: [String: String] {
        guard let referer else { return [:] }
        return ["Referer": referer]
    }

    func image(_ path: String) -> ImageRequest? {
        guard let imageHost, let url = URL(string: imageHost + path) else { return nil }
        return ImageRequest(url: url, headers: imageHeaders)
    }

    func cover(_ id: String) -> ImageRequest? { image("/media/albums/\(id)_3x4.jpg") }

    func summary(_ dto: JMComicDTO) -> MediaSummary {
        MediaSummary(ref: Self.ref(dto.id), title: dto.name, subtitle: dto.author.isEmpty ? nil : dto.author,
                     cover: cover(dto.id), badges: dto.categories.isEmpty ? Array(dto.tags.prefix(2)) : dto.categories)
    }

    func summary(_ dto: JMRelatedDTO) -> MediaSummary {
        MediaSummary(ref: Self.ref(dto.id), title: dto.name, subtitle: dto.author.isEmpty ? nil : dto.author.joined(separator: " / "),
                     cover: cover(dto.id), badges: dto.categories)
    }

    // MARK: Feed

    /// Sections that lead to novels, apps or videos, which this client does not show.
    static let unsupportedSections: Set<String> = [
        "禁漫小说", "禁漫书库", "禁漫書庫", "禁漫小說", "最新成人APP", "大人気エロ同人", "人気のエロ動画", "オススメ動画サイト",
    ]

    func feed(_ sections: [JMSectionDTO]) -> Feed {
        Feed(sections: sections
            .filter { !Self.unsupportedSections.contains($0.title.trimmingCharacters(in: .whitespaces)) && !$0.content.isEmpty }
            .map { section in
                FeedSection(id: section.id, title: section.title, items: section.content.prefix(12).map(summary),
                            more: Self.listQuery(for: section))
            })
    }

    enum ListMode: String {
        case promote, weekly, latest, ranking
    }

    static func listQuery(for section: JMSectionDTO) -> ListQuery? {
        let lower = "\(section.id) \(section.slug) \(section.type) \(section.filterValue)".lowercased()
        let title = section.title
        if title.contains("推荐") || title.contains("推薦") || section.id == "30" {
            return ListQuery(id: ListMode.promote.rawValue, title: title,
                             params: ["id": Int(section.id) != nil ? section.id : section.filterValue])
        }
        if section.id == "26" || title.hasSuffix("连载更新") || title.hasSuffix("連載更新") {
            return JMLists.weekly(title: title)
        }
        if ["998", "999", "1000"].contains(section.id) {
            return JMLists.ranking(title: title, rankTag: JMLists.rankTag(id: section.id, title: title), order: "new")
        }
        if title.contains("最新") || lower.contains("latest") {
            return ListQuery(id: ListMode.latest.rawValue, title: title)
        }
        return nil
    }

    // MARK: Search

    static let sortGroup = "o"

    static let searchSchema = FilterSchema(groups: [
        FilterGroup(id: sortGroup, title: "排序", options: [
            FilterOption(id: "mr", title: "最新"),
            FilterOption(id: "mv", title: "最多浏览"),
            FilterOption(id: "mp", title: "最多图片"),
            FilterOption(id: "tf", title: "最多爱心"),
        ], defaults: ["mr"]),
    ])

    // MARK: Detail

    func detail(_ dto: JMDetailDTO) -> MediaDetail {
        let ref = Self.ref(dto.id)
        let author = dto.authors.joined(separator: " / ")
        let head = MediaSummary(ref: ref, title: dto.name, subtitle: author.isEmpty ? nil : author,
                                cover: cover(dto.id), badges: [])
        let search = { (word: String) in SearchQuery(keyword: word) }
        var tags = dto.tags.map { Tag(title: $0, query: search($0)) }
        for extra in dto.works + dto.actors where !tags.contains(where: { $0.title == extra }) {
            tags.append(Tag(title: extra, query: search(extra)))
        }
        var stats = [
            Stat(symbol: "eye", label: "浏览", value: String(dto.totalViews)),
            Stat(symbol: "heart", label: "喜欢", value: String(dto.likes)),
            Stat(symbol: "text.bubble", label: "评论", value: String(dto.commentTotal)),
        ]
        if dto.totalPhotos > 0 { stats.append(Stat(symbol: "photo.on.rectangle", label: "页数", value: String(dto.totalPhotos))) }
        return MediaDetail(
            summary: head,
            description: dto.description.isEmpty ? nil : dto.description,
            tags: tags,
            creators: dto.authors.map { Creator(name: $0, role: "作者", query: search($0)) },
            stats: stats,
            units: Self.units(dto, ref: ref),
            related: dto.related.map(summary),
            remote: RemoteState(isFavorite: dto.isFavorite, commentCount: dto.commentTotal)
        )
    }

    /// Chapters in reading order. A one-shot comic is read by its own id.
    static func units(_ dto: JMDetailDTO, ref: MediaRef) -> [MediaUnit] {
        guard !dto.series.isEmpty else {
            return [MediaUnit(ref: UnitRef(media: ref, id: dto.id), title: "单章", index: 0)]
        }
        return dto.series.enumerated()
            .sorted { (Int($0.element.sort) ?? $0.offset) < (Int($1.element.sort) ?? $1.offset) }
            .enumerated()
            .map { index, item in
                let name = item.element.name.trimmingCharacters(in: .whitespaces)
                return MediaUnit(ref: UnitRef(media: ref, id: item.element.id),
                                 title: name.isEmpty ? "第 \(index + 1) 话" : name, index: index)
            }
    }

    // MARK: Pages

    func pages(_ dto: JMChapterImagesDTO, chapterId: String) throws -> ComicPages {
        guard let imageHost else { throw SourceError.needsConfig([JMConfiguration.Key.imageHosts]) }
        let pages = dto.images.compactMap { name -> ImageRequest? in
            let parts = name.split(separator: "?", maxSplits: 1).map(String.init)
            let path = parts[0].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[0]
            let encoded = parts.count > 1 ? path + "?" + parts[1] : path
            guard let url = URL(string: "\(imageHost)/media/photos/\(chapterId)/\(encoded)") else { return nil }
            return ImageRequest(url: url, headers: imageHeaders, transform: JMDescramble.forPage(chapterId: chapterId, image: name))
        }
        guard !pages.isEmpty else { throw SourceError.parsing("章节没有图片") }
        return ComicPages(pages: pages)
    }
}
