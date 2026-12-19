import SwiftUI
import FrameCore
import FrameUI
import FrameStorage

import UIKit

/// Cards are a light veil over the tinted page, so the poster's colour shows through them.
private let cardBackground = Color.white.opacity(0.08)

// MARK: - Poster

/// The cover filling the width and running up behind the status bar, fading into the page at the
/// bottom with the caption over the fade. Video thumbnails fill the poster; a portrait comic
/// cover is shown whole in the middle over a blurred copy of itself, so nothing is cropped.
struct DetailPoster<Caption: View>: View {
    let media: MediaSummary
    let height: CGFloat
    let topInset: CGFloat
    /// The page colour the poster fades into.
    let fade: Color
    /// The cover once loaded, to pick the page colour from.
    let onImage: (UIImage) -> Void
    /// With covers hidden: the cover's average colour, read without showing it.
    let onAverage: (UIColor) -> Void
    @ViewBuilder let caption: Caption
    @Environment(\.coversHidden) private var coversHidden

    private var portrait: Bool { media.coverShape == .portrait }

    /// Room at the bottom for the caption, and at the top for the status and navigation bars.
    private static var captionSpace: CGFloat { 170 }
    private static var barSpace: CGFloat { 116 }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay { backdrop }
            .clipped()
            // The picture dissolves into the page's blurred background instead of ending on a line.
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: portrait ? 0.5 : 0.45),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay { scrims }
            .overlay(alignment: .bottom) {
                if portrait {
                    CoverImage(media, maxPixel: 900, radius: 8)
                        .frame(height: max(120, height - Self.captionSpace - max(topInset, Self.barSpace)))
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                        .padding(.bottom, Self.captionSpace)
                }
            }
            .overlay(alignment: .bottomLeading) {
                caption
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
    }

    @ViewBuilder private var backdrop: some View {
        if coversHidden {
            ProtectedCover(media.cover, onAverage: onAverage)
        } else if portrait {
            RemoteImage(media.cover, maxPixel: 300, onLoad: onImage)
                .blur(radius: 30, opaque: true)
                .overlay { fade.opacity(0.35) }
        } else {
            RemoteImage(media.cover, maxPixel: 1200, onLoad: onImage)
        }
    }

    /// A light wash at the top keeps the toolbar buttons readable; the bottom fades into the page.
    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
            Spacer(minLength: 0)
            // A soft shade under the caption so the title reads on any picture.
            // It eases out again at the very bottom, so no edge shows where the poster ends.
            LinearGradient(stops: [.init(color: fade.opacity(0), location: 0), .init(color: fade.opacity(0.4), location: 0.6),
                                   .init(color: fade.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: height * 0.4)
        }
        .allowsHitTesting(false)
    }
}

/// Source, badges, title, catalogue number or original title, and one line of facts.
struct DetailCaption: View {
    let media: MediaSummary
    let sourceName: String?
    let code: String?
    let facts: [String]
    let onPoster: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let sourceName {
                    Text(sourceName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(accent, in: .rect(cornerRadius: 6, style: .continuous))
                }
                ForEach(badges, id: \.self) { badge in
                    Text(badge)
                        .font(.caption)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.secondary.opacity(0.6)) }
                }
            }
            Text(media.title)
                .font(onPoster ? .title2.bold() : .title3.bold())
                .lineLimit(media.ref.kind == .article ? nil : 2)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
            if let code {
                Text(code).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
            }
            if !facts.isEmpty {
                Text(facts.joined(separator: " · "))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .shadow(color: onPoster ? .black.opacity(0.35) : .clear, radius: 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Short labels only, such as "1080p" or "完结"; durations and counts are in the facts line.
    private var badges: [String] {
        Array(([media.cornerLabel].compactMap { $0 } + media.badges)
            .filter { $0.count <= 6 && $0.wholeMatch(of: /[0-9:.,万次]+/) == nil }
            .prefix(2))
    }
}

// MARK: - Sections

/// The same heading, spacing and margins for every section of the page.
struct DetailSection<Trailing: View, Content: View>: View {
    let title: String
    let trailing: Trailing
    let content: Content

    init(title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.bold())
                Spacer()
                trailing
            }
            .padding(.horizontal, 20)
            content
        }
    }
}

extension DetailSection where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

