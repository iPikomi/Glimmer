import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FrameDownloads

@MainActor @Observable
final class DetailModel {
    let seed: MediaSummary
    let source: (any MediaSource)?
    private(set) var detail: Loadable<MediaDetail> = .idle

    init(seed: MediaSummary, source: (any MediaSource)?) {
        self.seed = seed
        self.source = source
    }

    var summary: MediaSummary {
        guard var summary = detail.value?.summary else { return seed }
        if seed.ref.kind == .article, let cover = seed.cover {
            // The first inline picture may differ from the article's actual cover.
            summary.cover = cover
        } else if summary.cover == nil {
            summary.cover = seed.cover
        }
        if summary.cornerLabel == nil { summary.cornerLabel = seed.cornerLabel }
        return summary
    }

    var units: [MediaUnit] { detail.value?.units ?? [] }

    func load() async {
        guard let source else {
            detail = .failed(.notFound)
            return
        }
        if detail.value == nil { detail = .loading }
        do {
            let page = try await source.detail(seed.ref)
            try Task.checkCancellation()
            detail = .loaded(page)
            if let provider = source as? any RecommendationProviding {
                let updated = await provider.recommendations(for: page)
                try Task.checkCancellation()
                detail = .loaded(updated)
            }
        } catch is CancellationError {
        } catch {
            if detail.value == nil { detail = .failure(error) }
        }
    }

    func launch(at index: Int, position: PlaybackPosition? = nil) -> ReaderLaunch? {
        guard units.indices.contains(index) else { return nil }
        return ReaderLaunch(media: summary, units: units, index: index, position: position)
    }
}

/// Detail of any work, laid out the same way for every source: a large poster that runs up behind
/// the status bar, one main button (play or read) with favorite and download beside it, then
/// the source's own block (chapters, series episodes), the description, an info table, people,
/// tags and related works. Sections with nothing to show are left out.
///
/// The whole page sits on the poster's own colour, darkened, as players such as SenPlayer do.
/// Video does not start by itself: the main button opens the player over the whole screen.
public struct DetailView<Player: View>: View {
    private let player: (ReaderLaunch) -> Player
    @State private var model: DetailModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var articleScroll = ScrollPosition(idType: String.self)
    @State private var restoredArticle = false
    @State private var relatedVisible = false
    @State private var showingUnits = false
    @State private var showingDownloads = false
    @State private var expanded = false
    /// What the full screen player plays, while it is open.
    @State private var playing: PlayingItem?
    /// The poster's main colour, darkened, behind the whole page.
    @State private var tint: Color = PosterTint.fallback
    @State private var heroOnScreen = true
    @State private var topInset: CGFloat = 0
    @State private var viewport: CGSize = .zero
    @Environment(\.present) private var present
    @Environment(\.accent) private var accent
    @Environment(LibraryStore.self) private var library

    public init(seed: MediaSummary, source: (any MediaSource)?, @ViewBuilder player: @escaping (ReaderLaunch) -> Player) {
        self.player = player
        _model = State(initialValue: DetailModel(seed: seed, source: source))
    }

    private var sourceID: SourceID { model.seed.ref.source }
    private var isArticle: Bool { model.seed.ref.kind == .article }
    private var isVideo: Bool { model.seed.ref.kind == .video }

    private var heroHeight: CGFloat {
        guard viewport.width > 0, viewport.height > 0 else { return 460 }
        if isArticle { return min(viewport.height * 0.6, viewport.width * 0.95) }
        return isVideo
            ? min(viewport.width * 1.12, viewport.height * 0.6)
            : min(viewport.width * 1.3, viewport.height * 0.68)
    }

