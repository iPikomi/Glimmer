import SwiftUI
import FrameCore
import FrameUI

@MainActor @Observable
final class HomeModel {
    let source: any MediaSource
    private(set) var feed: Loadable<Feed> = .idle
    /// The poster pager: today's top ten, or the feed's first row for sources without a ranking.
    private(set) var hero: [MediaSummary] = []
    /// The day `hero` was loaded for, so it follows the ranking when the date changes.
    private var heroDay: String?

    static let heroCount = 10

    init(source: any MediaSource) { self.source = source }

    func load() async {
        if feed.value == nil { feed = .loading }
        async let ranking: Void = loadHero()
        do {
            feed = .loaded(try await source.feed())
        } catch is CancellationError {
        } catch {
            // Keep what is on screen when a refresh fails.
            if feed.value == nil { feed = .failure(error) }
        }
        await ranking
        if heroDay == nil { hero = feedHero }
    }

    /// Reloads the poster when the day has turned since it was loaded.
    func refreshIfNewDay() async {
        guard heroDay != nil, heroDay != Self.today else { return }
        await loadHero()
    }

    private func loadHero() async {
        guard let ranking = source as? any DailyRankingProviding else { return }
        let day = Self.today
        do {
            let page = try await source.list(ranking.dailyRanking, cursor: nil)
            try Task.checkCancellation()
            guard !page.items.isEmpty else { return }
            hero = Array(page.items.prefix(Self.heroCount))
            heroDay = day
        } catch {
            // The feed's first row stands in until the ranking loads.
        }
    }

    private var feedHero: [MediaSummary] {
        if let articles = feed.value?.articles { return articles.focus }
        guard let section = feed.value?.sections.first(where: { !$0.items.isEmpty }) else { return [] }
        return Array(section.items.prefix(Self.heroCount))
    }

    /// The site's day, by the device's calendar.
    static var today: String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
    }

    /// Rank badges only make sense when the poster shows a ranking.
    var heroIsRanking: Bool { heroDay != nil }
}

/// Discover tab: a source's home feed with a full-bleed poster pager and horizontal rails.
public struct HomeView: View {
    @Environment(\.sources) private var sources
    @AppStorage("browse.source") private var selectedSource = ""

    public init() {}

    private var source: (any MediaSource)? {
        sources.source(SourceID(selectedSource)) ?? sources.sources.first
    }

    public var body: some View {
        Group {
            if let source {
                HomeContent(source: source).id(source.descriptor.id)
            } else {
                ContentUnavailableView("没有可用的来源", systemImage: "square.stack.3d.up.slash")
            }
        }
        // Links and toolbar icons in white: the theme colour can vanish on a poster-coloured page.
        .tint(.white)
        .navigationTitle("发现")
        // The poster sits where the title would be; the title still names the tab in back menus.
        .toolbarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            if sources.sources.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    SourcePicker(selection: $selectedSource).tint(.white)
                }
            }
            if let lists = source as? any ListFiltering, let id = source?.descriptor.id,
               !lists.catalog.isEmpty || !menuDirectories.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(lists.catalog, id: \.self) { query in
                            NavigationLink(value: Route.list(id, query)) { Text(query.title) }
                        }
                        if !menuDirectories.isEmpty {
                            Section {
                                ForEach(menuDirectories) { directory in
                                    NavigationLink(value: Route.list(id, directory.query)) {
                                        Label(directory.query.title, systemImage: directory.symbol)
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "square.grid.2x2").foregroundStyle(.white).accessibilityLabel("浏览列表")
                    }
                    .tint(.white)
                }
            }
        }
    }

    /// Directories the source wants in the top-right menu rather than under the poster.
    private var menuDirectories: [BrowseDirectory] {
        guard let provider = source as? any DirectoryProviding, provider.directoriesInMenu else { return [] }
        return provider.directories
    }
}

struct SourcePicker: View {
    @Environment(\.sources) private var sources
    @Binding var selection: String

    var body: some View {
        let current = sources.source(SourceID(selection))?.descriptor ?? sources.descriptors.first
        Menu {
            ForEach(sources.descriptors) { option in
                Button {
                    selection = option.id.rawValue
                } label: {
                    Label(option.name, systemImage: option.id == current?.id ? "checkmark" : option.symbol)
                }
            }
        } label: {
            Image(systemName: "square.stack.3d.up").foregroundStyle(.white)
        }
        .accessibilityLabel("切换来源")
        .accessibilityValue(current?.name ?? "")
    }
}

