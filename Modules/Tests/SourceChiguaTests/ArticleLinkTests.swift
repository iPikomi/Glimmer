import Testing
import Foundation
import FrameCore
@testable import SourceChigua

extension ChiguaTests {
    @Test func inlineLinksPreserveOrderAndNativeDestinations() throws {
        let result = try article("""
        <p>甲<a href="/archives/8/"><strong>下一篇</strong></a>乙<a href="/category/abc/">分类</a></p>
        <h2><a href="https://51cg1.com/search/%E6%B5%8B%E8%AF%95/">站内搜索</a></h2>
        <p><a href="https://example.org/read?q=1">参考资料</a></p>
        <p><a href="javascript:alert(1)">普通文字</a><a href="file:///etc/hosts">不可点</a></p>
        <p><a href="https://example.org@invalid.example/">无效</a></p>
        """)
        let blocks = try #require(result.detail.article?.blocks)
        #expect(blocks.count == 5)
        guard case .linkedText(let parts, false) = blocks[0].content, parts.count == 4,
              case .text("甲") = parts[0], case .link(let story) = parts[1],
              case .text("乙") = parts[2], case .link(let category) = parts[3],
              case .article(let target) = story.destination,
              case .category(let list) = category.destination,
              case .linkedText(let header, true) = blocks[1].content,
              case .link(let keyword) = header.first, case .search(let query) = keyword.destination,
              case .linkedText(let web, _) = blocks[2].content, case .link(let outside) = web.first,
              case .web = outside.destination, case .paragraph("普通文字不可点") = blocks[3].content,
              case .paragraph("无效") = blocks[4].content else { Issue.record("链接或相邻文字丢失"); return }
        #expect(target == ChiguaSource.ref("8"))
        #expect(story.title == "下一篇")
        #expect(list.params["slug"] == "abc")
        #expect(query.keyword == "测试")
        #expect(outside.url.host == "example.org")
    }

    @Test func standaloneArticleButtonsSurviveWrappersAndDividers() throws {
        let page = try article("""
        <div><a class="btn" href="https://51cg1.com/archives/10/">站内文章</a></div>
        <hr><blockquote>公告</blockquote>
        <p><a class="btn" href="/archives/11/">继续阅读</a></p>
        <p><a href="https://invalid.example">推广</a></p>
        """)
        let ids = page.detail.article?.blocks.compactMap { block -> String? in
            guard case let .linkedText(parts, _) = block.content, case .link(let target) = parts.first,
                  case .article(let ref) = target.destination else { return nil }
            return ref.id
        }
        #expect(ids == ["10", "11"])
    }

    @Test func linkedPicturesMergeOnlyMatchingButtons() throws {
        let result = try article("""
        <p><a href="/archives/9/">\(picture)</a><br><a class="btn btn-primary" href="/archives/9/">阅读甲</a></p>
        <p><a class="btn" href="/archives/10/">阅读乙</a><a href="/archives/11/">\(picture)</a></p>
        <p><a class="tjtagmanager" href="/archives/33/">推广</a></p>
        <hr><blockquote>推广</blockquote>
        <p><a href="/archives/12/" class="btn">查看原文</a><br><a href="/archives/12/">\(picture)</a></p>
        <div class="post-actions"></div><p>页脚</p>
        """)
        let blocks = try #require(result.detail.article?.blocks)
        #expect(blocks.count == 4)
        guard case .image = blocks[0].content, case .article(let one) = blocks[0].imageLink?.destination,
              case .linkedText(let text, _) = blocks[1].content,
              case .link(let link) = text.first, case .article(let two) = link.destination,
              case .article(let three) = blocks[2].imageLink?.destination,
              case .article(let four) = blocks[3].imageLink?.destination else {
            Issue.record("图片和文章跳转不匹配"); return
        }
        #expect([one.id,two.id,three.id,four.id] == ["9","10","11","12"])
        #expect(blocks[0].imageLink?.title == "阅读甲")
        #expect(blocks[3].imageLink?.title == "查看原文")
    }
}
