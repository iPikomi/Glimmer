import Foundation
import FrameCore

/// JM's browsable lists and their filters.
enum JMLists {
    static func option(_ title: String, _ id: String) -> FilterOption { FilterOption(id: id, title: title) }

    static let orders = [
        option("最新", "new"), option("最多点赞", "tf"), option("总排行", "mv"),
        option("月排行", "mv_m"), option("周排行", "mv_w"), option("日排行", "mv_t"),
    ]
    static let weekdays = [
        option("周一", "1"), option("周二", "2"), option("周三", "3"), option("周四", "4"),
        option("周五", "5"), option("周六", "6"), option("周日", "7"), option("已完结", "0"),
    ]
    static let weekTypes = [option("全部", "all"), option("日漫", "manga"), option("韩漫", "hanman")]

    /// Ranking categories, which depend on the home section the ranking came from.
    static func categories(_ rankTag: String) -> [FilterOption] {
        switch rankTag {
        case "禁漫汉化组": return [option("禁漫汉化组", "禁漫汉化组")]
        case "hanManTypeMap": return [option("韩漫", "hanman"), option("韩漫 / 汉化", "hanman_chinese")]
        case "qiTaLeiTypeMap":
            return [option("其他类", "another"), option("其他漫画", "another_other"),
                    option("3D", "another_3d"), option("角色扮演", "another_cosplay")]
        default:
            return [
                option("最新A漫", "latest"), option("同人", "doujin"), option("同人 / 汉化", "doujin_chinese"),
                option("同人 / CG图集", "doujin_CG"), option("单本", "single"), option("单本 / 汉化", "single_chinese"),
                option("短篇", "short"), option("短篇 / 汉化", "short_chinese"), option("其他类", "another"),
                option("韩漫", "hanman"), option("韩漫 / 汉化", "hanman_chinese"), option("Cosplay", "another_cosplay"),
            ]
        }
    }

    static func rankTag(id: String, title: String) -> String {
        if id == "998" || title.contains("汉化组") || title.contains("漢化組") { return "禁漫汉化组" }
        if id == "999" || title.contains("韩漫") || title.contains("韓漫") { return "hanManTypeMap" }
        if id == "1000" || title.contains("其他") { return "qiTaLeiTypeMap" }
        return ""
    }

    static func ranking(title: String = "排行榜", rankTag: String = "", order: String = "mv_w") -> ListQuery {
        ListQuery(id: JMMapping.ListMode.ranking.rawValue, title: title, params: [
            "c": categories(rankTag).first?.id ?? "latest", "o": order, "rankTag": rankTag,
        ])
    }

    static func weekly(title: String = "每周更新", today: Int = JMSource.chinaWeekday()) -> ListQuery {
        ListQuery(id: JMMapping.ListMode.weekly.rawValue, title: title, params: ["date": String(today), "type": "all"])
    }

    static let latest = ListQuery(id: JMMapping.ListMode.latest.rawValue, title: "最新上架")

    static func filters(for query: ListQuery) -> FilterSchema {
        switch JMMapping.ListMode(rawValue: query.id) {
        case .ranking:
            FilterSchema(groups: [
                FilterGroup(id: "o", title: "排序", options: orders, defaults: ["new"]),
                FilterGroup(id: "c", title: "分类", options: categories(query.params["rankTag"] ?? "")),
            ])
        case .weekly:
            FilterSchema(groups: [
                FilterGroup(id: "date", title: "星期", options: weekdays),
                FilterGroup(id: "type", title: "类型", options: weekTypes, defaults: ["all"]),
            ])
        default:
            .empty
        }
    }
}

extension JMSource: ListFiltering {
    public var catalog: [ListQuery] { [JMLists.ranking(), JMLists.weekly(), JMLists.latest] }
    public func filters(for query: ListQuery) -> FilterSchema { JMLists.filters(for: query) }
}