struct TrailingLink: View {
    let title: String
    var body: some View {
        HStack(spacing: 2) {
            Text(title)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .font(.subheadline)
        .foregroundStyle(Color.white.opacity(0.7))
    }
}

// MARK: - Buttons

/// Favorite or download beside the main button, the same height as it.
struct SquareButton: View {
    let label: String
    let symbol: String
    var tint: Color? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint ?? .primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 50, height: 50)
                .background(cardBackground, in: .rect(cornerRadius: 14, style: .continuous))
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct ResumeBar: View {
    let fraction: Double
    let note: String
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 10) {
            Capsule().fill(.quaternary)
                .frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(accent).frame(width: proxy.size.width * min(1, max(0, fraction)))
                    }
                }
            Text(note).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
    }
}

struct CurrentBadge: View {
    let title: String
    @Environment(\.accent) private var accent
    var body: some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(accent, in: .capsule)
            .foregroundStyle(.white)
    }
}

// MARK: - Info

struct InfoFact: Hashable, Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

/// Two columns of label over value, so dates, lengths and counts line up instead of running
/// together in one line.
struct InfoGrid: View {
    let facts: [InfoFact]

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(stride(from: 0, to: facts.count, by: 2)), id: \.self) { row in
                if row > 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    cell(facts[row])
                    Group {
                        if row + 1 < facts.count { cell(facts[row + 1]) } else { Color.clear }
                    }
                    .overlay(alignment: .leading) { Divider() }
                }
            }
        }
        .background(cardBackground, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func cell(_ fact: InfoFact) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(fact.label).font(.caption).foregroundStyle(.secondary)
            Text(fact.value).font(.subheadline.monospacedDigit()).lineLimit(2).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

// MARK: - People

/// Actors, authors or studio as round portraits in a row. Tapping one opens their works; actors
/// of sources that keep a list of saved people can be saved from the context menu.
struct PeopleRow: View {
    let creators: [Creator]
    let source: SourceID

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(creators) { creator in
                    PersonCell(creator: creator, source: source)
                }
            }
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
    }
}

private struct PersonCell: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.sources) private var sources
    @Environment(\.accent) private var accent
    let creator: Creator
    let source: SourceID

    private var savable: SavedCreator? {
        guard let query = creator.list, let provider = sources.source(source) as? any CreatorListing,
              let key = provider.creatorKey(for: query) else { return nil }
        return SavedCreator(source: source, key: key, works: query)
    }

    private var route: Route? {
        creator.list.map { Route.list(source, $0) } ?? creator.query.map { Route.search(source, $0) }
    }

    var body: some View {
        let person = savable
        let saved = person.map { library.isSaved($0) } ?? false
        Group {
            if let route {
                NavigationLink(value: route) { cell(saved: saved) }.buttonStyle(.plain)
            } else {
                cell(saved: saved)
            }
        }
        .contextMenu {
            if let person {
                Button(saved ? "取消收藏" : "收藏", systemImage: saved ? "heart.slash" : "heart") {
                    library.setSaved(person, !saved)
                }
            }
            if let route {
                NavigationLink(value: route) { Label("全部作品", systemImage: "square.grid.2x2") }
            }
        }
    }

    private func cell(saved: Bool) -> some View {
        VStack(spacing: 6) {
            avatar
                .frame(width: 64, height: 64)
                .clipShape(.circle)
                .overlay(alignment: .bottomTrailing) {
                    if saved {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.pink, in: .circle)
                    }
                }
            Text(creator.name).font(.footnote).lineLimit(1)
            if let role = creator.role {
                Text(role).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(width: 76)
        .contentShape(.rect)
    }

    @ViewBuilder private var avatar: some View {
        if let provider = sources.source(source) as? any CreatorPortraitProviding,
           let query = creator.list, let preview = creator.avatar {
            CreatorPortrait(provider, query: query, preview: preview)
        } else if let image = creator.avatar {
            RemoteImage(image, maxPixel: 160)
        } else {
            Text(creator.name.prefix(1))
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(accent.gradient)
        }
    }
}

// MARK: - Series and comments

/// A playlist of separate videos, as a list with the one on this page marked.
struct SeriesList: View {
    let series: MediaCollection
    let current: MediaRef
    @State private var expanded = false

