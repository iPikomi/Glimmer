import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FrameDownloads

/// Full grid of one collection. Every collection uses the same layout: a kind picker, a menu for
/// sources and sorting, and one section per kind (漫画, 视频) with the same card.
struct ShelfGridView: View {
    @Environment(LibraryStore.self) var library
    @Environment(DownloadManager.self) var downloads
    @Environment(\.sources) var sources
    let collection: ShelfCollection

    @State var filter = ShelfFilter()
    @State var sort: ShelfSort = .recent
    @State var confirmingClear = false

    var body: some View {
        content
            .navigationTitle(collection.gridTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索\(collection.gridTitle)的标题或番号")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
            .confirmationDialog("清空全部历史记录？", isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { library.clearHistory() }
            }
    }

    @ViewBuilder private var content: some View {
        switch collection {
        case .history:
            let items = library.history().shelfSorted(sort)
            grid(items, all: items.map(\.media), empty: ("还没有历史记录", "clock")) { item, shape in
                NavigationLink(value: Route.detail(item.media)) {
                    ShelfCard(media: item.media, shape: shape, overlay: .progress(item.position.fraction),
                              status: historyStatus(item) + "\n" + relativeTime(item.updatedAt))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("删除记录", systemImage: "trash", role: .destructive) { library.removeHistory(item.media.ref) }
                }
            }
        case .favorites:
            let items = library.favorites().shelfSorted(sort)
            grid(items, all: items.map(\.media), empty: ("还没有收藏", "heart")) { item, shape in
                NavigationLink(value: Route.detail(item.media)) {
                    ShelfCard(media: item.media, shape: shape, status: item.media.subtitle ?? "")
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("取消收藏", systemImage: "heart.slash", role: .destructive) { library.setFavorite(item.media, false) }
                }
            }
        case .downloads:
            let groups = DownloadGroup.group(library.downloads()).shelfSorted(sort) { downloads.bytes($0) }
            grid(groups, all: groups.map(\.media), empty: ("还没有下载", "arrow.down.circle")) { group, shape in
                NavigationLink(value: ShelfDestination.downloadedWork(group.media)) {
                    ShelfCard(media: group.media, shape: shape, overlay: downloads.overlay(group),
                              status: downloads.status(group))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("删除全部下载", systemImage: "trash", role: .destructive) { downloads.delete(media: group.media.ref) }
                }
            }
        }
    }

    private func grid<Item: ShelfItem, Card: View>(_ items: [Item], all: [MediaSummary], empty: (String, String),
                                                  @ViewBuilder card: @escaping (Item, CoverShape) -> Card) -> some View {
        let sections = filter.sections(items)
        let kinds = Set(all.map(\.ref.kind))
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if kinds.count > 1 { kindPicker }
                if sections.isEmpty {
                    Group {
                        if !filter.query.trimmingCharacters(in: .whitespaces).isEmpty {
                            ContentUnavailableView.search(text: filter.query)
                        } else {
                            ContentUnavailableView(filter.isEmpty ? empty.0 : "没有符合条件的作品", systemImage: empty.1)
                        }
                    }
                    .padding(.top, 60)
                }
                ForEach(sections, id: \.kind) { section in
                    let shape = CoverShape.dominant(section.items.map(\.media))
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(section.kind.shelfName).font(.title3.bold())
                            Text("\(section.items.count) 部").font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: shape.gridColumns, spacing: 16) {
                            ForEach(section.items, id: \.media.ref) { item in card(item, shape) }
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .onChange(of: all.map(\.ref.source), initial: true) { _, present in
            // Drop filters for sources that no longer have anything here.
            filter.sources.formIntersection(present)
        }
    }

    private var kindPicker: some View {
        HStack(spacing: 8) {
            FilterChip(title: "全部", selected: filter.kind == nil) { filter.kind = nil }
            ForEach(MediaKind.allCases, id: \.self) { kind in
                FilterChip(title: kind.shelfName, selected: filter.kind == kind) { filter.kind = kind }
            }
        }
    }

    /// Sources and sorting live in one menu, so new sources never change the page layout.
    private var menu: some View {
        Menu {
            Section("来源") {
                Toggle("全部来源", isOn: Binding(get: { filter.sources.isEmpty }, set: { if $0 { filter.sources = [] } }))
                ForEach(sources.shelfOrder(presentSources), id: \.id) { descriptor in
                    Toggle(descriptor.name, isOn: Binding(
                        get: { filter.sources.contains(descriptor.id) },
                        set: { on in
                            if on { filter.sources.insert(descriptor.id) } else { filter.sources.remove(descriptor.id) }
                        }))
                }
            }
            // Toggles in a Section, like 来源 above: an inline Picker drops its title inside a Menu.
            Section("排序") {
                ForEach(collection.sorts) { option in
                    Toggle(option.name(in: collection), isOn: Binding(get: { sort == option }, set: { if $0 { sort = option } }))
                }
            }
            if collection == .history {
                Button("清空全部历史", systemImage: "trash", role: .destructive) { confirmingClear = true }
            }
        } label: {
            Label("筛选与排序", systemImage: filter.sources.isEmpty
                  ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    private var presentSources: Set<SourceID> {
        switch collection {
        case .history: Set(library.history().map(\.media.ref.source))
        case .favorites: Set(library.favorites().map(\.media.ref.source))
        case .downloads: Set(library.downloads().map(\.media.ref.source))
        }
    }
}

struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(selected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Color(uiColor: .tertiarySystemFill)),
                            in: .capsule)
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
    }
}
