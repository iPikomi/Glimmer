import SwiftUI
import FrameCore
import FrameUI
import FrameImages
import FrameStorage

/// Comic reader: vertical strip or paged, with prefetch of the next pages.
public struct ReaderView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.imagePipeline) private var pipeline
    @Environment(\.dismiss) private var dismiss
    @State private var model: ReaderModel
    @State private var chrome = true
    @State private var showingChapters = false
    @State private var scrollTarget: Int?
    @State private var scrubbing: Double?

    private let onProgress: @MainActor (ReaderLaunch, PlaybackPosition) -> Void

    /// - Parameters:
    ///   - loadPages: pages of a unit; the app passes an offline-first resolver.
    ///   - onProgress: called when leaving a unit, to save the reading position.
    public init(launch: ReaderLaunch, loadPages: @escaping @MainActor (UnitRef) async throws -> ComicPages,
                onProgress: @escaping @MainActor (ReaderLaunch, PlaybackPosition) -> Void = { _, _ in }) {
        _model = State(initialValue: ReaderModel(launch: launch, loadPages: loadPages))
        self.onProgress = onProgress
    }

    static let maxPixel = 2600

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
        }
        .overlay(alignment: .top) { if chrome { topBar.transition(.move(edge: .top).combined(with: .opacity)) } }
        .overlay(alignment: .bottom) { if chrome { bottomBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(.easeInOut(duration: 0.22), value: chrome)
        .statusBarHidden(!chrome)
        .persistentSystemOverlays(chrome ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .task { await model.load() }
        .onChange(of: model.current) { _, page in prefetch(after: page) }
        .onDisappear { reportProgress() }
        .sheet(isPresented: $showingChapters) {
            UnitList(units: model.units, currentId: model.unit.ref.id) { index in
                showingChapters = false
                openUnit(index)
            }
            .preferredColorScheme(nil)
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if model.pages.isEmpty {
            if let error = model.error {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(error.localizedDescription).multilineTextAlignment(.center)
                    Button("重试") { Task { await model.load() } }.buttonStyle(.glass)
                }
                .foregroundStyle(.white)
                .padding(32)
            } else {
                ProgressView().tint(.white)
            }
        } else if settings.readMode == .paged {
            pagedReader
        } else {
            stripReader
        }
    }

    private var stripReader: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.pages) { page in
                    ReaderPageImage(page: page, aspect: model.aspects[page.index]) { aspect in
                        if model.aspects[page.index] != aspect { model.aspects[page.index] = aspect }
                    }
                    .id(page.index)
                }
                chapterEnd
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $scrollTarget, anchor: .top)
        .ignoresSafeArea()
        .onTapGesture { chrome.toggle() }
        .onChange(of: scrollTarget) { _, value in
            if let value, value != model.current, scrubbing == nil { model.current = value }
        }
        .onChange(of: model.pages) { jumpToStart() }
        .onAppear { jumpToStart() }
    }

    private var pagedReader: some View {
        TabView(selection: Binding(get: { model.current }, set: { model.current = $0 })) {
            ForEach(model.pages) { page in
                ZoomablePage(page: page).tag(page.index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(\.layoutDirection, settings.rightToLeft ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
        .onTapGesture { chrome.toggle() }
    }

    private var chapterEnd: some View {
        VStack(spacing: 14) {
            Text(model.hasNext ? "本话完" : "已经是最后一话").font(.subheadline).foregroundStyle(.secondary)
            if model.hasNext {
                Button("下一话", systemImage: "chevron.right") {
                    openUnit(model.unitIndex + 1)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.bottom, 80)
    }

    private func jumpToStart() {
        guard !model.pages.isEmpty, let page = model.pendingPage else { return }
        model.pendingPage = nil
        model.current = page
        DispatchQueue.main.async { scrollTarget = page }
    }

    private func prefetch(after page: Int) {
        guard let pipeline else { return }
        for index in (page + 1)...(page + 3) where model.pages.indices.contains(index) {
            let request = model.pages[index].request
            Task { await pipeline.prefetch(request, maxPixel: Self.maxPixel) }
        }
    }

    private func openUnit(_ index: Int) {
        reportProgress()
        Task { await model.open(unit: index) }
    }

    private func reportProgress() {
        guard !model.pages.isEmpty else { return }
        let launch = ReaderLaunch(media: model.media, units: model.units, index: model.unitIndex)
        onProgress(launch, model.position)
    }

    // MARK: Controls

    private var topBar: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.media.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if !model.unitTitle.isEmpty {
                        Text(model.unitTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .glassEffect(.regular, in: .capsule)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
        .foregroundStyle(.white)
    }

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    controlButton("backward.end.fill", enabled: model.hasPrevious) {
                        openUnit(model.unitIndex - 1)
                    }
                    pageSlider
                    controlButton("forward.end.fill", enabled: model.hasNext) {
                        openUnit(model.unitIndex + 1)
                    }
                }
                HStack(spacing: 10) {
                    if model.units.count > 1 {
                        pill("目录", "list.bullet") { showingChapters = true }
                    }
                    Menu {
                        Picker("阅读模式", selection: Binding(get: { settings.readMode }, set: { mode in
                            model.pendingPage = model.current
                            settings.readMode = mode
                        })) {
                            ForEach(ReadMode.allCases) { Text($0.title).tag($0) }
                        }
                        if settings.readMode == .paged {
                            Toggle("从右往左", isOn: Binding(get: { settings.rightToLeft }, set: { settings.rightToLeft = $0 }))
                        }
                    } label: {
                        Label(settings.readMode.title, systemImage: settings.readMode == .strip ? "rectangle.split.1x2" : "book.pages")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16).frame(height: 40)
                            .contentShape(.capsule)
                            .glassEffect(.regular.interactive(), in: .capsule)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .foregroundStyle(.white)
    }

    private var pageSlider: some View {
        let count = max(model.pages.count, 1)
        let shown = Int(scrubbing ?? Double(model.current)) + 1
        return HStack(spacing: 12) {
            Text("\(min(shown, count))/\(count)")
                .font(.footnote.monospacedDigit().weight(.medium))
                .frame(minWidth: 52)
            if count > 1 {
                Slider(value: Binding(get: { scrubbing ?? Double(model.current) }, set: { scrubbing = $0 }),
                       in: 0...Double(count - 1), step: 1) { editing in
                    if !editing, let target = scrubbing {
                        model.current = Int(target)
                        scrollTarget = Int(target)
                        scrubbing = nil
                    }
                }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .glassEffect(.regular, in: .capsule)
    }

    private func controlButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline).frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private func pill(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16).frame(height: 40)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// One strip page. Reserves a portrait slot until the real size is known, so the
/// layout does not jump more than once.
struct ReaderPageImage: View {
    let page: ReaderPage
    let aspect: CGFloat?
    let reportAspect: (CGFloat) -> Void

    var body: some View {
        Color.clear
            .aspectRatio(aspect ?? 0.7, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                RemoteImage(page.request, maxPixel: ReaderView.maxPixel, contentMode: .fit) { image in
                    if image.size.width > 0 { reportAspect(image.size.width / image.size.height) }
                }
                .overlay {
                    if aspect == nil {
                        Text("\(page.index + 1)").font(.title2.monospacedDigit()).foregroundStyle(.white.opacity(0.25))
                    }
                }
            }
    }
}

/// Paged mode page with pinch to zoom.
struct ZoomablePage: View {
    let page: ReaderPage
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        RemoteImage(page.request, maxPixel: ReaderView.maxPixel, contentMode: .fit)
            .background(Color.black)
            .scaleEffect(scale * pinch)
            .gesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in withAnimation(.spring) { scale = min(max(scale * value.magnification, 1), 4) } })
            .onTapGesture(count: 2) { withAnimation(.spring) { scale = scale > 1 ? 1 : 2.2 } }
    }
}

/// Chapter list shown over the reader.
struct UnitList: View {
    @Environment(\.accent) private var accent
    let units: [MediaUnit]
    let currentId: String
    let select: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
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
                .onAppear { proxy.scrollTo(currentId, anchor: .center) }
            }
            .navigationTitle("目录 · \(units.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
