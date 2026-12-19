import Foundation
import FrameCore

/// Search filters and browse lists. Option ids are the values the site expects (Traditional
/// Chinese); titles are what the app shows. "" means "not set".
enum HanimeFilters {
    static let genreKey = "genre"
    static let sortKey = "sort"
    static let dateKey = "date"
    static let durationKey = "duration"
    static let broadKey = "broad"
    /// Selections under this key, or any key starting with `tagGroupPrefix`, are sent as tags[].
    static let tagsKey = "tags"
    static let tagGroupPrefix = "tags:"
    static let keywordKey = "query"
    static let searchList = "search"

    static let genres: [FilterOption] = [
        FilterOption(id: "", title: "全部"),
        FilterOption(id: "裏番", title: "里番"),
        FilterOption(id: "泡麵番", title: "泡面番"),
        FilterOption(id: "Motion Anime", title: "Motion Anime"),
        FilterOption(id: "3DCG", title: "3DCG"),
        FilterOption(id: "2.5D", title: "2.5D"),
        FilterOption(id: "2D動畫", title: "2D 动画"),
        FilterOption(id: "AI生成", title: "AI 生成"),
        FilterOption(id: "MMD", title: "MMD"),
        FilterOption(id: "Cosplay", title: "Cosplay"),
        FilterOption(id: "新番預告", title: "新番预告"),
    ]

    static let sorts: [FilterOption] = [
        FilterOption(id: "", title: "默认"),
        FilterOption(id: "最新上市", title: "最新上市"),
        FilterOption(id: "最新上傳", title: "最新上传"),
        FilterOption(id: "本日排行", title: "本日排行"),
        FilterOption(id: "本週排行", title: "本周排行"),
        FilterOption(id: "本月排行", title: "本月排行"),
        FilterOption(id: "觀看次數", title: "观看次数"),
        FilterOption(id: "讚好比例", title: "点赞比例"),
        FilterOption(id: "時長最長", title: "时长最长"),
        FilterOption(id: "他們在看", title: "他们在看"),
    ]

    static func dates(now: Date = Date()) -> [FilterOption] {
        let relative = [
            FilterOption(id: "", title: "全部时间"),
            FilterOption(id: "過去 24 小時", title: "过去 24 小时"),
            FilterOption(id: "過去 2 天", title: "过去 2 天"),
            FilterOption(id: "過去 1 週", title: "过去 1 周"),
            FilterOption(id: "過去 1 個月", title: "过去 1 个月"),
            FilterOption(id: "過去 3 個月", title: "过去 3 个月"),
            FilterOption(id: "過去 1 年", title: "过去 1 年"),
        ]
        let year = Calendar(identifier: .gregorian).component(.year, from: now)
        return relative + stride(from: year, through: 1990, by: -1).map { FilterOption(id: "\($0) 年", title: "\($0) 年") }
    }

    static let durations: [FilterOption] = [
        FilterOption(id: "", title: "全部时长"),
        FilterOption(id: "1 分鐘 +", title: "1 分钟以上"),
        FilterOption(id: "5 分鐘 +", title: "5 分钟以上"),
        FilterOption(id: "10 分鐘 +", title: "10 分钟以上"),
        FilterOption(id: "20 分鐘 +", title: "20 分钟以上"),
        FilterOption(id: "30 分鐘 +", title: "30 分钟以上"),
        FilterOption(id: "60 分鐘 +", title: "60 分钟以上"),
        FilterOption(id: "0 - 10 分鐘", title: "10 分钟以内"),
        FilterOption(id: "0 - 20 分鐘", title: "20 分钟以内"),
    ]

    static let broad = FilterGroup(id: broadKey, title: "标签匹配", options: [
        FilterOption(id: "", title: "包含全部标签"),
        FilterOption(id: "on", title: "包含任一标签"),
    ])

