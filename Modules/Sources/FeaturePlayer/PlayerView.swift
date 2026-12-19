import SwiftUI
import FrameCore
import FrameUI
import FrameSubtitles

/// The player on its own, over the whole screen, as a detail page's play button opens it.
/// It plays at once, turns landscape for wide videos, and closes when full screen is left
/// (close button, swipe down, or picture in picture).
public struct PlayerScreen: View {
    private let makeModel: @MainActor () -> PlayerModel
    @State private var model: PlayerModel?
    @State private var chrome: PlayerChrome?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeCover) private var closeCover

    public init(launch: ReaderLaunch, loadStreams: @escaping @MainActor (UnitRef) async throws -> VideoStreams,
                onProgress: @escaping @MainActor (ReaderLaunch, PlaybackPosition) -> Void = { _, _ in }) {
        makeModel = { PlayerModel(launch: launch, autoplay: true, loadStreams: loadStreams, onProgress: onProgress) }
    }

    public var body: some View {
        if let model, let chrome {
            FullScreenPlayer(model: model, chrome: chrome)
                .onAppear {
                    chrome.pageVisible = true
                    model.start()
                }
                .onDisappear {
                    chrome.pageVisible = false
                    model.pageDisappeared()
                }
                .onChange(of: model.subtitles.videoAspect) { chrome.reorient() }
                // Asked again once the cover has finished coming up: a request made while the
                // page is still being presented can be dropped.
                .task {
                    try? await Task.sleep(for: .milliseconds(500))
                    chrome.reorient()
                }
        } else {
            Color.black.ignoresSafeArea()
                .onAppear {
                    let made = makeModel()
                    let madeChrome = PlayerChrome(model: made)
                    madeChrome.setFullScreen(true)
                    madeChrome.onExit = { [closeCover, dismiss] in
                        if let closeCover { closeCover() } else { dismiss() }
                    }
                    model = made
                    chrome = madeChrome
                }
        }
    }
}

/// Video page: the player on top, then the title and episodes. Speed, quality, subtitles,
/// picture in picture and full screen are in the player's own controls.
public struct PlayerView: View {
    private let inline: Bool
    private let makeModel: @MainActor () -> PlayerModel
    @State private var model: PlayerModel?
    @State private var chrome: PlayerChrome?

    /// - Parameters:
    ///   - loadStreams: streams of an episode; the app passes an offline-first resolver.
    ///   - onProgress: called every few seconds and when leaving an episode.
    public init(launch: ReaderLaunch, inline: Bool = false, loadStreams: @escaping @MainActor (UnitRef) async throws -> VideoStreams,
                onProgress: @escaping @MainActor (ReaderLaunch, PlaybackPosition) -> Void = { _, _ in }) {
        self.inline = inline
        makeModel = { PlayerModel(launch: launch, autoplay: !inline, loadStreams: loadStreams, onProgress: onProgress) }
    }

    public var body: some View {
        // Construct AVPlayer once, even when writing history invalidates the detail view.
        if let model, let chrome {
            PlayerContent(model: model, chrome: chrome, inline: inline)
                .onAppear {
                    chrome.pageVisible = true
                    model.start()
                }
                .onDisappear {
                    chrome.pageVisible = chrome.fullScreen
                    model.pageDisappeared()
                }
        } else {
            Color.black.aspectRatio(16 / 9, contentMode: .fit)
                .onAppear {
                    let made = makeModel()
                    model = made
                    chrome = PlayerChrome(model: made)
                }
        }
    }
}

private struct PlayerContent: View {
    @Environment(\.accent) private var accent
    let model: PlayerModel
    let chrome: PlayerChrome
    let inline: Bool

    public var body: some View {
        if inline {
            VStack(alignment: .leading, spacing: 12) {
                surface
                if model.launch.units.count > 1 { episodes.padding(.horizontal, 20) }
            }
        } else {
            VStack(spacing: 0) {
                surface
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        if model.launch.units.count > 1 { episodes }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
            .navigationTitle(model.unit?.title ?? model.launch.media.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
        }
    }

    private var fullScreenBinding: Binding<Bool> {
        Binding { chrome.fullScreen } set: { chrome.setFullScreen($0) }
    }

    @ViewBuilder private var surface: some View {
        if !model.playRequested {
            Button { model.requestPlay() } label: {
                CoverImage(model.launch.media, maxPixel: 960, radius: 0, shape: .landscape)
                    .overlay { Color.black.opacity(0.2) }
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.title)
                            .foregroundStyle(.white)
                            .frame(width: 60, height: 60)
                            .background(.black.opacity(0.6), in: .circle)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let seconds = model.resumedFrom {
                            Text("继续播放 · \(Self.clock(seconds))")
                                .font(.caption.bold()).foregroundStyle(.white)
                                .padding(6).background(.black.opacity(0.7), in: .capsule).padding(8)
                        }
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放视频")
        } else {
            PlayerStage(model: model, chrome: chrome, fullScreen: false)
                .aspectRatio(16 / 9, contentMode: .fit)
                .orientedCover(isPresented: fullScreenBinding, orientations: chrome.coverOrientations) {
                    FullScreenPlayer(model: model, chrome: chrome)
                }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.launch.media.title).font(.headline)
            HStack(spacing: 8) {
                if let unit = model.unit { Text(unit.title) }
                if let variant = model.variant { Text(variant.label).padding(.horizontal, 6).background(.quaternary, in: .capsule) }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("选集").font(.subheadline.bold())
                Spacer()
                if model.hasNext {
                    Button("下一集", systemImage: "forward.end.fill") { model.select(model.index + 1) }.font(.subheadline)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(Array(model.launch.units.enumerated()), id: \.element.id) { index, unit in
                    Button { model.select(index) } label: {
                        Text(unit.title)
                            .font(.subheadline)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)
                            .background(index == model.index ? accent.opacity(0.25) : Color.secondary.opacity(0.12),
                                        in: .rect(cornerRadius: 10))
                            .foregroundStyle(index == model.index ? accent : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    static func clock(_ seconds: Double) -> String { playerClock(seconds) }
}

/// "1:05" or "1:02:03".
func playerClock(_ seconds: Double) -> String {
    let total = seconds.isFinite ? max(0, Int(seconds)) : 0
    let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
