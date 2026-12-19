import Foundation
import FrameCore

enum ChiguaHome {
    static let latest = ListQuery(id: "latest", title: "最近更新")
    static let hot = ListQuery(id: "category", title: "热门大瓜", params: ["slug": "rdsj"])
    static let chart = ListQuery(id: "category", title: "吃瓜榜单", params: ["slug": "mrdg"])

    static func group(_ slug: String) -> String {
        switch slug {
        case "wpcz", "mrdg", "rdsj", "bkdg", "cgxw": "精选与热点"
        case "whhl", "whmx", "hwcg", "rrcg", "ldcg", "yczq", "whhj", "sjb": "人物与见闻"
        case "mrds", "qghj", "51hd": "互动与活动"
        default: "更多主题"
        }
    }

    static func feed(_ front: Page<MediaSummary>, categories: [BrowseEntry], directory: BrowseDirectory) -> Feed {
        let shortcuts = [
            BrowseDirectory(query: hot, symbol: "flame.fill"),
            BrowseDirectory(query: latest, symbol: "clock.arrow.circlepath"),
            BrowseDirectory(query: chart, symbol: "chart.bar.fill"),
            directory
        ]
        let preferred = [("whhl", "网红"), ("whmx", "明星"), ("hwcg", "海外"), ("cgxw", "新闻"),
                         ("yczq", "原创"), ("sjb", "竞技"), ("mrds", "大赛")]
        let topics = preferred.compactMap { slug, title -> ListQuery? in
            guard var query = categories.first(where: { $0.query.params["slug"] == slug })?.query else { return nil }
            query.title = title
            return query
        }

        var seen = Set<MediaRef>()
        let all = front.items.filter { seen.insert($0.ref).inserted }
        let candidates = all.filter { $0.cover != nil } + all.filter { $0.cover == nil }
        let featured = candidates.filter { $0.badges.contains("热门") }
        // Keep the site's editorial ordering above the fold. Leave room for
        // the timeline even when the server returns a shortened first page.
        let focus = Array(candidates.prefix(min(5, max(1, all.count / 4))))
        let focusIDs = Set(focus.map(\.ref))
        let hotItems = Array(featured.filter { !focusIDs.contains($0.ref) }.prefix(min(6, all.count / 4)))
        let reserved = focusIDs.union(hotItems.map(\.ref))
        let rest = all.filter { !reserved.contains($0.ref) }.sorted {
            ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
        }
        let pool = rest.dropFirst(5).shuffled()
        let suggestions = Array(pool.prefix(min(12, pool.count / 4 * 4)))
        let used = Set(suggestions.map(\.ref))
        let timeline = rest.filter { !used.contains($0.ref) }
        let trending = FeedSection(id: "hot", title: "今日热议", items: hotItems, more: hot)
        let articles = ArticleFeed(focus: focus, shortcuts: shortcuts, trending: trending,
                                   suggestions: suggestions, topics: topics, latest: latest,
                                   firstPage: Page(items: timeline, next: front.next))
        return Feed(sections: [trending, FeedSection(id: "latest", title: "最新动态", items: timeline, more: latest)],
                    articles: articles)
    }
}