    static func searchSchema(tagGroups: [HanimeParser.TagGroup]) -> FilterSchema {
        var groups = [
            FilterGroup(id: genreKey, title: "类型", options: genres),
            FilterGroup(id: sortKey, title: "排序", options: sorts),
            FilterGroup(id: dateKey, title: "发布时间", options: dates()),
            FilterGroup(id: durationKey, title: "时长", options: durations),
        ]
        if !tagGroups.isEmpty {
            groups.append(broad)
            groups += tagGroups.map { group in
                FilterGroup(id: tagGroupPrefix + group.title, title: group.title,
                            options: group.options.map { FilterOption(id: $0.0, title: $0.1) }, multiple: true)
            }
        }
        return FilterSchema(groups: groups)
    }

    // MARK: Lists

    static let catalog: [ListQuery] = [
        ListQuery(id: searchList, title: "本日排行", params: [sortKey: "本日排行"]),
        ListQuery(id: searchList, title: "本周排行", params: [sortKey: "本週排行"]),
        ListQuery(id: searchList, title: "本月排行", params: [sortKey: "本月排行"]),
        ListQuery(id: searchList, title: "最新上市", params: [sortKey: "最新上市"]),
        ListQuery(id: searchList, title: "最新上传", params: [sortKey: "最新上傳"]),
    ] + genres.dropFirst().map { ListQuery(id: searchList, title: $0.title, params: [genreKey: $0.id]) }

    /// Filters a list offers: everything its own query does not already fix.
    static func filters(for query: ListQuery) -> FilterSchema {
        var groups: [FilterGroup] = []
        if query.params[genreKey] == nil || query.params[genreKey]?.isEmpty == true {
            groups.append(FilterGroup(id: genreKey, title: "类型", options: genres))
        }
        let fixedSort = catalog.contains { $0.params == [sortKey: query.params[sortKey] ?? "-"] && $0.title == query.title }
        if !fixedSort {
            groups.append(FilterGroup(id: sortKey, title: "排序", options: sorts))
        }
        groups.append(FilterGroup(id: dateKey, title: "发布时间", options: dates()))
        groups.append(FilterGroup(id: durationKey, title: "时长", options: durations))
        return FilterSchema(groups: groups)
    }

    /// A list's parameters as search parameters. Multi-valued tags are joined with "|".
    static func parameters(_ list: ListQuery) -> [(String, String)] {
        var items: [(String, String)] = []
        for key in [keywordKey, genreKey, sortKey, dateKey, durationKey, broadKey] {
            if let value = list.params[key], !value.isEmpty { items.append((key, value)) }
        }
        for tag in (list.params[tagsKey] ?? "").split(separator: "|") where !tag.isEmpty {
            items.append(("tags[]", String(tag)))
        }
        return items
    }

    static func parameters(_ query: SearchQuery) -> [(String, String)] {
        var items: [(String, String)] = []
        let keyword = query.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !keyword.isEmpty { items.append((keywordKey, keyword)) }
        for key in [genreKey, sortKey, dateKey, durationKey, broadKey] {
            if let value = query.selections[key]?.first, !value.isEmpty { items.append((key, value)) }
        }
        var tags: [String] = []
        for (key, values) in query.selections.sorted(by: { $0.key < $1.key })
        where key == tagsKey || key.hasPrefix(tagGroupPrefix) {
            for value in values where !value.isEmpty && !tags.contains(value) { tags.append(value) }
        }
        items += tags.map { ("tags[]", $0) }
        return items
    }

    /// A site search link ("查看更多") as a list.
    static func list(title: String, items: [(String, String)]) -> ListQuery {
        var params: [String: String] = [:]
        var tags: [String] = []
        for (key, value) in items {
            switch key {
            case "tags[]": tags.append(value)
            case keywordKey, genreKey, sortKey, dateKey, durationKey, broadKey: params[key] = value
            default: break
            }
        }
        if !tags.isEmpty { params[tagsKey] = tags.joined(separator: "|") }
        return ListQuery(id: searchList, title: title, params: params)
    }
}
