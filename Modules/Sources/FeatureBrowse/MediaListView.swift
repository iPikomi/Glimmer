import SwiftUI
import FrameCore
import FrameUI
import FrameStorage

/// A source list ("更多", rankings, weekly updates) as a cover grid, with the filters the
/// source declares for it.
public struct MediaListView: View {
    let sourceID: SourceID
    let initialQuery: ListQuery
    @Environment(LibraryStore.self) private var library
    @State private var searchText = ""
    @State private var query: ListQuery
    @State private var paginator: Paginator<MediaSummary>?
    @State private var entries: Paginator<BrowseEntry>?
    @Environment(\.sources) private var sources

    public init(source: SourceID, query: ListQuery) {
        sourceID = source
        initialQuery = query
        _query = State(initialValue: query)
    }

    private var creators: (any CreatorListing)? { sources.source(sourceID) as? any CreatorListing }
    private var creatorLabel: String { creators?.creatorLabel ?? "创作者" }
    private struct Request: Equatable {
        var query: ListQuery
        var keyword: String
    }
    private var keyword: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var directory: (any DirectoryProviding)? {
        guard let provider = sources.source(sourceID) as? any DirectoryProviding,
              provider.directories.contains(where: { $0.id == query.id }) else { return nil }
        return provider
    }

    private var schema: FilterSchema {
        (sources.source(sourceID) as? any ListFiltering)?.filters(for: query) ?? .empty
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if creators?.isCreatorDirectory(query) == true {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索\(creatorLabel)", text: $searchText)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                        if !searchText.isEmpty {
                            Button("清除", systemImage: "xmark.circle.fill") { searchText = "" }
                                .labelStyle(.iconOnly).foregroundStyle(.secondary)
                        }
                    }
                    .padding(11)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
                    .padding(.horizontal, 16)
                }
                if keyword.isEmpty, !schema.groups.isEmpty {
                    FilterBar(schema: schema, selection: { query.params[$0] }, select: { group, option in
                        query.params[group] = option
                    })
                }
                if let entries {
                    DirectoryGrid(source: sourceID, entries: entries)
                } else if let paginator {
                    MediaGrid(paginator, source: sourceID)
                }
            }
            .padding(.bottom, 16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(query.title)
        .toolbar {
            if let key = creators?.creatorKey(for: initialQuery) {
                ToolbarItem(placement: .topBarTrailing) {
                    let person = SavedCreator(source: sourceID, key: key, works: initialQuery)
                    let saved = library.isSaved(person)
                    Button(saved ? "取消收藏\(creatorLabel)" : "收藏\(creatorLabel)", systemImage: saved ? "heart.fill" : "heart") {
                        library.setSaved(person, !saved)
                    }
                    .tint(saved ? .pink : nil)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if let entries { await entries.refresh() } else { await paginator?.refresh() }
        }
        .task(id: Request(query: query, keyword: keyword)) {
            let current = query
            if let directory {
                let name = keyword
                let search = creators
                let entries = Paginator<BrowseEntry> { cursor in
                    if let search, !name.isEmpty { return try await search.searchCreators(name) }
                    return try await directory.directory(current, cursor: cursor)
                }
                self.entries = entries
                if !name.isEmpty {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                }
                await entries.loadIfNeeded()
                return
            }
            guard let source = sources.source(sourceID) else { return }
            let paginator = Paginator<MediaSummary> { cursor in try await source.list(current, cursor: cursor) }
            self.paginator = paginator
            await paginator.loadIfNeeded()
        }
    }
}

/// One menu (or row of chips, for short groups) per filter group.
struct FilterBar: View {
    let schema: FilterSchema
    let selection: (String) -> String?
    let select: (String, String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(schema.groups) { group in
                    let current = selection(group.id) ?? group.defaults.first ?? group.options.first?.id
                    if Self.prefersChips(group) {
                        chips(group, current: current)
                    } else {
                        menu(group, current: current)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 4)
    }

    /// Short groups of short titles read better as a row of chips.
    static func prefersChips(_ group: FilterGroup) -> Bool {
        group.options.count <= 8 && group.options.allSatisfy { $0.title.count <= 3 } && !group.multiple
    }

    private func menu(_ group: FilterGroup, current: String?) -> some View {
        Menu {
            Picker(group.title, selection: Binding(get: { current ?? group.options.first?.id ?? "" }, set: { select(group.id, $0) })) {
                ForEach(group.options) { Text($0.title).tag($0.id) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(group.options.first { $0.id == current }?.title ?? group.title)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .buttonStyle(.glass)
    }

    @ViewBuilder private func chips(_ group: FilterGroup, current: String?) -> some View {
        ForEach(group.options) { option in
            if option.id == current {
                Button(option.title) {}
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.glassProminent)
            } else {
                Button(option.title) { select(group.id, option.id) }
                    .font(.subheadline)
                    .buttonStyle(.glass)
            }
        }
    }
}

private struct DirectoryGrid: View {
    let source: SourceID
    let entries: Paginator<BrowseEntry>
    @Environment(\.sources) private var sources
    @Environment(\.coversHidden) private var coversHidden

    var body: some View {
        PaginatorStates(entries, source: source, emptyTitle: "没有匹配的结果")
        if entries.items.contains(where: { $0.group != nil }) {
            let grouped = Dictionary(grouping: entries.items) { $0.group ?? "其他" }
            var seen = Set<String>()
            let names = entries.items.map { $0.group ?? "其他" }.filter { seen.insert($0).inserted }
            ForEach(names, id: \.self) { name in
                SectionHeader(title: name).padding(.top, 12)
                grid(grouped[name] ?? [])
            }
        } else {
            grid(entries.items)
        }
        PaginatorFooter(entries)
    }

    private func grid(_ items: [BrowseEntry]) -> some View {
        let portraits = items.contains { $0.image != nil }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: portraits ? 96 : 145), spacing: 12)], spacing: 14) {
            ForEach(items) { entry in
                NavigationLink(value: Route.list(source, entry.query)) {
                    VStack(spacing: 5) {
                        if portraits {
                            Group {
                                if let provider = sources.source(source) as? any CreatorPortraitProviding,
                                   let preview = entry.image, provider.creatorKey(for: entry.query) != nil {
                                    CreatorPortrait(provider, query: entry.query, preview: preview)
                                } else if entry.image == nil {
                                    Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(.secondary)
                                } else if coversHidden {
                                    ProtectedCover(entry.image)
                                } else {
                                    RemoteImage(entry.image, maxPixel: 240)
                                }
                            }
                            .frame(width: 78, height: 78)
                            .clipShape(.circle)
                        }
                        Text(entry.query.title).font(.subheadline.weight(.medium)).lineLimit(2)
                        if let subtitle = entry.subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: portraits ? 132 : 60)
                    .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(portraits ? 0 : 1),
                                in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .task { await entries.loadMoreIfNeeded(entry) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}
