import SwiftUI
import FrameCore
import FrameUI
import FrameSubtitles

/// The picture with subtitles and controls on top. The same view is used inline and in full screen.
struct PlayerStage: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    let fullScreen: Bool

    var body: some View {
        ZStack {
            PlayerSurface(player: model.player, chrome: chrome, fullScreen: fullScreen,
                          fill: fullScreen && chrome.fill,
                          onClose: fullScreen ? { chrome.setFullScreen(false) } : nil)
                .ignoresSafeArea()
            SubtitleOverlay(engine: model.subtitles,
                            bottomInset: chrome.controlsVisible ? (fullScreen ? 110 : 48) : 0)
                .ignoresSafeArea()
            PlayerControls(model: model, chrome: chrome, fullScreen: fullScreen)
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        // Only the player on screen can show the system's language pack prompt.
        .subtitleTranslationDownload(chrome.fullScreen == fullScreen ? model.subtitles : nil)
    }
}

/// Full screen: the stage over the whole screen, landscape for wide videos.
struct FullScreenPlayer: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @Environment(\.closeCover) private var closeCover

    var body: some View {
        PlayerStage(model: model, chrome: chrome, fullScreen: true)
            .statusBarHidden(!chrome.controlsVisible)
            .persistentSystemOverlays(chrome.controlsVisible ? .automatic : .hidden)
            .onChange(of: chrome.fullScreen) { _, on in
                if !on { closeCover?() }
            }
    }
}

struct PlayerControls: View {
    @Environment(\.accent) private var accent
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let model: PlayerModel
    let chrome: PlayerChrome
    let fullScreen: Bool

    private var visible: Bool { chrome.controlsVisible || model.error != nil }

