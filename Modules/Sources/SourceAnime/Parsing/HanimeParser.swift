import Foundation
import FrameCore
import SwiftSoup

/// Turns site pages into plain values. Pure functions over HTML, so fixtures can test them.
enum HanimeParser {
    // MARK: Results

    struct Card: Hashable, Sendable {
        var code: String
        var title: String
        var cover: URL?
        var duration: String?
        var views: String?
        var author: String?
    }

    struct Section: Sendable {
        var title: String
        var more: [(String, String)]
        var cards: [Card]
    }

    struct SearchPage: Sendable {
        var cards: [Card]
        var hasNext: Bool
    }

    struct Video: Sendable {
        var code: String
        var title: String
        var originalTitle: String?
        var description: String?
        var cover: URL?
        var artist: String?
        var artistAvatar: URL?
        var genre: String?
        var tags: [FrameCore.Tag]
        var views: String?
        var date: String?
        var playlistTitle: String?
        /// "清单" or "社团", as the site labels the playlist.
        var playlistKind: String?
        var playlist: [Card]
        var related: [Card]
        var sources: [Source]
    }

    struct Source: Hashable, Sendable {
        var url: URL
        /// Height in pixels, 0 when unknown.
        var height: Int
        var isDefault: Bool
    }

    struct TagGroup: Sendable {
        var title: String
        /// (value sent to the site, title shown)
        var options: [(String, String)]
    }

    struct CommentNode: Sendable {
        var id: String
        var author: String
        var avatar: URL?
        var date: String?
        var content: String
        var likes: Int
        var replyCount: Int
    }

    enum Cloudflare { case challenge, blocked }

    // MARK: Pages

    static func home(_ html: String, base: String) throws -> [Section] {
        let document = try parse(html, base: base)
        guard let wrapper = try document.select(Selectors.homeRows).first() else {
            throw SourceError.parsing("首页结构变了")
        }
        var sections: [Section] = []
        var pending: (title: String, more: [(String, String)])?
        for child in wrapper.children().array() {
            if child.hasClass(Selectors.homeRowTitle) {
                let heading = try child.select("h3").first() ?? child
                pending = try (heading.ownText().trimmed, queryItems(child.attr("href")))
                continue
            }
            guard let current = pending else { continue }
            let cards = try cards(in: child)
            guard !cards.isEmpty else { continue }
            sections.append(Section(title: current.title, more: current.more, cards: cards))
            pending = nil
        }
        if sections.isEmpty { throw SourceError.parsing("首页没有找到视频") }
        return sections
    }

    static func search(_ html: String, base: String, page: Int) throws -> SearchPage {
        let document = try parse(html, base: base)
        let cards = try cards(in: document)
        var last = page
        for link in try document.select(Selectors.paginationLink).array() {
            if let number = Int(try link.text().trimmed) { last = max(last, number) }
            if let number = queryItems(try link.attr("href")).first(where: { $0.0 == "page" }).flatMap({ Int($0.1) }) {
                last = max(last, number)
            }
        }
        return SearchPage(cards: cards, hasNext: page < last && !cards.isEmpty)
    }