    private var shown: [MediaSummary] {
        guard !expanded, series.items.count > 5 else { return series.items }
        let index = series.items.firstIndex { $0.ref == current } ?? 0
        let start = max(0, min(index - 1, series.items.count - 5))
        return Array(series.items[start..<start + 5])
    }

    var body: some View {
        DetailSection(title: series.title.isEmpty ? "系列" : series.title) {
            if series.items.count > 5 {
                Button { withAnimation { expanded.toggle() } } label: {
                    TrailingLink(title: expanded ? "收起" : "全部 \(series.items.count) 部")
                }
            } else {
                Text("共 \(series.items.count) 部").font(.subheadline).foregroundStyle(.secondary)
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { offset, media in
                    if offset > 0 { Divider().padding(.leading, 144) }
                    row(media)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(cardBackground, in: .rect(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 20)
        }
    }

    private func row(_ media: MediaSummary) -> some View {
        let isCurrent = media.ref == current
        return NavigationLink(value: Route.detail(media)) {
            HStack(spacing: 12) {
                CoverImage(media, maxPixel: 320, radius: 8, shape: .landscape).frame(width: 120)
                VStack(alignment: .leading, spacing: 3) {
                    Text(media.title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if isCurrent {
                        CurrentBadge(title: "正在看")
                    } else if let first = media.badges.first {
                        Text(first).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isCurrent)
    }
}

struct CommentsRow: View {
    let count: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right").font(.title3).foregroundStyle(.secondary)
                Text(count.map { $0 > 0 ? "评论 \(formatCount($0))" : "评论" } ?? "评论").font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(cardBackground, in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Chips and lists

struct TagChip: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.footnote)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(cardBackground, in: .capsule)
            .overlay { Capsule().strokeBorder(.quaternary) }
            .foregroundStyle(.primary)
    }
}

public struct UnitChip: View {
    @Environment(\.accent) private var accent
    let title: String
    var current: Bool
    var downloaded: Bool

    public init(title: String, current: Bool = false, downloaded: Bool = false) {
        self.title = title
        self.current = current
        self.downloaded = downloaded
    }

    public var body: some View {
        HStack(spacing: 4) {
            if downloaded { Image(systemName: "arrow.down.circle.fill").font(.caption2) }
            Text(title).lineLimit(1)
        }
        .font(.footnote.weight(current ? .semibold : .regular))
        .foregroundStyle(current ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, minHeight: 40)
        .padding(.horizontal, 6)
        .background(current ? accent : cardBackground, in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
    }
}

/// All units of a work, newest last, with the current one highlighted.
public struct UnitListSheet: View {
    @Environment(\.accent) private var accent
    let units: [MediaUnit]
    let currentId: String?
    let select: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(units: [MediaUnit], currentId: String?, select: @escaping (Int) -> Void) {
        self.units = units
        self.currentId = currentId
        self.select = select
    }

    public var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(units.enumerated()), id: \.element.id) { index, unit in
                    Button { select(index) } label: {
                        HStack {
                            Text(unit.title).foregroundStyle(unit.ref.id == currentId ? accent : .primary)
                            Spacer()
                            if unit.ref.id == currentId { Image(systemName: "bookmark.fill").foregroundStyle(accent) }
                        }
                    }
                    .id(unit.ref.id)
                }
                .onAppear { if let currentId { proxy.scrollTo(currentId, anchor: .center) } }
            }
            .navigationTitle("目录 · \(units.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A text-only related link acquires its image independently. Keep the same
/// reference and title when navigating, including during a slow image load.
struct RelatedArticleLink: View {
    let media: MediaSummary
    let provider: any RelatedCoverProviding
    let railVisible: Bool
    @State private var cover: ImageRequest?
    @State private var visible = false
    @Environment(\.coversHidden) private var hidden

    private var summary: MediaSummary {
        var item = media
        item.cover = media.cover ?? cover
        return item
    }

    var body: some View {
        NavigationLink(value: Route.detail(summary)) {
            MediaCard(summary, shape: .landscape).frame(width: 168)
        }
        .buttonStyle(.plain)
        .onScrollVisibilityChange(threshold: 0.05) { visible = $0 }
        .task(id: railVisible && visible && !hidden) {
            guard railVisible, visible, !hidden, summary.cover == nil else { return }
            guard let request = await provider.relatedCover(for: media.ref), !Task.isCancelled else { return }
            cover = request
        }
    }
}
