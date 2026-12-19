import SwiftUI
import FrameCore
import FrameUI

/// Comments of a work, with inline replies.
public struct CommentsView: View {
    let media: MediaSummary
    @State private var paginator: Paginator<Comment>
    let provider: (any CommentsProviding)?
    @State private var revealed: Set<Comment.ID> = []
    /// Replies fetched on demand, for sources that do not send them inline.
    @State private var fetched: [Comment.ID: [Comment]] = [:]
    @State private var fetching: Set<Comment.ID> = []
    @State private var failed: Set<Comment.ID> = []

    public init(media: MediaSummary, provider: (any CommentsProviding)?) {
        self.media = media
        self.provider = provider
        let ref = media.ref
        _paginator = State(initialValue: Paginator { cursor in
            guard let provider else { throw SourceError.notFound }
            return try await provider.comments(ref, cursor: cursor)
        })
    }

    public var body: some View {
        List {
            ForEach(paginator.items) { comment in
                VStack(alignment: .leading, spacing: 10) {
                    CommentRow(comment: comment, revealed: revealed.contains(comment.id)) { revealed.insert(comment.id) }
                    let replies = comment.replies.isEmpty ? fetched[comment.id] ?? [] : comment.replies
                    if comment.replies.isEmpty, comment.replyCount > 0, fetched[comment.id] == nil {
                        Button {
                            Task { await loadReplies(comment.id) }
                        } label: {
                            HStack(spacing: 6) {
                                if fetching.contains(comment.id) { ProgressView().controlSize(.mini) }
                                Text(failed.contains(comment.id) ? "加载失败，点按重试" : "查看 \(comment.replyCount) 条回复")
                            }
                            .font(.footnote.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                        .disabled(fetching.contains(comment.id))
                        .padding(.leading, 44)
                    }
                    if !replies.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(replies) { reply in
                                CommentRow(comment: reply, revealed: revealed.contains(reply.id), compact: true) {
                                    revealed.insert(reply.id)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 10, style: .continuous))
                        .padding(.leading, 44)
                    }
                }
                .padding(.vertical, 4)
                .task { await paginator.loadMoreIfNeeded(comment) }
            }
            PaginatorFooter(paginator).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .overlay { PaginatorStates(paginator, source: media.ref.source, emptyTitle: "还没有评论", emptySymbol: "bubble.left") }
        .navigationTitle("评论")
        .navigationBarTitleDisplayMode(.inline)
        .task { await paginator.loadIfNeeded() }
        .refreshable { await paginator.refresh() }
    }

    private func loadReplies(_ id: Comment.ID) async {
        guard let provider else { return }
        fetching.insert(id)
        failed.remove(id)
        defer { fetching.remove(id) }
        do {
            fetched[id] = try await provider.replies(id, cursor: nil).items
        } catch {
            failed.insert(id)
        }
    }
}

struct CommentRow: View {
    let comment: Comment
    let revealed: Bool
    var compact = false
    let reveal: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let avatar = comment.avatar {
                    RemoteImage(avatar, maxPixel: 100)
                } else {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
                }
            }
            .frame(width: compact ? 24 : 34, height: compact ? 24 : 34)
            .clipShape(.circle)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(comment.author).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    if comment.likes > 0 {
                        Label(formatCount(comment.likes), systemImage: "hand.thumbsup")
                            .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                    }
                }
                if comment.isSpoiler && !revealed {
                    Button("含剧透，点按显示", action: reveal).font(.subheadline).buttonStyle(.borderless)
                } else {
                    Text(comment.content).font(.subheadline).textSelection(.enabled)
                }
                if let date = comment.date {
                    Text(relativeTime(date)).font(.caption).foregroundStyle(.tertiary)
                } else if let text = comment.dateText {
                    Text(text).font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }
}
