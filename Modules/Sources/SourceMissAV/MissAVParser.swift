import Foundation
import FrameCore
import SwiftSoup

enum MissAVParser {
    static func validID(_ id: String) -> Bool {
        id.count <= 150 && id.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_-]*/) != nil
            && id.contains(where: \.isNumber)
    }

    // The optional /dmNNN/ prefix varies by page. Never persist it in history.
    static func videoID(_ url: URL) -> String? {
        guard url.scheme == "https", MissAVSource.isSiteHost(url.host) else { return nil }
        var parts = url.path.split(separator: "/")
        if parts.first?.wholeMatch(of: /dm[0-9]+/) != nil { parts.removeFirst() }
        if let language = parts.first, ["cn", "en", "ja", "ko", "tw", "zh"].contains(language) { parts.removeFirst() }
        guard parts.count == 1, let id = parts.first.map(String.init), validID(id) else { return nil }
        return id.lowercased()
    }

    private static func image(_ value: String?) -> ImageRequest? {
        guard let value, let url = URL(string: value, relativeTo: MissAVSource.root)?.absoluteURL,
              url.scheme == "https", url.host != nil else { return nil }
        return ImageRequest(url: url, headers: MissAVSource.mediaHeaders)
    }

    private static func cards(_ document: Element) throws -> [MediaSummary] {
        var seen = Set<String>()
        var result = [MediaSummary]()
        for node in try document.select(".thumbnail").array() {
            guard let link = try node.select("a[href]").first(),
                  let url = URL(string: try link.attr("href"), relativeTo: MissAVSource.root)?.absoluteURL,
                  let id = videoID(url), !seen.contains(id) else { continue }
            let img = try node.select("img").first()
            let cover = try image(img?.attr("data-src")) ?? image(img?.attr("src"))
            let caption = try node.select("a.text-secondary, .truncate a").first()?.text() ?? ""
            let alt = try img?.attr("alt") ?? ""
            let title = (caption.isEmpty ? alt : caption).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let labels = try node.select("span").array().map { try $0.text() }
            let badges = labels.filter { $0.wholeMatch(of: /([0-9]+:)?[0-9]{1,2}:[0-9]{2}/) != nil }
            seen.insert(id)
            result.append(MediaSummary(ref: MissAVSource.ref(id), title: title, cover: cover, badges: badges, cornerLabel: versionLabel(id, labels: labels)))
        }
        return result
    }

    struct Home {
        var recent: [MediaSummary] = []
        var recommended: [MediaSummary] = []
        var random: [MediaSummary] = []
    }

    /// The public homepage includes several static rails, plus hidden batches
    /// for the random button. Ignore the empty personalized JS templates.
    static func home(_ html: String) throws -> Home {
        let doc = try SwiftSoup.parse(html)
        var result = Home()
        var groups = [[MediaSummary]]()
        for heading in try doc.select("h2").array() {
            guard let section = heading.parent()?.parent()?.parent() else { continue }
            switch try heading.text() {
            case "最近更新": result.recent = try cards(section)
            case "新作上市", "无码影片": groups.append(try cards(section))
            case "随机": result.random = try cards(section)
            default: break
            }
        }
        // Alternate the two public selections without repeating recent updates.
        var seen = Set(result.recent.map(\.ref))
        for index in 0..<(groups.map(\.count).max() ?? 0) {
            for group in groups where group.indices.contains(index) {
                if seen.insert(group[index].ref).inserted { result.recommended.append(group[index]) }
            }
        }
        result.recommended = Array(result.recommended.prefix(12))
        result.random = result.random.filter { seen.insert($0.ref).inserted }.shuffled()
        return result
    }

    static func listing(_ html: String, page: Int) throws -> Page<MediaSummary> {
        let doc = try SwiftSoup.parse(html)
        let items = try cards(doc)
        return try paged(items, document: doc, page: page)
    }

    private static func paged<T: Sendable>(_ items: [T], document doc: Document, page: Int) throws -> Page<T> {
        let links = try doc.select("a[href*=page], link[rel=next]").array()
        let more = try links.contains { link in
            let href = try link.attr("href")
            let query = URLComponents(string: href)?.queryItems
            return query?.contains { $0.name == "page" && (Int($0.value ?? "") ?? 0) > page } == true
        }
        return Page(items: items, next: more && !items.isEmpty ? .page(page + 1) : nil)
    }

    // Display names can be translations. Use the exact destination from the site.
    private static func destination(_ link: Element, directory: String, title: String) throws -> ListQuery? {
        guard let url = URL(string: try link.attr("href"), relativeTo: MissAVSource.root)?.absoluteURL,
              url.scheme == "https", MissAVSource.isSiteHost(url.host) else { return nil }
        let parts = url.path(percentEncoded: true).split(separator: "/")
        guard parts.count >= 3, parts.dropLast().last == Substring(directory),
              let slug = parts.last?.removingPercentEncoding, !slug.isEmpty, slug != "ranking",
              !title.isEmpty, !slug.contains("/"), slug != ".", slug != ".." else { return nil }
        return ListQuery(id: directory == "actresses" ? "actress" : (directory == "series" ? "series" : "genre"), title: title, params: ["slug": slug])
    }

    static func directory(_ html: String, id: String, page: Int, searching: Bool = false) throws -> Page<BrowseEntry> {
        let doc = try SwiftSoup.parse(html)
        let people = id == "actresses"
        let selector = people ? "li a[href*='/actresses/'] h4" : ".grid a.text-nord13[href*='/genres/']"
        var entries = [BrowseEntry]()
        var seen = Set<String>()
        for node in try doc.select(selector).array() {
            guard let link = people ? node.parent() : node,
                  let query = try destination(link, directory: id, title: node.text()),
                  let slug = query.params["slug"], seen.insert(slug).inserted else { continue }
            let parent = people ? link.parent()?.parent() : link.parent()
            let picture = people ? try parent?.select("img").first() : nil
            let avatar = try image(picture?.attr("data-src")) ?? image(picture?.attr("src"))
            let subtitle = try parent?.select("p").first()?.text() ?? link.select("span").first()?.text()
            entries.append(BrowseEntry(query, image: avatar, subtitle: subtitle))
        }
        if searching { return Page(items: entries, next: nil) }
        if entries.isEmpty, page == 1 { throw SourceError.parsing("未找到极光分类目录") }
        return try paged(entries, document: doc, page: page)
    }

    static func detail(_ html: String, ref: MediaRef, url: URL) throws -> MediaDetail {
        let doc = try SwiftSoup.parse(html)
        func meta(_ key: String) throws -> String? {
            let value = try doc.select("meta[property='\(key)']").first()?.attr("content")
            return value?.isEmpty == false ? value : nil
        }
        let title = try doc.select("h1").first()?.text() ?? meta("og:title") ?? ""
        guard !title.isEmpty, try !doc.select("video.player, .under_player, meta[property='og:video:duration']").isEmpty()
                || html.contains(".m3u8") else { throw SourceError.parsing("没有找到极光的视频详情") }
        let cover = try image(meta("og:image")) ?? image(doc.select("video").first()?.attr("data-poster"))
        var stats = [Stat(symbol: "number", label: "番号", value: workID(ref.id).uppercased())]
        if let date = try meta("og:video:release_date") {
            stats.append(Stat(symbol: "calendar", label: "发行", value: String(date.prefix(10))))
        }
        if let raw = try meta("og:video:duration"), let seconds = Int(raw), seconds > 0 {
            let clock = String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            stats.append(Stat(symbol: "clock", label: "时长", value: clock))
        }
        func links(_ path: String) throws -> [ListQuery] {
            var seen = Set<String>()
            // Restrict to the movie metadata, excluding navigation links such as VR.
            return try doc.select(".text-secondary a[href*='/\(path)/']").array().compactMap { link in
                let text = try link.text()
                guard let query = try destination(link, directory: path, title: text),
                      seen.insert(text).inserted else { return nil }
                return query
            }
        }
        let creators = try links("actresses").map { Creator(name: $0.title, role: "演员", list: $0) }
        let tags = try links("genres").map { FrameCore.Tag(title: $0.title, list: $0) }
        let summary = MediaSummary(ref: ref, title: title, cover: cover, cornerLabel: versionLabel(ref.id))
        let unit = MediaUnit(ref: UnitRef(media: ref, id: ref.id), title: "正片", index: 0)
        var detail = try MediaDetail(summary: summary, description: meta("og:description"), tags: tags, creators: creators,
                               stats: stats, units: [unit], related: cards(doc).filter { $0.ref != ref }, webURL: url)
        if let link = try doc.select(".text-secondary a[href*='/series/']").first() {
            detail.seriesList = try destination(link, directory: "series", title: link.text())
        }
        let versionLinks = try doc.select("a[href][role=menuitem], a[href]:contains(切换)").array()
        for link in versionLinks {
            guard let target = URL(string: try link.attr("href"), relativeTo: url),
                  let code = videoID(target), code != ref.id, workID(code) == workID(ref.id) else { continue }
            detail.otherVersions.append(MediaSummary(ref: MissAVSource.ref(code), title: title, cover: cover,
                                                     cornerLabel: versionLabel(code) ?? "普通版"))
        }
        return detail
    }
}

extension MissAVParser {
    static let editions = [
        ("-chinese-subtitle", "中文字幕"),
        ("-uncensored-leak", "无码影片"),
        ("-english-subtitle", "英文字幕"),
        ("-uncensored", "无码影片"),
    ]

    static func workID(_ id: String) -> String {
        guard let edition = editions.first(where: { id.hasSuffix($0.0) }) else { return id }
        return String(id.dropLast(edition.0.count))
    }

    static func versionLabel(_ id: String, labels: [String] = []) -> String? {
        labels.first { ["中文字幕", "无码影片", "英文字幕", "无码流出"].contains($0) }
            ?? editions.first(where: { id.hasSuffix($0.0) })?.1
    }
}
