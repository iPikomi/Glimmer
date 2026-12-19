import CryptoKit
import Foundation
import FrameCore
import SwiftSoup

enum ChiguaParser {
    static func validSlug(_ slug: String) -> Bool { slug.wholeMatch(of: /[a-zA-Z0-9_-]{1,80}/) != nil }

    static func image(_ value: String) -> ImageRequest? {
        guard let url = URL(string: value), ChiguaImages.accepts(url) else { return nil }
        return ImageRequest(url: url, provider: ChiguaSource.id)
    }

    /// Thumbnails can be attached to the anchor itself or to a child.
    fileprivate static func thumbnail(in node: Element) throws -> ImageRequest? {
        let keys = ["z-bg-loader-url", "x-bg-loader-url", "z-image-loader-url", "x-image-loader-url", "data-src", "src"]
        let selector = keys.map { "[\($0)]" }.joined(separator: ", ")
        for element in try node.select(selector).array() {
            for key in keys where element.hasAttr(key) {
                if let request = try image(element.attr(key)) { return request }
            }
        }
        return nil
    }

    static func category(_ link: Element) throws -> ListQuery? {
        let href = try link.attr("href")
        guard let path = href.wholeMatch(of: #/\/category\/([a-zA-Z0-9_-]{1,80})\/?/#) else { return nil }
        let title = try link.text()
        guard !title.isEmpty, title.count < 40 else { return nil }
        return ListQuery(id: "category", title: title, params: ["slug": String(path.1)])
    }

    static func categories(_ html: String) throws -> [BrowseEntry] {
        let document = try SwiftSoup.parse(html)
        var seen = Set<String>()
        let entries = try document.select("a[href^=/category/]").array().compactMap { link -> BrowseEntry? in
            guard let query = try category(link), let slug = query.params["slug"],
                  seen.insert(slug).inserted else { return nil }
            return BrowseEntry(query, group: ChiguaHome.group(slug))
        }
        guard !entries.isEmpty else { throw SourceError.parsing("未找到掠影分类") }
        return entries
    }

    static func listing(_ html: String, prefix: String, number: Int, verifyOrigin: Bool = false) throws -> Page<MediaSummary> {
        let document = try SwiftSoup.parse(html)
        if verifyOrigin {
            let canonical = try document.select("link[rel=canonical]").first()?.attr("href") ?? ""
            guard ["https://51cg1.com/", "https://chigua.com/"].contains(canonical) else {
                throw SourceError.site("未识别的内容站")
            }
        }
        var items: [MediaSummary] = []
        var seen = Set<String>()
        for card in try document.select("a[href] > .post-card").array() {
            guard try card.select(".post-card-ads, [data-ad_id]").isEmpty(),
                  let href = try card.parent()?.attr("href"),
                  let link = URL(string: href, relativeTo: ChiguaSource.root)?.absoluteURL,
                  let id = ChiguaSource.articleID(link),
                  let title = try card.select(".post-card-title").first()?.text(),
                  !title.isEmpty, seen.insert(id).inserted else { continue }
            let cover = try thumbnail(in: card)
            let hot = try card.select(".post-card-info--hot").first() != nil
            let time = try card.select("time").first()
            let labels = try card.select(".post-card-tag").array().map { try $0.text() }
            let topic = labels.first { !["今日吃瓜", "热门大瓜", "必看大瓜", "热门"].contains($0) } ?? labels.first
            let subtitle = [try time?.text(), topic].compactMap { $0 }.joined(separator: " · ")
            var item = MediaSummary(ref: ChiguaSource.ref(id), title: title, subtitle: subtitle,
                                    cover: cover, badges: hot ? ["热门"] : [])
            if let stamp = try time?.attr("datetime") {
                item.publishedAt = try? Date(stamp, strategy: .iso8601)
            }
            items.append(item)
        }
        if items.isEmpty {
            if prefix.hasPrefix("/search/"), html.contains("没有找到") || html.contains("暂无搜索结果") {
                return Page(items: [], next: nil)
            }
            throw SourceError.parsing("未找到掠影文章列表")
        }
        let expected = (prefix + "\(number + 1)/").removingPercentEncoding ?? ""
        let hasNext = try document.select("a[href]").array().contains {
            try $0.attr("href").removingPercentEncoding == expected
        }
        return Page(items: items, next: hasNext ? .page(number + 1) : nil)
    }

    struct Article {
        var detail: MediaDetail
        var streams: [UnitRef: VideoStreams]
    }

    static func article(_ html: String, ref: MediaRef) throws -> Article {
        let doc = try SwiftSoup.parse(html)
        if let href = try doc.select("link[rel=canonical]").first()?.attr("href") {
            guard let url = URL(string: href, relativeTo: ChiguaSource.root)?.absoluteURL,
                  ChiguaSource.articleID(url) == ref.id else { throw SourceError.parsing("文章编号不匹配") }
        }
        guard let body = try doc.select(".post-content[itemprop=articleBody]").first(),
              let title = try doc.select("h1.post-title").first()?.text(), !title.isEmpty else {
            throw SourceError.parsing("找不到文章正文")
        }
        var parser = BodyParser(ref: ref)
        try parser.read(body)
        guard !parser.blocks.isEmpty else { throw SourceError.parsing("正文为空或页面已变更") }
        let byline = try doc.select("article [itemprop=author], .post-meta [itemprop=name]").first()?.text()
        let date = try doc.select("article time").first()?.text()
        let summary = MediaSummary(ref: ref, title: title, subtitle: byline, cover: parser.cover)
        var tags = [FrameCore.Tag]()
        var seen = Set<String>()
        for link in try doc.select("article a[href^=/category/], article .tags a[href]").array() {
            let name = try link.text()
            guard !name.isEmpty, name.count < 40, seen.insert(name).inserted else { continue }
            let list = try category(link)
            tags.append(FrameCore.Tag(title: name, query: list == nil ? SearchQuery(keyword: name) : nil, list: list))
        }
        var related: [MediaSummary] = []
        var positions: [String: Int] = [:]
        for a in try doc.select(".post-near a[href], .hot-news-section a[href]").array() {
            guard let url = URL(string: try a.attr("href"), relativeTo: ChiguaSource.root)?.absoluteURL,
                  let id = ChiguaSource.articleID(url), id != ref.id else { continue }
            let cover = try thumbnail(in: a)
            if let position = positions[id] {
                if related[position].cover == nil { related[position].cover = cover }
                continue
            }
            let name = try a.select(".post-near-span > span:not(.prev-t)").first()?.text() ?? a.text()
            guard !name.isEmpty else { continue }
            positions[id] = related.count
            related.append(MediaSummary(ref: ChiguaSource.ref(id), title: name, cover: cover))
        }
        let stats = date.map { [Stat(symbol: "calendar", label: "发布", value: $0)] } ?? []
        var detail = MediaDetail(summary: summary, tags: tags, stats: stats, units: parser.units,
                                 related: related, webURL: ChiguaSource.root.appending(path: "archives/\(ref.id)/"))
        detail.article = ArticleBody(blocks: parser.blocks, previewSources: parser.streams.compactMapValues(\.preferred))
        return Article(detail: detail, streams: parser.streams)
    }
}

private struct BodyParser {
    let ref: MediaRef
    var blocks: [ArticleBlock] = []
    var units: [MediaUnit] = []
    var streams: [UnitRef: VideoStreams] = [:]
    var cover: ImageRequest?
    var occurrences: [String: Int] = [:]
    var buffer = ""
    var spans: [ArticleSpan] = []