    static func video(_ html: String, base: String, code: String) throws -> Video {
        let document = try parse(html, base: base)
        let panel = try document.select(Selectors.descriptionPanel).first()
        // The panel holds: views and date, the translated title, then the description.
        // Skip the uploader row (avatar, user link, "上傳者") that newer pages put first.
        let panelTitle = try panel?.children().array().first {
            try !$0.hasAttr("class") && $0.select("a, img").isEmpty() && !$0.text().trimmed.isEmpty
        }?.text().trimmed
        let pageTitle = try document.select(Selectors.pageTitle).first()?.text().trimmed
        let ogTitle = try document.select(Selectors.ogTitle).first()?.attr("content")
            .replacingOccurrences(of: " - Hanime1.me", with: "").trimmed
        guard let title = [panelTitle, pageTitle, ogTitle].compactMap({ $0 }).first(where: { !$0.isEmpty }) else {
            throw SourceError.parsing("视频页结构变了")
        }
        let description = try panel?.select(Selectors.caption).first().map { try $0.text().trimmed }
        let statsText = try panel?.text() ?? document.text()
        let stats = firstMatch(Selectors.viewsAndDate, in: statsText)

        let player = try document.select(Selectors.player).first()
        let cover = try url(player?.attr("abs:poster")) ?? url(document.select(Selectors.ogImage).first()?.attr("content"))

        var tags: [FrameCore.Tag] = []
        for link in try document.select(Selectors.tag).array() {
            // Signed-in pages add "add" / "remove" buttons in the same list; real tags link to a search.
            guard try link.attr("href").contains("search?") else { continue }
            let text = try link.text().replacingOccurrences(of: #"\(\d+\)\s*$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "#", with: "").trimmed
            guard !text.isEmpty else { continue }
            let items = queryItems(try link.attr("href"))
            if let value = items.first(where: { $0.0 == "tags[]" })?.1 {
                tags.append(FrameCore.Tag(title: text, query: SearchQuery(keyword: "", selections: [HanimeFilters.tagsKey: [value]])))
            } else {
                let keyword = items.first(where: { $0.0 == "query" })?.1 ?? text
                tags.append(FrameCore.Tag(title: text, query: SearchQuery(keyword: keyword)))
            }
        }

        let playlistNode = try document.select(Selectors.playlist).first()
        let playlistTitle = try playlistNode?.select(Selectors.playlistName).first()?.text().trimmed
        let playlistKind = try playlistNode?.select(Selectors.playlistKind).first()?.text().trimmed.nilIfEmpty
        let playlist = try playlistNode.map { try cards(in: $0, selector: Selectors.playlistCard) } ?? []
        let relatedRoots = try document.select(Selectors.related).array()
        var related: [Card] = []
        for root in relatedRoots { related.append(contentsOf: try cards(in: root)) }
        if related.isEmpty {
            // Fall back to every card outside the playlist.
            related = try cards(in: document).filter { card in !playlist.contains { $0.code == card.code } }
        }

        return Video(code: code, title: title, originalTitle: pageTitle == title ? nil : pageTitle,
                     description: description?.isEmpty == true ? nil : description, cover: cover,
                     artist: try document.select(Selectors.artistName).first()?.text().trimmed,
                     artistAvatar: try artistAvatar(document),
                     genre: try document.select(Selectors.artistGenre).first().flatMap { link in
                         queryItems(try link.attr("href")).first { $0.0 == "genre" }?.1
                     },
                     tags: tags, views: stats?[0], date: stats?[1],
                     playlistTitle: playlistTitle, playlistKind: playlistKind, playlist: dedupe(playlist),
                     related: dedupe(related).filter { $0.code != code },
                     sources: try sources(document, html: html))
    }

    /// The default avatar image sits under the real one when the artist has one.
    static func artistAvatar(_ document: Document) throws -> URL? {
        guard let anchor = try document.select(Selectors.artistAvatar).first()?.parent() else { return nil }
        let images = try anchor.select("img").array().compactMap { try url($0.attr("abs:src")) }
        return images.last { !$0.absoluteString.contains("avatar_default") } ?? images.first
    }

    // MARK: Comments

    /// `/loadComment` and `/loadReplies` answer JSON with an HTML fragment under `key`.
    static func commentsHTML(_ data: Data, key: String) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.parsing("评论数据格式变了")
        }
        return object[key] as? String ?? ""
    }

    /// Top-level comments. Each comment is a run of sibling nodes under `#comment-start`:
    /// avatar, text block, the reply section; the site does not wrap them, so a comment starts
    /// at each node holding a `.comment-index-text`.
    static func comments(_ html: String, base: String) throws -> [CommentNode] {
        let document = try parse(html, base: base)
        let root = try document.select(Selectors.commentStart).first() ?? document.body() ?? document
        // Current pages wrap each comment in one block; older ones left the parts as siblings.
        let blocks = try root.select(Selectors.commentBlock).array()
        if !blocks.isEmpty { return try blocks.compactMap { try comment([$0], replyable: true) } }
        return try groups(in: root, marker: Selectors.commentText).compactMap { try comment($0, replyable: true) }
    }

    static func replies(_ html: String, base: String) throws -> [CommentNode] {
        let document = try parse(html, base: base)
        let roots = try document.select(Selectors.replyStart).array()
        let containers = roots.isEmpty ? [document.body() ?? document] : roots
        let blocks = try document.select(Selectors.commentBlock).array()
        if !blocks.isEmpty { return try blocks.compactMap { try comment([$0], replyable: false) } }
        var result: [CommentNode] = []
        for root in containers {
            result += try groups(in: root, marker: Selectors.commentText).compactMap { try comment($0, replyable: false) }
        }
        return result
    }

    /// Splits `root`'s children into one group per comment. A comment is an avatar, a header
    /// text (name, date), a body text and its reply section; a new group starts at an avatar or
    /// text that follows a complete comment.
    private static func groups(in root: Element, marker: String) throws -> [[Element]] {
        let markerClass = String(marker.dropFirst())
        var groups: [[Element]] = []
        var current: [Element] = []
        var texts = 0
        for child in root.children().array() {
            let isReplies = try child.id().hasPrefix("reply-section-wrapper") || !child.select(Selectors.replySection).isEmpty()
            let textCount = try child.hasClass(markerClass) ? 1 : child.select(marker).count
            let hasImage = try !child.select("img").isEmpty()
            if !isReplies, texts >= 2 || (texts >= 1 && textCount == 0 && hasImage) {
                groups.append(current)
                current = []
                texts = 0
            }
            current.append(child)
            if !isReplies { texts += textCount }
        }
        if texts > 0 { groups.append(current) }
        return groups
    }

    private static func comment(_ nodes: [Element], replyable: Bool) throws -> CommentNode? {
        var texts: [Element] = []
        for node in nodes {
            texts += try node.hasClass(String(Selectors.commentText.dropFirst())) ? [node] : node.select(Selectors.commentText).array()
        }
        guard let header = texts.first else { return nil }
        // The name link also holds the date span, so only its own text is the name.
        let author = try (header.select("a").first()?.ownText() ?? header.ownText())
            .replacingOccurrences(of: "\u{00A0}", with: " ").trimmed
        let date = try header.select("span").first()?.text().trimmed.nilIfEmpty
        let body = texts.count > 1 ? texts[1] : nil
        let content = try body?.text().trimmed ?? ""
        guard !author.isEmpty || !content.isEmpty else { return nil }

        var avatar: URL?
        var id: String?
        var replyCount = 0
        var likes = 0
        for node in nodes {
            if avatar == nil, !node.id().hasPrefix("reply-section-wrapper"), let image = try node.select("img").first() {
                avatar = try url(image.attr("abs:src"))
            }
            if replyable, id == nil, let value = try node.select("[data-commentid]").first()?.attr("data-commentid")
                ?? (node.hasAttr("data-comment-id") ? node.attr("data-comment-id") : nil), !value.isEmpty {
                id = value
            }
            if replyable, id == nil, let section = try node.select(Selectors.replySection).first() ?? (node.id().hasPrefix("reply-section-wrapper") ? node : nil) {
                id = section.id().replacingOccurrences(of: "reply-section-wrapper-", with: "")
                    .replacingOccurrences(of: "reply-section-wrapper", with: "")
            }
            if let button = try node.select(Selectors.loadReplies).first(),
               let count = firstMatch(#"(\d+)"#, in: try button.text())?.first.flatMap(Int.init) {
                replyCount = count
            }
            if likes == 0, let count = try node.select(Selectors.commentLikes).array()
                .compactMap({ Int(try $0.text().trimmed) }).first {
                likes = count
            }
        }
        let fallback = "\(author)|\(date ?? "")|\(content.prefix(24))"
        return CommentNode(id: id?.nilIfEmpty ?? fallback, author: author, avatar: avatar, date: date,
                           content: content, likes: likes, replyCount: replyable && id != nil ? replyCount : 0)
    }

    static func sources(_ document: Document, html: String) throws -> [Source] {
        var sources: [Source] = []
        for node in try document.select(Selectors.playerSource).array() {
            guard let url = try url(node.attr("abs:src")) else { continue }
            let size = try node.attr("size").trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
            sources.append(Source(url: url, height: Int(size) ?? 0, isDefault: node.hasAttr("selected")))
        }
        if sources.isEmpty, let match = firstMatch(Selectors.scriptSource, in: html), let url = url(match[0]) {
            sources.append(Source(url: url, height: 0, isDefault: true))
        }
        return sources.sorted { $0.height > $1.height }
    }

    /// Tag groups from the search page's tag picker, in page order.
    static func tagGroups(_ html: String) throws -> [TagGroup] {
        let document = try parse(html, base: "")
        guard let body = try document.select(Selectors.tagsModalBody).first() else { return [] }
        var groups: [TagGroup] = []
        for element in try body.select("h5, \(Selectors.tagOption)").array() {
            if element.tagName() == "h5" {
                if try element.select("input").array().isEmpty {
                    groups.append(TagGroup(title: try element.text().trimmed, options: []))
                }
                continue
            }
            guard !groups.isEmpty, let input = try element.select("input").first() else { continue }
            let value = try input.attr("value")
            let title = try element.text().trimmed
            guard !value.isEmpty else { continue }
            groups[groups.count - 1].options.append((value, title.isEmpty ? value : title))
        }
        return groups.filter { !$0.options.isEmpty }
    }

    static func cloudflare(_ body: String) -> Cloudflare? {
        let lower = body.lowercased()
        if lower.contains("sorry, you have been blocked") || lower.contains("data-translate=\"block_headline\"") {
            return .blocked
        }
        // Normal pages also load Cloudflare's /cdn-cgi/challenge-platform/scripts/jsd/ probe, so
        // only the markers of the interstitial page count, and never on a real site page.
        guard !isSitePage(body) else { return nil }
        let markers = ["cf_chl_opt", "cf-browser-verification", "cf-challenge", "/cdn-cgi/challenge-platform/h/",
                       "<title>just a moment", "challenge-error-text"]
        return markers.contains { lower.contains($0) } ? .challenge : nil
    }

    static func isSitePage(_ html: String) -> Bool {
        html.contains("home-rows-wrapper") || html.contains("video-item-container")
    }

    // MARK: Cards

    /// All video cards under `root`, in order and without duplicates. Sponsored cards link
    /// elsewhere and are skipped.
    static func cards(in root: Element, selector: String? = nil) throws -> [Card] {
        let query = selector ?? "\(Selectors.landscapeCard), \(Selectors.portraitCard)"
        var cards: [Card] = []
        for node in try root.select(query).array() {
            if let card = try card(node) { cards.append(card) }
        }
        return dedupe(cards)
    }

    static func card(_ node: Element) throws -> Card? {
        let link = try (node.tagName() == "a" ? node : node.select(Selectors.watchLink).first())
        guard let link, let code = code(try link.attr("href")) else { return nil }
        let titleText = try node.select(Selectors.cardTitle).first()?.text().trimmed
        let attributeTitle = try node.attr("title").trimmed
        let altTitle = try node.select("img").first()?.attr("alt").trimmed
        guard let title = [titleText, attributeTitle, altTitle].compactMap({ $0 }).first(where: { !$0.isEmpty }) else {
            return nil
        }
        let image = try node.select(Selectors.cardCover).first() ?? node.select("img").first()
        let stats = try node.select(Selectors.cardStats).array().map { try $0.ownText().trimmed }
        return Card(code: code, title: title, cover: try url(image?.attr("abs:src")),
                    duration: try node.select(Selectors.cardDuration).first()?.text().trimmed.nilIfEmpty,
                    views: stats.count > 1 ? stats[1].nilIfEmpty : nil,
                    author: try node.select(Selectors.cardAuthor).first()?.text().trimmed.nilIfEmpty)
    }

    static func dedupe(_ cards: [Card]) -> [Card] {
        var seen = Set<String>()
        return cards.filter { seen.insert($0.code).inserted }
    }

    // MARK: Helpers

    static func parse(_ html: String, base: String) throws -> Document {
        do { return try SwiftSoup.parse(html, base) } catch { throw SourceError.parsing("HTML 解析失败") }
    }

    static func code(_ href: String) -> String? { firstMatch(Selectors.videoCode, in: href)?.first }

    /// Unix expiry of a signed media link.
    static func expiry(_ url: URL) -> Date? {
        firstMatch(Selectors.secureExpiry, in: url.absoluteString).flatMap { TimeInterval($0[0]) }
            .map(Date.init(timeIntervalSince1970:))
    }

    static func url(_ string: String?) -> URL? {
        guard let string = string?.trimmed, !string.isEmpty else { return nil }
        if let url = URL(string: string), url.scheme != nil { return url }
        // Non-ASCII characters in a path or query.
        return URL(string: string, encodingInvalidCharacters: true)
    }

    /// Query items of a link, decoded, in order. Repeated keys are kept.
    static func queryItems(_ href: String) -> [(String, String)] {
        guard let start = href.firstIndex(of: "?") else { return [] }
        let query = href[href.index(after: start)...].split(separator: "#").first ?? ""
        return query.split(separator: "&").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = parts.first.map(decode), !key.isEmpty else { return nil }
            return (key, parts.count > 1 ? decode(parts[1]) : "")
        }
    }

    private static func decode(_ value: String) -> String {
        value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value
    }

    /// Capture groups of the first match.
    static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
