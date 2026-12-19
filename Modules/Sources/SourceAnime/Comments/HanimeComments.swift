import Foundation
import FrameCore

// MARK: - Comments

extension HanimeSource: CommentsProviding {
    /// The site sends every comment of a video at once.
    public func comments(_ ref: MediaRef, cursor: PageCursor?) async throws -> Page<Comment> {
        guard cursor == nil else { return Page(items: [], next: nil) }
        let data = try await client.xhr("/loadComment", query: [("type", "video"), ("id", ref.id)])
        let html = try HanimeParser.commentsHTML(data, key: "comments")
        let nodes = try HanimeParser.comments(html, base: await baseURL())
        return Page(items: nodes.map(HanimeMapping.comment), next: nil)
    }

    public func replies(_ id: Comment.ID, cursor: PageCursor?) async throws -> Page<Comment> {
        guard cursor == nil, HanimeSource.isCode(id) else { return Page(items: [], next: nil) }
        let data = try await client.xhr("/loadReplies", query: [("id", id)])
        let html = try HanimeParser.commentsHTML(data, key: "replies")
        let nodes = try HanimeParser.replies(html, base: await baseURL())
        return Page(items: nodes.map(HanimeMapping.comment), next: nil)
    }
}
