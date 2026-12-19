import SwiftUI
import FrameCore
import FrameStorage
import FrameUI

/// Search tab: history while idle, results after submitting.
public struct SearchView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.sources) private var sources
    @State private var text = ""
    @State private var submitted: String?

    public init() {}

    public var body: some View {
        Group {
            if let submitted, !submitted.isEmpty {
                AllSourceResults(keyword: submitted, sources: targets(for: submitted)).id(submitted)
            } else {
                history
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "标题、作者、标签或编号")
        .onSubmit(of: .search) { submit(text) }
        .onChange(of: text) { _, value in if value.isEmpty { submitted = nil } }
    }

    private func targets(for word: String) -> [any MediaSource] {
        guard let url = URL(string: word), let target = sources.sources.first(where: {
            ($0 as? any MediaLinkProviding)?.reference(for: url) != nil
        }) else { return sources.sources }
        return [target]
    }

    private func submit(_ keyword: String) {
        let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        if let url = URL(string: word), let target = targets(for: word).first as? any MediaLinkProviding,
           target.reference(for: url) != nil, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.query = nil
            parts.fragment = nil
            text = parts.string ?? word
        } else {
            settings.remember(word)
            text = word
        }
        submitted = text
    }

    private var history: some View {
        List {
            if settings.searchHistory.isEmpty {
                ContentUnavailableView("搜索", systemImage: "magnifyingglass", description: Text("同时搜索所有已启用的来源"))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(settings.searchHistory, id: \.self) { word in
                        Button { submit(word) } label: {
                            HStack {
                                Label(word, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .onDelete { settings.searchHistory.remove(atOffsets: $0) }
                } header: {
                    HStack {
                        Text("最近搜索")
                        Spacer()
                        Button("清空") { settings.searchHistory.removeAll() }.font(.footnote).textCase(nil)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

/// Keep each source independent so a slow site cannot hide another site's matches.
@MainActor @Observable
final class AllSourceSearch {
    private(set) var matches: [SourceID: [MediaSummary]] = [:]
    private(set) var errors: [SourceID: SourceError] = [:]
    private(set) var pending = Set<SourceID>()
    private var generation = 0

    func run(_ sources: [any MediaSource], keyword: String) async {
        generation += 1
        let current = generation
        pending = Set(sources.map(\.descriptor.id))
        errors = [:]
        matches = matches.filter { pending.contains($0.key) }
        await withTaskGroup(of: (SourceID, Result<[MediaSummary], SourceError>).self) { group in
            for source in sources {
                group.addTask {
                    let id = source.descriptor.id
                    do {
                        let page = try await source.search(SearchQuery(keyword: keyword), cursor: nil)
                        var seen = Set<MediaRef>()
                        return (id, .success(page.items.filter { seen.insert($0.ref).inserted }))
                    } catch {
                        return (id, .failure(SourceError.from(error) as? SourceError ?? .site(error.localizedDescription)))
                    }
                }
            }
            for await (id, result) in group {
                guard current == generation, !Task.isCancelled else { group.cancelAll(); break }
                pending.remove(id)
                switch result {
                case .success(let items): matches[id] = items.isEmpty ? nil : items
                case .failure(let error): errors[id] = error
                }
            }
        }
    }
}

private struct AllSourceResults: View {
    let keyword: String
    let sources: [any MediaSource]
    @State private var search = AllSourceSearch()
    @State private var lastSources: [SourceID]?

    var body: some View {
        List {
            ForEach(sources, id: \.descriptor.id) { source in
                let descriptor = source.descriptor
                let route = Route.search(descriptor.id, SearchQuery(keyword: keyword))
                if let items = search.matches[descriptor.id] {
                    Section {
                        ForEach(items.prefix(4)) { media in
                            NavigationLink(value: Route.detail(media)) { MediaRow(media) }
                        }
                        NavigationLink(value: route) { Text("查看全部与筛选").font(.subheadline) }
                    } header: {
                        Label(descriptor.name, systemImage: descriptor.symbol)
                            .font(.headline).foregroundStyle(.primary)
                    }
                }
            }
            if lastSources == nil || !search.pending.isEmpty {
                ProgressView("搜索中…").frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if search.matches.isEmpty && search.errors.isEmpty {
                ContentUnavailableView("没有找到相关内容", systemImage: "magnifyingglass")
                    .listRowBackground(Color.clear)
            }
            if !search.errors.isEmpty {
                DisclosureGroup("部分来源未完成搜索") {
                    ForEach(sources, id: \.descriptor.id) { source in
                        let descriptor = source.descriptor
                        if let error = search.errors[descriptor.id] {
                            NavigationLink(value: Route.search(descriptor.id, SearchQuery(keyword: keyword))) {
                                VStack(alignment: .leading) {
                                    Text(descriptor.name)
                                    Text(SourceError.message(error)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .font(.subheadline)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await search.run(sources, keyword: keyword) }
        .task(id: sources.map(\.descriptor.id)) {
            let ids = sources.map(\.descriptor.id)
            guard lastSources != ids || !search.pending.isEmpty else { return }
            lastSources = ids
            await search.run(sources, keyword: keyword)
        }
    }
}

/// Results page for a tag or creator tapped elsewhere.
public struct SearchResultsView: View {
    let sourceID: SourceID
    let query: SearchQuery
    @Environment(\.sources) private var sources

    public init(source: SourceID, query: SearchQuery) {
        sourceID = source
        self.query = query
    }

    public var body: some View {
        Group {
            if let source = sources.source(sourceID) {
                SearchResultsContent(source: source, keyword: query.keyword, initial: query.selections)
            }
        }
        .navigationTitle(query.keyword)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SearchResultsContent: View {
    let source: any MediaSource
    let keyword: String
    @State private var selections: [String: [String]]
    @State private var schema = FilterSchema.empty
    @State private var paginator: Paginator<MediaSummary>?

    init(source: any MediaSource, keyword: String, initial: [String: [String]] = [:]) {
        self.source = source
        self.keyword = keyword
        _selections = State(initialValue: initial)
    }

    var body: some View {
        List {
            if let paginator {
                ForEach(paginator.items) { media in
                    NavigationLink(value: Route.detail(media)) { MediaRow(media) }
                        .task { await paginator.loadMoreIfNeeded(media) }
                }
                PaginatorStates(paginator, source: source.descriptor.id, emptyTitle: "没有找到相关内容", emptySymbol: "magnifyingglass")
                    .listRowBackground(Color.clear)
                PaginatorFooter(paginator).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await paginator?.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !schema.groups.isEmpty {
                    Menu {
                        ForEach(schema.groups) { group in
                            Picker(group.title, selection: Binding(
                                get: { selections[group.id]?.first ?? group.defaults.first ?? "" },
                                set: { selections[group.id] = [$0] })) {
                                ForEach(group.options) { Text($0.title).tag($0.id) }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
            }
        }
        .task { schema = (try? await source.searchSchema()) ?? .empty }
        .task(id: selections) {
            let query = SearchQuery(keyword: keyword, selections: selections)
            let source = self.source
            let paginator = Paginator<MediaSummary> { cursor in try await source.search(query, cursor: cursor) }
            self.paginator = paginator
            await paginator.loadIfNeeded()
        }
    }
}