    public var body: some View {
        let heroBottom = heroHeight - topInset - 24
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                top
                if isArticle { articleActions } else { actions }
                switch model.detail {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                case .failed(let error):
                    SourceErrorView(error, source: sourceID) { await model.load() }
                case .loaded(let detail):
                    content(detail)
                }
            }
            .padding(.bottom, 32)
        }
        .scrollPosition($articleScroll, anchor: .top)
        .onScrollGeometryChange(for: CGSize.self) { geometry in
            isArticle ? geometry.contentSize : .zero
        } action: { _, size in
            restoreArticle(size: size)
        }
        .onScrollPhaseChange { _, phase, context in
            guard phase == .idle, restoredArticle else { return }
            let geometry = context.geometry
            let offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            let length = max(1, geometry.contentSize.height - geometry.containerSize.height + geometry.contentInsets.bottom)
            let viewport = ArticleProgress.Viewport(width: geometry.contentSize.width, height: geometry.contentSize.height,
                                                    offset: offset)
            library.recordReading(model.summary, blockID: articleScroll.viewID(type: String.self),
                                  fraction: offset / length, viewport: viewport)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y < heroBottom
        } action: { _, visible in
            heroOnScreen = visible
        }
        // No blur under the toolbar while the poster sits behind it.
        .scrollEdgeEffectHidden(heroOnScreen, for: .top)
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { topInset = $0.top }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
        .ignoresSafeArea(edges: .top)
        .background { PosterBackdrop(media: model.summary, tint: tint) }
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .tint(.white)
        .navigationTitle(heroOnScreen ? "" : model.summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = model.detail.value?.webURL {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .task {
            if model.detail.value == nil { await model.load() }
            #if DEBUG
            if isVideo, playing == nil, UserDefaults.standard.bool(forKey: "GlimmerDebugPlay") { start(0) }
            #endif
        }
        .refreshable { await model.load() }
        // Turns sideways together with the player fading in, and upright again before it fades out.
        .orientedCover(item: $playing) { item in player(item.launch) }
        .sheet(isPresented: $showingDownloads) {
            DownloadSheet(media: model.summary, units: model.units)
        }
        .sheet(isPresented: $showingUnits) {
            UnitListSheet(units: model.units, currentId: resume?.entry.unitId) { index in
                showingUnits = false
                start(index)
            }
        }
    }

    // MARK: Top

    private var top: some View {
        DetailPoster(media: model.summary, height: heroHeight, topInset: topInset, fade: tint,
                     onImage: { image in
                        Task {
                            let color = await PosterTint.color(of: image)
                            withAnimation(.easeOut(duration: 0.4)) { tint = color }
                        }
                     },
                     onAverage: { average in
                        let color = PosterTint.tone(average)
                        withAnimation(.easeOut(duration: 0.4)) { tint = color }
                     }) {
            DetailCaption(media: model.summary, sourceName: model.source?.descriptor.name,
                          code: code, facts: facts, onPoster: true)
        }
        .padding(.bottom, -12)
    }

    /// A catalogue number or original title, on its own line under the title.
    private var code: String? {
        model.detail.value?.originalTitle ?? model.detail.value?.stats.first { $0.symbol == "number" }?.value
    }

    /// One line under the title: author, then dates, length and counts.
    private var facts: [String] {
        let shown: Set<String> = ["calendar", "clock", "eye", "heart"]
        let stats = (model.detail.value?.stats ?? []).filter { shown.contains($0.symbol) }.prefix(3).map { stat in
            Int(stat.value).map { "\(formatCount($0)) \(stat.label)" } ?? stat.value
        }
        let author = model.detail.value?.creators.isEmpty == false ? nil : model.summary.subtitle
        let creator = model.detail.value?.creators.first.flatMap { isVideo ? nil : $0.name }
        return [creator ?? author].compactMap { $0 } + stats
    }

    private func restoreArticle(size: CGSize) {
        guard !restoredArticle, size.height > 0, let blocks = model.detail.value?.article?.blocks,
              !blocks.isEmpty else { return }
        let progress = library.articleProgress(model.seed.ref)
        restoredArticle = true
        // Only restore a pixel offset after layout, and only for the same layout.
        // A changed article, orientation or font size falls back to the block.
        if let saved = progress.viewport, abs(saved.width - size.width) < 1,
           abs(saved.height - size.height) < 8 {
            articleScroll.scrollTo(y: saved.offset)
        } else if let id = progress.blockID, blocks.contains(where: { $0.id == id }) {
            articleScroll.scrollTo(id: id, anchor: .top)
        } else if progress.fraction > 0 {
            articleScroll.scrollTo(y: progress.fraction * max(0, size.height - viewport.height))
        }
        library.recordReading(model.summary, blockID: progress.blockID, fraction: progress.fraction,
                              viewport: progress.viewport)
    }

    private var articleActions: some View {
        let favorite = library.isFavorite(model.seed.ref)
        return HStack {
            if let body = model.detail.value?.article {
                let count = body.blocks.filter { if case .image = $0.content { true } else { false } }.count
                Label("\(count) 张图片", systemImage: "photo.on.rectangle")
                if let first = model.units.first {
                    HStack(spacing: 0) {
                        Button { jumpToVideo(first, in: body) } label: {
                            Label("\(model.units.count) 段视频", systemImage: "play.rectangle.fill")
                                .fontWeight(.semibold)
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityHint("跳到第一段视频，不会自动播放")
                        if model.units.count > 1 {
                            Divider().frame(height: 16)
                            Menu {
                                ForEach(model.units) { unit in
                                    Button(unit.title) { jumpToVideo(unit, in: body) }
                                }
                            } label: {
                                Image(systemName: "chevron.down").font(.caption.bold())
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .accessibilityLabel("选择视频位置")
                        }
                    }
                    .buttonStyle(.plain)
                    .background(.white.opacity(0.12), in: Capsule())
                }
            }
            Spacer()
            SquareButton(label: favorite ? "已收藏" : "收藏", symbol: favorite ? "heart.fill" : "heart",
                         tint: favorite ? .pink : nil) { library.setFavorite(model.summary, !favorite) }
        }
        .font(.subheadline)
        .padding(.horizontal, 20)
    }

    private func jumpToVideo(_ unit: MediaUnit, in body: ArticleBody) {
        guard let block = body.blocks.first(where: {
            if case .video(let ref, _) = $0.content { return ref == unit.ref }
            return false
        }) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) {
            articleScroll.scrollTo(id: block.id, anchor: .center)
        }
    }

    private func playClip(_ unit: MediaUnit) {
        let clip = library.articleProgress(model.seed.ref).clips[unit.ref.id]
        let position = clip.map { PlaybackPosition.time(seconds: $0.seconds, duration: $0.duration) }
        playing = PlayingItem(launch: ReaderLaunch(media: model.summary, units: [unit], index: 0, position: position))
    }

    // MARK: Actions

    /// Where to resume, when the person has read or watched this work before.
    private var resume: (index: Int, entry: HistoryEntry)? {
        guard let entry = library.history(model.seed.ref) else { return nil }
        let index = model.units.firstIndex { $0.ref.id == entry.unitId } ?? entry.unitIndex
        return model.units.indices.contains(index) ? (index, entry) : nil
    }

    private var canDownload: Bool {
        isVideo ? model.source is any VideoProviding : model.source is any ComicProviding
    }

    private var actions: some View {
        let favorite = library.isFavorite(model.seed.ref)
        let saved = library.downloads(of: model.seed.ref).filter { $0.state == .completed }.count
        let resume = resume
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    if let resume { start(resume.index, position: resume.entry.position) } else { start(0) }
                } label: {
                    Label(primaryTitle(resume), systemImage: isVideo ? "play.fill" : "book.fill")
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .background(Color.primary, in: .rect(cornerRadius: 14, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(model.units.isEmpty)
                .opacity(model.units.isEmpty ? 0.5 : 1)
                SquareButton(label: favorite ? "已收藏" : "收藏", symbol: favorite ? "heart.fill" : "heart",
                             tint: favorite ? .pink : nil) { library.setFavorite(model.summary, !favorite) }
                if canDownload {
                    SquareButton(label: saved > 0 ? "已下载 \(saved)" : "下载",
                                 symbol: saved > 0 ? "arrow.down.circle.fill" : "arrow.down.to.line") { showingDownloads = true }
                        .disabled(model.units.isEmpty)
                }
            }
            if let resume {
                ResumeBar(fraction: progress(resume), note: resumeNote(resume))
            }
        }
        .padding(.horizontal, 20)
    }

    private func primaryTitle(_ resume: (index: Int, entry: HistoryEntry)?) -> String {
        let many = model.units.count > 1
        // Episode numbers, not titles: a title is often too long for the button.
        if isVideo {
            if let resume { return many ? "继续播放 · 第 \(resume.index + 1) 集" : "继续播放" }
            return many ? "播放第 1 集" : "播放"
        }
        if let resume { return many ? "继续阅读 · 第 \(resume.index + 1) 话" : "继续阅读" }
        return "开始阅读"
    }

    /// Video: how far into the episode. Comics: how far through the chapters.
    private func progress(_ resume: (index: Int, entry: HistoryEntry)) -> Double {
        if isVideo { return resume.entry.position.fraction }
        let count = max(1, model.units.count)
        return count > 1 ? Double(resume.index + 1) / Double(count) : resume.entry.position.fraction
    }

    private func resumeNote(_ resume: (index: Int, entry: HistoryEntry)) -> String {
        switch resume.entry.position {
        case .article: return "正文"
        case let .time(seconds, _):
            return "看到 \(clock(seconds))"
        case let .page(index, count):
            return model.units.count > 1 ? "第 \(resume.index + 1) 话 / 共 \(model.units.count) 话"
                                         : "第 \(index + 1) 页 / 共 \(count) 页"
        }
    }

    // MARK: Content

    @ViewBuilder private func content(_ detail: MediaDetail) -> some View {
        if let article = detail.article {
            ArticleContentView(sourceID: sourceID, article: article, units: detail.units, articleCover: model.summary.cover,
                               playerPresented: playing != nil, play: playClip)
        } else if detail.units.count > 1 {
            unitsSection(detail.units)
        }
        if let series = detail.series, isEpisodeList(detail) {
            SeriesList(series: series, current: model.seed.ref)
        }
        descriptionSection(detail)
        let facts = infoFacts(detail)
        if !isArticle && !facts.isEmpty {
            DetailSection(title: "信息") { InfoGrid(facts: facts).padding(.horizontal, 20) }
        }
        if !detail.creators.isEmpty {
            DetailSection(title: peopleTitle(detail.creators)) {
                PeopleRow(creators: detail.creators, source: sourceID)
            }
        }
        if !detail.tags.isEmpty {
            DetailSection(title: "标签") { tagsFlow(detail.tags).padding(.horizontal, 20) }
        }
        if !detail.otherVersions.isEmpty {
            seriesRail(MediaCollection(title: "", items: [model.summary] + detail.otherVersions), heading: "其他版本")
        }
        if let series = detail.series, !isEpisodeList(detail) {
            seriesRail(series, heading: detail.seriesList != nil ? "同系列作品" :
                (series.kind == "同前缀作品" ? "同前缀作品" : "系列"))
        }
        if model.source is any CommentsProviding {
            CommentsRow(count: detail.remote?.commentCount ?? Int(detail.stats.first { $0.label == "评论" }?.value ?? "")) {
                present(.comments(model.summary))
            }
            .padding(.horizontal, 20)
        }
        relatedRail(detail.related)
    }

    /// A short playlist of separate videos (月晕's series) reads best as a list near the top;
    /// a catalogue series with its own page (极光) stays a row of cards further down.
    private func isEpisodeList(_ detail: MediaDetail) -> Bool {
        guard let series = detail.series else { return false }
        return isVideo && detail.seriesList == nil && series.kind != "同前缀作品"
    }

    private func peopleTitle(_ creators: [Creator]) -> String {
        let roles = Set(creators.compactMap(\.role))
        return roles.count == 1 ? roles.first! : "制作人员"
    }

    private func infoFacts(_ detail: MediaDetail) -> [InfoFact] {
        var facts = detail.stats.map { stat in
            InfoFact(label: stat.label, value: Int(stat.value).map(formatNumber) ?? stat.value)
        }
        if let original = detail.originalTitle { facts.insert(InfoFact(label: "原名", value: original), at: 0) }
        if !isVideo, detail.units.count > 1 { facts.append(InfoFact(label: "章节", value: "\(detail.units.count) 话")) }
        if let variant = model.summary.badges.first(where: { $0.hasSuffix("p") && Int($0.dropLast()) != nil }) {
            facts.append(InfoFact(label: "清晰度", value: variant))
        }
        if let name = model.source?.descriptor.name { facts.append(InfoFact(label: "来源", value: name)) }
        return facts
    }

    @ViewBuilder private func descriptionSection(_ detail: MediaDetail) -> some View {
        if let description = detail.description, !description.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(description)
                    .font(.subheadline)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? nil : 3)
                    .textSelection(.enabled)
                if description.count > 60 {
                    Button(expanded ? "收起" : "展开") { withAnimation { expanded.toggle() } }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
    }

    private func tagsFlow(_ tags: [FrameCore.Tag]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(tags) { tag in
                if let route = tag.list.map({ Route.list(sourceID, $0) }) ?? tag.query.map({ Route.search(sourceID, $0) }) {
                    NavigationLink(value: route) { TagChip(title: tag.title) }
                        .buttonStyle(.plain)
                } else {
                    TagChip(title: tag.title)
                }
            }
        }
    }

    /// Twelve chapters or episodes around where the person is, with the full list a tap away.
    private func unitsSection(_ units: [MediaUnit]) -> some View {
        let current = resume?.index
        let first = max(0, min((current ?? 0) - 5, units.count - 12))
        let shown = Array(units.enumerated()).dropFirst(first).prefix(12)
        let downloaded = Set(library.downloads(of: model.seed.ref).filter { $0.state == .completed }.map(\.unit.ref))
        return DetailSection(title: isVideo ? "选集" : "章节") {
            Button { showingUnits = true } label: { TrailingLink(title: "全部 \(units.count) \(isVideo ? "集" : "话")") }
        } content: {
            // Episode titles are longer than chapter numbers, so video gets two columns.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: isVideo ? 2 : 4), spacing: 8) {
                ForEach(shown, id: \.element.id) { index, unit in
                    Button { start(index) } label: {
                        UnitChip(title: unit.title, current: index == current, downloaded: downloaded.contains(unit.ref))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func seriesRail(_ series: MediaCollection, heading: String) -> some View {
        DetailSection(title: heading) {
            if let list = model.detail.value?.seriesList, heading == "同系列作品" {
                NavigationLink(value: Route.list(sourceID, list)) { TrailingLink(title: "全部") }
            } else if heading != "其他版本" {
                Text("\(series.items.count) 部").font(.subheadline).foregroundStyle(.secondary)
            }
        } content: {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(series.items) { media in
                            let current = media.ref == model.seed.ref
                            NavigationLink(value: Route.detail(media)) {
                                MediaCard(media, shape: .landscape)
                                    .frame(width: 168)
                                    .overlay {
                                        if current {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(accent, lineWidth: 2)
                                                .aspectRatio(CoverShape.landscape.aspectRatio, contentMode: .fit)
                                                .frame(maxHeight: .infinity, alignment: .top)
                                        }
                                    }
                                    .overlay(alignment: .topLeading) {
                                        if current { CurrentBadge(title: heading == "其他版本" ? "当前" : "正在看").padding(6) }
                                    }
                            }
                            .buttonStyle(.plain)
                            .disabled(current)
                            .id(media.ref)
                        }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(model.seed.ref, anchor: .center) }
            }
        }
    }

    @ViewBuilder private func relatedRail(_ related: [MediaSummary]) -> some View {
        if !related.isEmpty {
            let shape = CoverShape.dominant(related)
            DetailSection(title: isVideo ? "相关影片" : "相关推荐") {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(related) { media in
                            if isArticle, let provider = model.source as? any RelatedCoverProviding {
                                RelatedArticleLink(media: media, provider: provider, railVisible: relatedVisible)
                            } else {
                                NavigationLink(value: Route.detail(media)) {
                                    MediaCard(media, shape: shape).frame(width: shape == .portrait ? 108 : 168)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollIndicators(.hidden)
            }
            .onScrollVisibilityChange(threshold: 0.05) { visible in
                if isArticle { relatedVisible = visible }
            }
        }
    }

    /// Comics open the reader; video opens the full screen player.
    private func start(_ index: Int, position: PlaybackPosition? = nil) {
        guard let launch = model.launch(at: index, position: position) else { return }
        if isVideo {
            playing = PlayingItem(launch: launch)
        } else {
            present(.reader(launch))
        }
    }

    private func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds)) : 0
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

struct PlayingItem: Identifiable {
    let id = UUID()
    let launch: ReaderLaunch
}

/// "12,345": counts in the info table keep every digit, unlike the short form in the caption.
private func formatNumber(_ value: Int) -> String {
    value >= 100_000 ? formatCount(value) : value.formatted(.number.grouping(.automatic))
}