    var body: some View {
        ZStack {
            shade
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, fullScreen ? 20 : 10)
            .padding(.vertical, fullScreen ? 8 : 6)
            .opacity(chrome.controlsVisible ? 1 : 0)
            .allowsHitTesting(chrome.controlsVisible)
            center
            hud
            if fullScreen && chrome.episodesShown { episodes }
        }
        .animation(.easeOut(duration: 0.2), value: chrome.controlsVisible)
        .animation(.easeOut(duration: 0.15), value: chrome.flash)
        .animation(.easeOut(duration: 0.2), value: chrome.episodesShown)
        .foregroundStyle(.white)
        .tint(.white)
        .onChange(of: model.isPlaying) { _, playing in
            if playing { chrome.scheduleHide() } else { chrome.showControls() }
        }
    }

    // MARK: Layers

    private var shade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: fullScreen ? 120 : 60)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                .frame(height: fullScreen ? 160 : 80)
        }
        .ignoresSafeArea()
        .opacity(chrome.controlsVisible ? 1 : 0)
        .allowsHitTesting(false)
    }

    /// Laid out like the system player: close and picture in picture in one glass capsule on
    /// the left, AirPlay on the right.
    private var topBar: some View {
        HStack(alignment: .top, spacing: 10) {
            GlassEffectContainer {
                HStack(spacing: 0) {
                    if fullScreen {
                        Button { chrome.setFullScreen(false) } label: { GlassIcon(symbol: "xmark") }
                            .accessibilityLabel("关闭")
                    }
                    if chrome.pipPossible {
                        Button { chrome.togglePictureInPicture() } label: { GlassIcon(symbol: "pip.enter") }
                            .accessibilityLabel("画中画")
                    }
                }
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .opacity(fullScreen || chrome.pipPossible ? 1 : 0)
            if model.subtitles.enabled, model.subtitles.needsAttention, let status = model.subtitles.statusText {
                Text(status)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.subtitles.isFailure ? .red : .white)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .glassEffect(.regular, in: .capsule)
            }
            Spacer(minLength: 0)
            RoutePicker()
                .frame(width: fullScreen ? 44 : 36, height: fullScreen ? 44 : 36)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("隔空播放")
        }
        .buttonStyle(.plain)
    }

    /// Title, then the timeline, then elapsed and remaining time, as in the system player. The
    /// player's own settings sit at the right of the title row.
    @ViewBuilder private var bottomBar: some View {
        if fullScreen {
            VStack(alignment: .leading, spacing: 10) {
                // Title and buttons side by side in landscape, stacked on an upright phone.
                Group {
                    if verticalSizeClass == .compact || horizontalSizeClass == .regular {
                        HStack(alignment: .bottom, spacing: 12) {
                            titleBlock
                            Spacer(minLength: 0)
                            settingsRow
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            titleBlock
                            settingsRow
                        }
                    }
                }
                .buttonStyle(.plain)
                progressRow
            }
        } else {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    subtitleMenu
                    settingsMenu
                    fullScreenButton
                }
                .buttonStyle(.plain)
                progressRow
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.launch.units.count > 1, let unit = model.unit {
                Text(unit.title).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Text(model.launch.media.title).font(.headline).lineLimit(1)
        }
        .layoutPriority(-1)
    }

    private var settingsRow: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if model.hasNext {
                    Button { model.select(model.index + 1) } label: { GlassIcon(symbol: "forward.end.fill", size: 40) }
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel("下一集")
                }
                if model.launch.units.count > 1 {
                    Button { chrome.episodesShown = true } label: { GlassIcon(symbol: "list.bullet", size: 40) }
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel("选集")
                }
                speedMenu { capsuleLabel(Self.rateLabel(model.rate)) }
                if model.variants.count > 1 {
                    qualityMenu { capsuleLabel(model.variant?.label ?? "清晰度") }
                }
                subtitleMenu
            }
            .fixedSize()
        }
    }

    private func capsuleLabel(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glassEffect(.regular.interactive(), in: .capsule)
    }

    @ViewBuilder private var center: some View {
        if let error = model.error {
            VStack(spacing: 10) {
                Text(SourceError.message(error)).font(.callout).multilineTextAlignment(.center)
                Button("重试") { model.load() }.buttonStyle(.glass)
            }
            .padding()
        } else if model.loading || model.opening || model.buffering {
            VStack(spacing: 10) {
                ProgressView().controlSize(.large)
                Text(statusText).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(.black.opacity(0.35), in: .rect(cornerRadius: 14, style: .continuous))
            .allowsHitTesting(false)
        } else if chrome.controlsVisible && chrome.scrubTime == nil {
            GlassEffectContainer(spacing: fullScreen ? 40 : 28) {
                HStack(spacing: fullScreen ? 40 : 28) {
                    Button { model.skip(by: -10); chrome.scheduleHide() } label: {
                        GlassIcon(symbol: "gobackward.10", size: fullScreen ? 56 : 44, font: fullScreen ? .title2 : .title3)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("后退 10 秒")
                    Button { chrome.togglePlay() } label: {
                        GlassIcon(symbol: model.isPlaying ? "pause.fill" : "play.fill", size: fullScreen ? 76 : 60,
                                  font: fullScreen ? .largeTitle : .title)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(model.isPlaying ? "暂停" : "播放")
                    Button { model.skip(by: 10); chrome.scheduleHide() } label: {
                        GlassIcon(symbol: "goforward.10", size: fullScreen ? 56 : 44, font: fullScreen ? .title2 : .title3)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("前进 10 秒")
                }
            }
            .buttonStyle(.plain)
            .transition(.opacity)
        }
        if let seconds = model.resumedFrom, model.error == nil, !model.loading, !model.opening {
            VStack {
                Spacer()
                HStack {
                    Text("已从 \(playerClock(seconds)) 继续播放")
                    Button("从头播放") { model.seek(to: 0) }.bold()
                }
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect()
                .padding(.bottom, fullScreen ? 100 : 48)
            }
        }
    }

    /// Notes in the middle: seeking target, long-press speed, double-tap feedback.
    @ViewBuilder private var hud: some View {
        Group {
            if let time = chrome.scrubTime {
                Text("\(playerClock(time)) / \(playerClock(model.duration))")
                    .font((fullScreen ? Font.title2 : .headline).monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.55), in: .capsule)
            } else if let boost = chrome.boostRate {
                Label("\(Self.rateLabel(boost)) 快进中", systemImage: "forward.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, fullScreen ? 24 : 12)
            } else if let flash = chrome.flash {
                Label(flash.text, systemImage: flash.symbol)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, fullScreen ? 24 : 12)
                    .id(flash.id)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }

    private var episodes: some View {
        HStack(spacing: 0) {
            Color.black.opacity(0.01)
                .contentShape(.rect)
                .onTapGesture { chrome.episodesShown = false }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        Text("选集").font(.headline).padding(.bottom, 4)
                        ForEach(Array(model.launch.units.enumerated()), id: \.element.id) { index, unit in
                            Button {
                                model.select(index)
                                chrome.episodesShown = false
                            } label: {
                                Text(unit.title)
                                    .font(.subheadline)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 10).padding(.horizontal, 12)
                                    .background(index == model.index ? accent.opacity(0.35) : Color.white.opacity(0.08),
                                                in: .rect(cornerRadius: 10))
                                    .foregroundStyle(index == model.index ? accent : .white)
                            }
                            .buttonStyle(.plain)
                            .id(index)
                        }
                    }
                    .padding(16)
                }
                .onAppear { proxy.scrollTo(model.index, anchor: .center) }
            }
            .frame(width: 300)
            .background(.ultraThinMaterial)
        }
        .transition(.move(edge: .trailing))
    }

    // MARK: Pieces

    /// A thin white timeline with elapsed time under its left end and time left under its right.
    private var progressRow: some View {
        let shown = chrome.scrubTime ?? model.position
        return VStack(spacing: 0) {
            Scrubber(position: shown, duration: model.duration,
                     loaded: model.loadedUntil, scrubbing: chrome.scrubTime != nil, accent: .white,
                     onChange: { chrome.scrub(to: $0) }, onEnd: { chrome.endScrub(commit: true) },
                     onStep: { model.skip(by: $0) })
            HStack {
                Text(playerClock(shown))
                Spacer()
                Text(model.duration > 0 ? "-" + playerClock(max(0, model.duration - shown)) : "--:--")
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(0.75))
        }
    }

    private var fullScreenButton: some View {
        Button { chrome.setFullScreen(!fullScreen) } label: {
            GlassIcon(symbol: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", size: 36)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(fullScreen ? "退出全屏" : "全屏")
    }

    private var subtitleMenu: some View {
        SubtitleMenu(engine: model.subtitles) {
            GlassIcon(symbol: model.subtitles.enabled ? "captions.bubble.fill" : "captions.bubble",
                      size: fullScreen ? 40 : 36)
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    /// Inline: speed and quality in one menu.
    private var settingsMenu: some View {
        Menu {
            speedPicker.pickerStyle(.menu)
            if model.variants.count > 1 { qualityPicker.pickerStyle(.menu) }
        } label: {
            GlassIcon(symbol: "gearshape.fill", size: 36)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel("播放设置")
    }

    private func speedMenu<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Menu { speedPicker.pickerStyle(.inline) } label: { label() }.accessibilityLabel("倍速")
    }

    private func qualityMenu<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Menu { qualityPicker.pickerStyle(.inline) } label: { label() }.accessibilityLabel("清晰度")
    }

    private var speedPicker: some View {
        Picker("倍速", systemImage: "gauge.with.dots.needle.67percent", selection: Binding {
            model.rate
        } set: { model.setRate($0) }) {
            ForEach(PlayerModel.rates.reversed(), id: \.self) { Text(Self.rateLabel($0)).tag($0) }
        }
    }

    private var qualityPicker: some View {
        Picker("清晰度", systemImage: "sparkles.tv", selection: Binding {
            model.variant?.id
        } set: { id in
            if let chosen = model.variants.first(where: { $0.id == id }) { model.switchTo(chosen) }
        }) {
            ForEach(model.variants) { Text($0.label).tag(Optional($0.id)) }
        }
    }

    private var statusText: String {
        if model.loading { return "正在获取播放地址…" }
        let ahead = model.bufferedAhead >= 1 ? "（已缓冲 \(Int(model.bufferedAhead)) 秒）" : ""
        return (model.opening ? "正在加载视频…" : "正在缓冲…") + ahead
    }

    static func rateLabel(_ rate: Float) -> String {
        rate == rate.rounded() ? String(format: "%.1f×", rate) : String(format: "%g×", rate)
    }
}

/// An SF Symbol in a round hit area the size of the system player's buttons. The glass goes on
/// the button, so a row of them can merge in a container.
struct GlassIcon: View {
    let symbol: String
    var size: CGFloat = 44
    var font: Font = .body

    var body: some View {
        Image(systemName: symbol)
            .font(font.weight(.semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size)
            .contentShape(.circle)
    }
}

/// The progress bar: played, buffered and the rest, with a thumb that grows while dragged.
struct Scrubber: View {
    let position: Double
    let duration: Double
    let loaded: Double
    let scrubbing: Bool
    let accent: Color
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (Double) -> Void

    /// The time being dragged to, and where the finger was last, once a drag has started.
    @State private var dragTime: Double?
    @State private var lastX: CGFloat = 0

    /// A drag moves the time relative to where it started, at half the bar's speed, and slower
    /// still as the finger moves away from the bar, as in the system player. Only a tap jumps
    /// straight to the place tapped.
    private func rate(forVerticalDistance distance: CGFloat) -> Double {
        switch abs(distance) {
        case ..<50: 0.5
        case ..<120: 0.25
        default: 0.1
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let played = duration > 0 ? min(1, max(0, position / duration)) : 0
            let buffered = duration > 0 ? min(1, max(0, loaded / duration)) : 0
            let track: CGFloat = scrubbing ? 7 : 4
            let thumb: CGFloat = scrubbing ? 18 : 12
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white.opacity(0.4)).frame(width: width * buffered)
                Capsule().fill(accent).frame(width: width * played)
            }
            .frame(height: track)
            .overlay(alignment: .leading) {
                Circle().fill(.white)
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.3), radius: 2)
                    .offset(x: width * played - thumb / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard width > 0, duration > 0 else { return }
                        if dragTime == nil {
                            // Still a tap until the finger has really moved.
                            guard abs(value.translation.width) > 6 || abs(value.translation.height) > 6 else { return }
                            dragTime = position
                            lastX = value.location.x
                        }
                        let delta = Double(value.location.x - lastX) / Double(width) * duration
                            * rate(forVerticalDistance: value.translation.height)
                        lastX = value.location.x
                        let time = min(duration, max(0, (dragTime ?? position) + delta))
                        dragTime = time
                        onChange(time)
                    }
                    .onEnded { value in
                        defer { dragTime = nil }
                        guard width > 0, duration > 0 else { return }
                        if dragTime == nil {
                            onChange(min(1, max(0, value.location.x / width)) * duration)
                        }
                        onEnd()
                    }
            )
            .animation(.easeOut(duration: 0.15), value: scrubbing)
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(playerClock(position)) / \(playerClock(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(10)
            case .decrement: onStep(-10)
            @unknown default: break
            }
        }
    }
}