struct HomeContent: View {
    @State private var model: HomeModel
    /// Size of the scroll view including the area under the status bar and toolbar.
    @State private var viewport: CGSize = .zero
    @State private var topInset: CGFloat = 0
    @State private var heroOnScreen = true

    init(source: any MediaSource) { _model = State(initialValue: HomeModel(source: source)) }

    @State private var tint: Color = PosterTint.fallback
    @State private var current: MediaSummary?
    @Environment(\.scenePhase) private var scenePhase

    private var heroItems: [MediaSummary] { model.hero }

    private var heroHeight: CGFloat {
        HomeHero.height(for: heroItems.isEmpty ? .portrait : .dominant(heroItems), in: viewport)
    }

    /// The poster runs up behind the toolbar, so whatever replaces it needs the inset back.
    private var hasHero: Bool {
        switch model.feed {
        case .idle, .loading: true
        case .failed: false
        case .loaded: !heroItems.isEmpty
        }
    }

    var body: some View {
        let heroBottom = heroHeight - topInset - 24
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                switch model.feed {
                case .idle, .loading:
                    HomeSkeleton(heroHeight: heroHeight)
                case .failed(let error):
                    directories
                    SourceErrorView(error, source: model.source.descriptor.id) { await model.load() }
                case .loaded(let feed):
                    if !heroItems.isEmpty {
                        HomeHero(items: heroItems, height: heroHeight, ranked: model.heroIsRanking,
                                 sourceName: model.source.descriptor.name) { media, color in
                            current = media
                            withAnimation(.easeOut(duration: 0.6)) { tint = color }
                        }
                        .padding(.bottom, -8)
                    }
                    if let edition = feed.articles {
                        ArticleHome(edition: edition, source: model.source, tint: tint)
                            .id(edition.id)
                    } else {
                        directories
                        ForEach(feed.sections) { section in
                            FeedRail(section: section, source: model.source.descriptor.id)
                        }
                    }
                }
            }
            .padding(.top, hasHero ? 0 : topInset + 8)
            .padding(.bottom, 24)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y < heroBottom
        } action: { _, visible in
            heroOnScreen = visible
        }
        // No blur under the toolbar while the poster sits behind it; back once rails scroll there.
        .scrollEdgeEffectHidden(hasHero && heroOnScreen, for: .top)
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { topInset = $0.top }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
        .ignoresSafeArea(edges: .top)
        // The whole page takes the colour of the poster on show, as the detail page does.
        .background { PosterBackdrop(media: hasHero ? current : nil, tint: hasHero ? tint : PosterTint.fallback) }
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .refreshable { await model.load() }
        .task { if model.feed.value == nil { await model.load() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshIfNewDay() } }
        }
    }

    /// Category shortcuts for sources that have them, under the poster.
    @ViewBuilder private var directories: some View {
        if let provider = model.source as? any DirectoryProviding, !provider.directoriesInMenu {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 12) {
                ForEach(provider.directories) { directory in
                    NavigationLink(value: Route.list(model.source.descriptor.id, directory.query)) {
                        VStack(spacing: 6) {
                            Image(systemName: directory.symbol)
                                .font(.title3.weight(.medium))
                                .frame(width: 44, height: 44)
                                .background(.white.opacity(0.1), in: .circle)
                            Text(directory.query.title).font(.subheadline).foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct FeedRail: View {
    let section: FeedSection
    let source: SourceID
    @State private var offset = 0

    private var items: [MediaSummary] {
        guard let size = section.batchSize, size > 0, section.items.count > size else { return section.items }
        return (0..<size).map { section.items[(offset + $0) % section.items.count] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: section.title) {
                if let size = section.batchSize, size > 0, section.items.count > size {
                    Button("换一批", systemImage: "shuffle") {
                        offset = (offset + size) % section.items.count
                    }
                    .font(.subheadline)
                } else if let more = section.more {
                    MoreLink(.list(source, more))
                }
            }
            let shape = CoverShape.dominant(section.items)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { media in
                        NavigationLink(value: Route.detail(media)) { MediaCard(media, shape: shape).frame(width: shape.railWidth) }
                            .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .id(offset)
        }
    }
}

struct HomeSkeleton: View {
    let heroHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Rectangle()
                .fill(Color(uiColor: .secondarySystemFill))
                .frame(height: heroHeight)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, PosterTint.fallback], startPoint: .top, endPoint: .bottom)
                        .frame(height: heroHeight * 0.4)
                }
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    Capsule().fill(Color(uiColor: .secondarySystemFill)).frame(width: 120, height: 18)
                    HStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemFill))
                                .frame(width: 112, height: 150)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .redacted(reason: .placeholder)
    }
}
