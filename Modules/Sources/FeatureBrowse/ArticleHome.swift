import SwiftUI
import FrameCore
import FrameUI

/// The poster and background are shared with other sources. The article feed
/// supplies its own shortcuts, editorial picks and a cursor for continuous reading.
struct ArticleHome: View {
    let edition: ArticleFeed
    let source: any MediaSource
    let tint: Color
    @State private var batch = 0
    @State private var topic: ListQuery?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sourceID: SourceID { source.descriptor.id }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 28) {
            shortcuts
            if !edition.trending.items.isEmpty { trending }
            if !edition.suggestions.isEmpty { recommendations }
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "最新动态")
                filters
                ArticleTimeline(edition: edition, source: source, topic: topic)
                    .id(topic)
            }
        }
    }

    private var shortcuts: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(edition.shortcuts, id: \.query) { item in
                NavigationLink(value: Route.list(sourceID, item.query)) {
                    VStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 21, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .frame(width: 48, height: 48)
                            .glassEffect(.regular.interactive(), in: .circle)
                        Text(item.query.title).font(.subheadline.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
    }

    private var trending: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: edition.trending.title) {
                if let query = edition.trending.more {
                    NavigationLink(value: Route.list(sourceID, query)) {
                        HStack(spacing: 4) {
                            Text("查看全部")
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(edition.trending.items) { item in
                        NavigationLink(value: Route.detail(item)) {
                            ArticleTile(media: item, prominent: true)
                                .containerRelativeFrame(.horizontal) { width, _ in min(286, width * 0.64) }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    private var recommendations: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "随便看看") {
                if edition.suggestions.count > 4 {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                            batch = (batch + 1) % (edition.suggestions.count / 4)
                        }
                    } label: {
                        Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2),
                      spacing: 18) {
                ForEach(Array(edition.suggestions.dropFirst(batch * 4).prefix(4))) { item in
                    NavigationLink(value: Route.detail(item)) {
                        ArticleTile(media: item, prominent: false)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .id(batch)
            .transition(.opacity)
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    chip("全部", query: nil)
                    ForEach(edition.topics, id: \.self) { query in chip(query.title, query: query) }
                }
                .padding(.leading, 16)
                .padding(.trailing, 12)
            }
            .scrollIndicators(.hidden)
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing) }
            if let directory = (source as? any DirectoryProviding)?.directories.first {
                NavigationLink(value: Route.list(sourceID, directory.query)) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular, in: .circle)
                }
                .accessibilityLabel("更多分类")
                .padding(.trailing, 16)
            }
        }
    }

    private func chip(_ title: String, query: ListQuery?) -> some View {
        let selected = topic == query
        return Button { topic = query } label: {
            Text(title).font(.subheadline.weight(selected ? .bold : .medium))
                .padding(.horizontal, 15).frame(minHeight: 35)
                .foregroundStyle(selected ? tint : Color.white.opacity(0.86))
                .background(selected ? Color.white : Color.white.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ArticleTile: View {
    let media: MediaSummary
    let prominent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            CoverImage(media, maxPixel: prominent ? 760 : 530, radius: prominent ? 15 : 12, shape: .landscape)
                .overlay { RoundedRectangle(cornerRadius: prominent ? 15 : 12).strokeBorder(.white.opacity(0.1)) }
            Text(media.title)
                .font(prominent ? .subheadline.weight(.semibold) : .footnote.weight(.medium))
                .lineSpacing(3).lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .contentShape(.rect)
    }
}

private struct ArticleTimeline: View {
    @State private var pages: Paginator<MediaSummary>
    let sourceID: SourceID

    init(edition: ArticleFeed, source: any MediaSource, topic: ListQuery?) {
        sourceID = source.descriptor.id
        _pages = State(initialValue: ArticlePaging.paginator(edition: edition, source: source, topic: topic))
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            PaginatorStates(pages, source: sourceID)
            ForEach(pages.items) { item in
                NavigationLink(value: Route.detail(item)) {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.title).font(.body.weight(.medium))
                                .multilineTextAlignment(.leading).lineSpacing(3).lineLimit(3)
                            if let subtitle = item.subtitle, !subtitle.isEmpty {
                                HStack(spacing: 5) {
                                    if let date = item.publishedAt, Date.now.timeIntervalSince(date) >= 0,
                                       Date.now.timeIntervalSince(date) < 86400 * 7 {
                                        Text(date, format: .relative(presentation: .numeric))
                                            .environment(\.locale, Locale(identifier: "zh_CN"))
                                        if let category = subtitle.components(separatedBy: " · ").dropFirst().first {
                                            Text("· " + category)
                                        }
                                    } else {
                                        Text(subtitle)
                                    }
                                }
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if item.cover != nil {
                            CoverImage(item, maxPixel: 420, radius: 11, shape: .landscape)
                                .frame(width: 122)
                        }
                    }
                    .contentShape(.rect)
                    .padding(.vertical, 16)
                }
                .buttonStyle(.plain)
                .task { await pages.loadMoreIfNeeded(item) }
                Divider().opacity(0.5)
            }
            PaginatorFooter(pages)
        }
        .padding(.horizontal, 16)
        .task { await pages.loadIfNeeded() }
    }
}

@MainActor enum ArticlePaging {
    static func paginator(edition: ArticleFeed, source: any MediaSource, topic: ListQuery?) -> Paginator<MediaSummary> {
        let reserved = Set((edition.focus + edition.trending.items + edition.suggestions).map(\.ref))
        return Paginator { cursor in
            var next = cursor
            repeat {
                let page: Page<MediaSummary>
                if topic == nil, next == nil {
                    page = edition.firstPage
                } else {
                    page = try await source.list(topic ?? edition.latest, cursor: next)
                }
                try Task.checkCancellation()
                let items = page.items.filter { !reserved.contains($0.ref) }
                guard items.isEmpty, let following = page.next, following != next else {
                    return Page(items: items, next: page.next)
                }
                next = following
            } while true
        }
    }
}
