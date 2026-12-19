import Foundation
import FrameCore

extension MissAVSource: DirectoryProviding {
    public var creatorLabel: String { "女优" }
    public var directories: [BrowseDirectory] {
        [
            BrowseDirectory("actresses", title: "女优一览", symbol: "person.2.fill"),
            BrowseDirectory("genres", title: "类型", symbol: "square.grid.2x2.fill"),
            BrowseDirectory("uncensored", title: "无码", symbol: "film.fill"),
            BrowseDirectory("asia", title: "亚洲", symbol: "globe.asia.australia.fill"),
        ]
    }

    static let channels: [String: [ListQuery]] = [
        "uncensored": [
            ListQuery(id: "uncensored-leak", title: "无码流出"),
            ListQuery(id: "fc2", title: "FC2"),
            ListQuery(id: "heyzo", title: "HEYZO"),
            ListQuery(id: "tokyohot", title: "东京热"),
            ListQuery(id: "1pondo", title: "一本道"),
            ListQuery(id: "caribbeancom", title: "Caribbeancom"),
            ListQuery(id: "caribbeancompr", title: "Caribbeancompr"),
            ListQuery(id: "10musume", title: "10musume"),
            ListQuery(id: "pacopacomama", title: "Pacopacomama"),
            ListQuery(id: "gachinco", title: "Gachinco"),
            ListQuery(id: "xxxav", title: "XXX-AV"),
            ListQuery(id: "marriedslash", title: "人妻斩"),
            ListQuery(id: "naughty4610", title: "顽皮 4610"),
            ListQuery(id: "naughty0930", title: "顽皮 0930"),
        ],
        "asia": [
            ListQuery(id: "madou", title: "麻豆传媒"),
            ListQuery(id: "twav", title: "TWAV"),
            ListQuery(id: "furuke", title: "Furuke"),
        ],
    ]

    static let videoSorts = [
        FilterOption(id: "", title: "默认排序"),
        FilterOption(id: "released_at", title: "发行日期"),
        FilterOption(id: "published_at", title: "最近更新"),
        FilterOption(id: "saved", title: "收藏数"),
        FilterOption(id: "today_views", title: "今日观看"),
        FilterOption(id: "weekly_views", title: "本周观看"),
        FilterOption(id: "monthly_views", title: "本月观看"),
        FilterOption(id: "views", title: "总观看数"),
    ]

    public func filters(for query: ListQuery) -> FilterSchema {
        let sort = FilterGroup(id: "sort", title: "排序", options: Self.videoSorts)
        switch query.id {
        case "actresses":
            return FilterSchema(groups: [FilterGroup(id: "sort", title: "排序", options: [
                FilterOption(id: "videos", title: "按作品数"),
                FilterOption(id: "debut", title: "按出道时间"),
                FilterOption(id: "ranking", title: "女优排行"),
            ])])
        case "actress":
            let works = FilterGroup(id: "filters", title: "过滤", options: [
                FilterOption(id: "", title: "所有"),
                FilterOption(id: "individual", title: "单人作品"),
                FilterOption(id: "multiple", title: "多人作品"),
                FilterOption(id: "chinese-subtitle", title: "中文字幕"),
            ])
            return FilterSchema(groups: [works, sort])
        case "genre", "series":
            break
        default:
            guard Self.isChannel(query.id) else { return .empty }
        }
        return FilterSchema(groups: [sort])
    }

    private static func isChannel(_ id: String) -> Bool {
        channels.values.contains { $0.contains { $0.id == id } }
    }

    public func directory(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<BrowseEntry> {
        if let channels = Self.channels[query.id] {
            return Page(items: channels.map { BrowseEntry($0) }, next: nil)
        }
        guard query.id == "actresses" || query.id == "genres" else { throw SourceError.notFound }
        let number = max(1, cursor?.pageNumber ?? 1)
        let url = try directoryURL(query, number: number)
        return try await MissAVParser.directory(page(url), id: query.id, page: number)
    }

    func directoryURL(_ query: ListQuery, number: Int) throws -> URL {
        if query.id == "actresses", query.params["sort"] == "ranking" {
            return try Self.url(["actresses", "ranking"], number: number)
        }
        // The filter bar shows the first option when none is chosen, so request that order too.
        let sort = query.params["sort"] ?? (query.id == "actresses" ? "videos" : nil)
        return try Self.url([query.id], number: number, sort: sort)
    }

    func listURL(_ query: ListQuery, number: Int) throws -> URL {
        let path: [String]
        switch query.id {
        case "actress", "genre", "series":
            guard let slug = query.params["slug"] else { throw SourceError.notFound }
            path = [query.id == "actress" ? "actresses" : (query.id == "series" ? "series" : "genres"), slug]
        default:
            guard catalog.contains(where: { $0.id == query.id }) || Self.isChannel(query.id) else {
                throw SourceError.notFound
            }
            path = [query.id]
        }
        let filter = query.id == "actress" ? query.params["filters"] : nil
        return try Self.url(path, number: number, sort: query.params["sort"], filter: filter)
    }
}
