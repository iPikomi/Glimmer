import Foundation
import Testing
import FrameCore
@testable import SourceChigua

struct ChiguaTests {
    let ref = ChiguaSource.ref("42")
    let picture = #"<img width="800" height="400" z-image-loader-url="https://pic.ksfwni.cn/post/demo.jpg">"#

    func player(_ id: String) -> String {
        """
        <div class="dplayer" data-video_id="\(id)" data-config='{"video":{"url":"https://hls.ksfwni.cn/p/\(id).m3u8?ref=test"},"video_ads_url":"https://invalid.example/ad.m3u8"}'></div>
        """
    }

    func article(_ body: String, canonical: String = "42") throws -> ChiguaParser.Article {
        try ChiguaParser.article("""
        <link rel="canonical" href="https://51cg1.com/archives/\(canonical)/">
        <article><h1 class="post-title">标题</h1><time>今天</time>
        <div class="post-content" itemprop="articleBody">\(body)</div></article>
        """, ref: ref)
    }

    @Test func orderedBlocksAndIndependentStreams() throws {
        let result = try article("""
        <div class="txt-apps"><a>推广</a></div>
        <p>前<strong>文</strong>\(picture)后文</p>
        \(player("100"))<h2>第二节</h2>\(player("200"))\(player("200"))
        <hr><blockquote><p>推广</p></blockquote><p><a href="/ad">\(picture)</a></p>
        <div class="post-actions"></div><p>分享推广</p>
        """)
        let blocks = try #require(result.detail.article?.blocks)
        #expect(blocks.count == 6)
        #expect(Set(blocks.map(\.id)).count == 6)
        guard case .paragraph("前文") = blocks[0].content,
              case .image(_, 2) = blocks[1].content,
              case .paragraph("后文") = blocks[2].content,
              case .video(let a, _) = blocks[3].content,
              case .heading("第二节") = blocks[4].content,
              case .video(let b, _) = blocks[5].content else { Issue.record("正文顺序错误"); return }
        #expect(result.detail.units.map(\.ref) == [a,b])
        #expect(result.detail.article?.previewSources[a]?.url.path == "/p/100.m3u8")
        #expect(result.detail.article?.previewSources[b]?.url.path == "/p/200.m3u8")
        #expect(result.streams[a]?.preferred?.url.path == "/p/100.m3u8")
        #expect(result.streams[b]?.preferred?.url.path == "/p/200.m3u8")
    }

    @Test func postersBelongToTheirOwnClipAndRejectOutsideHosts() throws {
        func clip(_ id: String, _ host: String) -> String {
            player(id).replacingOccurrences(of: #""video":{"url""#,
                                           with: "\"video\":{\"pic\":\"https://\(host)/\(id).jpeg\",\"url\"")
        }
        let result = try article(clip("11", "pic.ksfwni.cn") + clip("12", "invalid.example"))
        let blocks = try #require(result.detail.article?.blocks)
        guard case let .video(_, first) = blocks[0].content,
              case let .video(_, second) = blocks[1].content else { Issue.record("视频块缺失"); return }
        #expect(first?.url.path == "/11.jpeg")
        #expect(first?.provider == ChiguaSource.id)
        #expect(second == nil)
        #expect(result.detail.article?.previewSources.count == 2)
    }

    @Test func textOnlyAndUnusableMedia() throws {
        let result = try article("<p>文字</p><p>文字</p><div class='dplayer' data-config='bad'></div>")
        let blocks = try #require(result.detail.article?.blocks)
        #expect(blocks.count == 3)
        #expect(blocks[0].id != blocks[1].id)
        #expect(result.detail.units.isEmpty)
        #expect(throws: SourceError.self) { try article("<p>Wrong article</p>", canonical: "43") }
        #expect(throws: SourceError.self) { try article("<script>bad()</script>") }
    }

    @Test func linkValidation() throws {
        let source = ChiguaSource()
        for host in ["chigua.com", "51cge39.com", "cgicg25.com", "cg51.com"] {
            #expect(source.reference(for: URL(string: "https://\(host)/archives/42/?q=1")!) == ref)
        }
        for url in ["https://chigua.com.example/archives/42/", "https://chigua.com/archives/42/no",
                    "https://example.com@chigua.com/archives/42/", "http://chigua.com/archives/42/"] {
            #expect(source.reference(for: URL(string: url)!) == nil)
        }
        #expect(ChiguaParser.image("https://pic.ksfwni.cn.evil.test/img.jpg") == nil)
        #expect(ChiguaParser.image("https://pic.ksfwni.cn/a.jpg?tracking=1") == nil)
    }