    mutating func append(_ content: ArticleBlock.Content, key: String, imageLink: ArticleLink? = nil) {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let n = occurrences[hash, default: 0] + 1
        occurrences[hash] = n
        blocks.append(ArticleBlock(id: "\(hash)-\(n)", content: content, imageLink: imageLink))
    }

    mutating func flush(heading: Bool = false) {
        defer { buffer = ""; spans.removeAll(keepingCapacity: true) }
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = heading ? "title:" : ""
        if spans.isEmpty {
            guard !text.isEmpty else { return }
            append(heading ? .heading(text) : .paragraph(text), key: prefix + text)
        } else {
            if !buffer.isEmpty { spans.append(.text(buffer)) }
            let plain = spans.map { span in
                switch span {
                case .text(let value): value
                case .link(let link): link.title
                }
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            append(.linkedText(spans, heading: heading), key: prefix + plain)
        }
    }

    mutating func read(_ body: Element) throws {
        var footer = false
        for node in body.children().array() {
            if node.hasClass("post-actions") || node.hasClass("post-near") { break }
            if node.tagName() == "hr", try node.nextElementSibling()?.tagName() == "blockquote" { footer = true }
            // Some articles end with a genuine next-story button after the divider.
            // Keep these links without importing the site's promotional footer.
            if footer {
                if node.tagName() == "p", try linkedCard(node) { continue }
                for anchor in try node.select("a[href]").array() {
                    guard let target = try link(anchor) else { continue }
                    if case .web = target.destination { continue }
                    try visit(anchor)
                    flush()
                }
                continue
            }
            switch node.tagName() {
            case "blockquote":
                // Skip the standard address/download banner above the body.
                guard try node.select("a[href$=app.html], a[href$=qun.html]").isEmpty() else { continue }
                try visit(node)
            case "p", "ul", "ol", "figure", "img", "a", "h2", "h3", "h4": try visit(node)
            case "div" where node.hasClass("dplayer"): try video(node)
            case "div" where !node.hasClass("txt-apps") && !node.hasClass("ad-item"):
                // Some editors put a standalone link button inside a wrapper.
                for child in node.children().array() where child.tagName() == "a" || child.tagName() == "p" {
                    try visit(child)
                    flush()
                }
            default: continue
            }
            flush(heading: ["h2", "h3", "h4"].contains(node.tagName()))
        }
    }

    func link(_ node: Element, label: String? = nil) throws -> ArticleLink? {
        guard !node.hasAttr("data-ad_id"), !node.hasClass("tjtagmanager") else { return nil }
        let raw = try node.attr("href").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = ChiguaSource.root.appending(path: "archives/\(ref.id)/")
        guard !raw.isEmpty, raw != "#", let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              let host = url.host?.lowercased(), !host.isEmpty,
              ["https", "http"].contains(url.scheme), url.user == nil, url.password == nil else { return nil }
        let title = try label ?? node.text()
        let destination: ArticleLink.Destination
        if let id = ChiguaSource.articleID(url) {
            guard id != ref.id else { return nil }
            destination = .article(ChiguaSource.ref(id))
        } else if url.scheme == "https", url.port == nil, ChiguaRoutes.trusted(host),
                  let match = url.path.wholeMatch(of: #/\/category\/([a-zA-Z0-9_-]{1,80})\/?/#) {
            destination = .category(ListQuery(id: "category", title: title, params: ["slug": String(match.1)]))
        } else if url.scheme == "https", url.port == nil, ChiguaRoutes.trusted(host),
                  let match = url.path.wholeMatch(of: #/\/(?:search|tag)\/([^/]+)\/?/#) {
            destination = .search(SearchQuery(keyword: String(match.1)))
        } else {
            destination = .web
        }
        return ArticleLink(url: url, title: title.isEmpty ? host : title, destination: destination)
    }

    /// Gallery roundups put a picture and a button in either order in the
    /// same paragraph. Merge them only if both point to the same article.
    mutating func linkedCard(_ node: Element) throws -> Bool {
        let links = try node.select("a[href]").array()
        guard links.count == 2, let first = try link(links[0]), let second = try link(links[1]),
              case .article(let a) = first.destination, case .article(let b) = second.destination, a == b,
              let image = try node.select("a img").first(),
              let button = links.first(where: { $0.hasClass("btn") }),
              try node.text() == button.text(), let target = try link(button) else { return false }
        try picture(image, target: target)
        return true
    }

    mutating func picture(_ element: Element, target: ArticleLink? = nil) throws {
        flush()
        guard let request = try ChiguaParser.thumbnail(in: element) else {
            if let target { spans.append(.link(target)); flush() }
            else if element.hasAttr("z-image-loader-url") {
                append(.unavailable("图片暂不可用"), key: "missing-image")
            }
            return
        }
        if cover == nil { cover = request }
        var ratio: Double?
        if let w = Double(try element.attr("width")), let h = Double(try element.attr("height")),
           w > 0, h > 0, (0.08...10).contains(w / h) { ratio = w / h }
        append(.image(request, aspectRatio: ratio), key: request.url.path, imageLink: target)
    }

    mutating func visit(_ node: Node) throws {
        if let text = node as? TextNode { buffer += text.getWholeText(); return }
        guard let element = node as? Element, !element.hasAttr("data-ad_id"),
              !element.hasClass("ad-item"), !element.hasClass("tjtagmanager") else { return }
        switch element.tagName() {
        case "br": buffer += "\n"
        case "img": try picture(element)
        case "a":
            if let image = try element.select("img").first() {
                let label = try [element.text(), element.attr("title"), image.attr("alt")].first { !$0.isEmpty }
                try picture(image, target: link(element, label: label ?? "打开链接"))
            } else if let target = try link(element) {
                if !buffer.isEmpty { spans.append(.text(buffer)); buffer = "" }
                spans.append(.link(target))
            } else {
                buffer += try element.text()
            }
        case "div" where element.hasClass("dplayer"): flush(); try video(element)
        case "p", "span", "strong", "em", "b", "i", "u", "li", "ul", "ol", "figure", "figcaption", "picture",
             "h2", "h3", "h4", "blockquote":
            if element.tagName() == "p", try linkedCard(element) { return }
            for child in element.getChildNodes() { try visit(child) }
            if element.tagName() == "li" || element.tagName() == "p" { flush() }
        default: break
        }
    }

    struct Config: Decodable {
        struct Video: Decodable {
            let url: URL
            let pic: String?
            let poster: String?
        }
        let video: Video
    }

    mutating func video(_ node: Element) throws {
        let raw = try node.attr("data-config")
        let id = try node.attr("data-video_id")
        guard let config = try? JSONDecoder().decode(Config.self, from: Data(raw.utf8)),
              config.video.url.scheme == "https", config.video.url.host == "hls.ksfwni.cn",
              config.video.url.user == nil, config.video.url.password == nil, config.video.url.port == nil,
              config.video.url.pathExtension == "m3u8" else {
            append(.unavailable("此视频暂不可播放"), key: "missing-" + id)
            return
        }
        let url = config.video.url
        let key = ChiguaParser.validSlug(id) ? id : SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let unit = UnitRef(media: ref, id: key)
        guard streams[unit] == nil else { return }
        let variant = VideoVariant(label: "自动", url: url, headers: ["Referer": ChiguaSource.root.absoluteString],
                                   format: .hls, isDefault: true)
        streams[unit] = VideoStreams(variants: [variant])
        units.append(MediaUnit(ref: unit, title: "视频 \(units.count + 1)", index: units.count))
        let poster = [config.video.pic, config.video.poster, try node.attr("data-poster")]
            .compactMap { $0 }.compactMap(ChiguaParser.image).first
        append(.video(unit, poster: poster), key: "video-" + key)
    }
}
