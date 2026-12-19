import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FrameDownloads

/// The 书架 tab: one page with a rail per collection (继续看, 收藏, 已下载, 收藏的演员).
/// 「全部」 on a rail opens the full grid, which is the same for every collection.
public struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.accent) private var accent
    @Environment(\.sources) private var sources

    @State private var query = ""

    /// Cards per rail; the rest is behind 「全部」.
    private let railLimit = 12

    /// Every cover in a rail has the same height, and its width follows its own shape, so
    /// portrait comics and landscape videos line up in one row.
    private func cardWidth(_ media: MediaSummary, coverHeight: CGFloat) -> CGFloat {
        (coverHeight * media.coverShape.aspectRatio).rounded()
    }

    public init() {}

    public var body: some View {
        let history = library.history(limit: railLimit)
        let favorites = library.favorites()
        let groups = DownloadGroup.group(library.downloads())
        let creators = library.savedCreators()
        Group {
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                ShelfSearchResults(query: query)
            } else if history.isEmpty && favorites.isEmpty && groups.isEmpty && creators.isEmpty {
                ContentUnavailableView("书架还是空的", systemImage: "books.vertical",
                                       description: Text("看过、收藏和下载的作品都会出现在这里"))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        if !history.isEmpty { continueRail(history) }
                        if !favorites.isEmpty { favoritesRail(favorites) }
                        if !groups.isEmpty { downloadsRail(groups) }
                        if !creators.isEmpty { creatorsRail(creators) }
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .navigationTitle("书架")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索书架里的标题、番号或\(sources.creatorLabel(creators))")
        .navigationDestination(for: ShelfDestination.self) { destination in
            switch destination {
            case .collection(let collection): ShelfGridView(collection: collection)
            case .downloadedWork(let media): DownloadedWorkView(media: media)
            }
        }
    }

    // MARK: Rails

    private func header(_ collection: ShelfCollection, detail: String? = nil) -> some View {
        SectionHeader(title: collection.title) {
            NavigationLink(value: ShelfDestination.collection(collection)) {
                HStack(spacing: 2) {
                    if let detail { Text(detail + " · ").foregroundStyle(Color.secondary) }
                    Text("全部")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline)
            }
        }
    }

    /// Largest cards, since resuming is what the shelf is used for most.
    private func continueRail(_ items: [HistoryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(.history)
            rail(items, id: \.id) { item in
                NavigationLink(value: Route.detail(item.media)) {
                    ShelfCard(media: item.media, overlay: .progress(item.position.fraction),
                              status: historyStatus(item))
                        .frame(width: cardWidth(item.media, coverHeight: 150))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("删除记录", systemImage: "trash", role: .destructive) { library.removeHistory(item.media.ref) }
                }
            }
        }
    }

    private func favoritesRail(_ items: [FavoriteEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(.favorites, detail: "\(items.count) 部")
            rail(Array(items.prefix(railLimit)), id: \.id) { item in
                NavigationLink(value: Route.detail(item.media)) {
                    ShelfCard(media: item.media, status: item.media.subtitle ?? "")
                        .frame(width: cardWidth(item.media, coverHeight: 136))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("取消收藏", systemImage: "heart.slash", role: .destructive) { library.setFavorite(item.media, false) }
                }
            }
        }
    }

    private func downloadsRail(_ groups: [DownloadGroup]) -> some View {
        let entries = groups.flatMap(\.entries)
        let size = groups.reduce(0) { $0 + downloads.bytes($1) }
        return VStack(alignment: .leading, spacing: 12) {
            header(.downloads, detail: formatBytes(size))
            let running = entries.filter(\.isDownloading).count
            let stalled = entries.filter(\.isStalled).count
            if running > 0 || stalled > 0 {
                NavigationLink(value: ShelfDestination.collection(.downloads)) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            if let fraction = downloads.activeFraction(entries) {
                                Text(verbatim: "正在下载 \(running) 项 · \(Int(fraction * 100))%")
                            } else {
                                Text(verbatim: "没有正在下载的项目")
                            }
                            Spacer()
                            if stalled > 0 {
                                Text(verbatim: "\(stalled) 项暂停或失败").foregroundStyle(Color.secondary)
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(Color.primary)
                        if let fraction = downloads.activeFraction(entries) {
                            ProgressView(value: fraction).tint(accent)
                        }
                    }
                    .padding(12)
                    .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            }
            rail(Array(groups.prefix(railLimit)), id: \.media.ref) { group in
                NavigationLink(value: ShelfDestination.downloadedWork(group.media)) {
                    ShelfCard(media: group.media, overlay: downloads.overlay(group), status: downloads.status(group))
                        .frame(width: cardWidth(group.media, coverHeight: 136))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func creatorsRail(_ creators: [SavedCreator]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "收藏的\(sources.creatorLabel(creators))")
            rail(creators, id: \.id) { person in
                NavigationLink(value: Route.list(person.source, person.works)) {
                    VStack(spacing: 6) {
                        Text(String(person.works.title.prefix(1)))
                            .font(.title2.bold())
                            .foregroundStyle(accent)
                            .frame(width: 60, height: 60)
                            .background(accent.opacity(0.14), in: .circle)
                        Text(person.works.title)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(width: 72)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("取消收藏", systemImage: "heart.slash", role: .destructive) { library.setSaved(person, false) }
                }
            }
        }
    }

    private func rail<Item, ID: Hashable, Card: View>(_ items: [Item], id: KeyPath<Item, ID>,
                                                     @ViewBuilder card: @escaping (Item) -> Card) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items, id: id) { card($0) }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
    }
}