    @Test func deduplicationAndPagination() throws {
        func card(_ id: Int, _ extra: String = "") -> String {
            """
            <a href="/archives/\(id)/"><div class="post-card"><h2 class="post-card-title">标题</h2>
            <div x-bg-loader-url="https://pic.ksfwni.cn/demo.jpeg"></div>\(extra)</div></a>
            """
        }
        let html = card(42) + card(42) + card(50, "<div class='post-card-ads'></div>") +
            "<a href='/page/2/'>下一页</a><a href='/category/abc/'>分类</a>"
        let page = try ChiguaParser.listing(html, prefix: "/page/", number: 1)
        #expect(page.items.map(\.ref) == [ref])
        #expect(page.items.first?.cover?.provider == ChiguaSource.id)
        let other = try ChiguaParser.listing(html.replacingOccurrences(of: "x-bg-loader-url", with: "z-bg-loader-url"),
                                             prefix: "/page/", number: 1)
        #expect(other.items.first?.cover == page.items.first?.cover)
        #expect(page.next?.pageNumber == 2)
        #expect(try ChiguaParser.listing(html, prefix: "/page/", number: 2).next == nil)
        #expect(try ChiguaParser.categories(html).first?.query.params["slug"] == "abc")
        let empty = try ChiguaParser.listing("<p>没有找到与测试相关的文章</p>", prefix: "/search/test/", number: 1)
        #expect(empty.items.isEmpty && empty.next == nil)
        #expect(throws: SourceError.self) { try ChiguaParser.listing("<script></script>", prefix: "/page/", number: 1) }
    }
}

struct ChiguaHomeTests {
    @Test func shortcutsAndUniqueArticleSections() throws {
        let source = ChiguaSource()
        let entries = try ChiguaParser.categories("""
        <a href="/category/whhl/">网红黑料</a><a href="/category/whmx/">明星爆料</a>
        <a href="/category/mrds/">每日大赛</a><a href="/category/hwcg/">海外吃瓜</a>
        """)
        let cards = (1...24).map { number in
            MediaSummary(ref: ChiguaSource.ref(String(number)), title: "文章 \(number)",
                         cover: ImageRequest(url: URL(string: "https://img.example/\(number).jpg")!), badges: ["热门"])
        }
        let edition = try #require(ChiguaHome.feed(Page(items: cards + [cards[0]], next: .page(2)),
                                                   categories: entries, directory: source.directories[0]).articles)
        #expect(edition.shortcuts.map(\.query.title) == ["热门大瓜", "最近更新", "吃瓜榜单", "全部分类"])
        #expect(edition.shortcuts.map(\.query.params) == [["slug": "rdsj"], [:], ["slug": "mrdg"], [:]])
        #expect(edition.topics.map(\.title) == ["网红", "明星", "海外", "大赛"])
        #expect(edition.focus.count == 5)
        #expect(edition.trending.items.count == 6)
        #expect(edition.suggestions.count == 8)
        #expect(edition.firstPage.next == .page(2))
        let displayed = edition.focus + edition.trending.items + edition.suggestions + edition.firstPage.items
        #expect(Set(displayed.map(\.ref)) == Set(cards.map(\.ref)))
        #expect(displayed.count == cards.count)
        #expect(entries[0].group != entries[2].group)
    }

    @Test func shortenedFeedKeepsUsableNewsWithoutHotLabels() throws {
        let cards = (1...4).map { MediaSummary(ref: ChiguaSource.ref(String($0)), title: "文章") }
        let feed = ChiguaHome.feed(Page(items: cards, next: nil), categories: [], directory: ChiguaSource().directories[0])
        let edition = try #require(feed.articles)
        #expect(edition.focus.count == 1)
        #expect(edition.suggestions.isEmpty)
        #expect(edition.firstPage.items.count == 3)
        #expect(edition.trending.items.isEmpty)
    }
}

extension ChiguaTests {
    @Test func relatedLinksKeepTheirOwnImagesAndIgnoreDuplicateTitles() throws {
        let result = try article("""
        <p>正文</p>
        <div class="post-near">
          <a href="/archives/41/"><span class="post-near-span"><span class="prev-t">上一篇</span><br><span>文章甲</span></span></a>
          <a href="/archives/42/">当前文章</a>
          <a href="/archives/43/"><img x-image-loader-url="https://pic.ksfwni.cn/43.jpg">文章乙</a>
        </div>
        <section class="hot-news-section">
          <a href="/archives/41/" z-bg-loader-url="https://pic.ksfwni.cn/41.jpg">重复</a>
          <a href="/archives/44/"><img src="https://untrusted.example/44.jpg">文章丙</a>
          <a href="https://untrusted.example/archives/45/">广告</a>
        </section>
        """)
        let cards = result.detail.related
        #expect(cards.map(\.ref.id) == ["41","43","44"])
        #expect(cards.map(\.title) == ["文章甲","文章乙","文章丙"])
        #expect(cards.map { $0.cover?.url.lastPathComponent } == ["41.jpg", "43.jpg", nil])
        #expect(cards.first?.cover?.provider == ChiguaSource.id)
    }
}
