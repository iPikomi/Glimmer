import SwiftUI
import AVKit
import UIKit
import FrameUI

/// What the player's controls show and do, shared by the inline player and full screen:
/// controls that hide themselves, gestures, full screen and picture in picture.
@MainActor @Observable
final class PlayerChrome: NSObject {
    /// A short note in the middle of the picture, such as "+10 秒".
    struct Flash: Equatable {
        let symbol: String
        let text: String
        let id = UUID()
    }

    let model: PlayerModel
    private(set) var fullScreen = false
    private(set) var controlsVisible = true
    private(set) var pipPossible = false
    private(set) var pipActive = false
    /// Where the playhead will go while the progress bar or the picture is being dragged.
    private(set) var scrubTime: Double?
    /// The speed a long press is playing at.
    private(set) var boostRate: Float?
    private(set) var flash: Flash?
    /// Full screen fills the screen instead of fitting the picture (pinch to switch).
    private(set) var fill = false
    var episodesShown = false {
        didSet { episodesShown ? cancelHide() : scheduleHide() }
    }
    /// The page holding the inline player is on screen.
    @ObservationIgnored var pageVisible = true
    /// Set when the player is its own full screen page with no inline player behind it:
    /// leaving full screen closes that page.
    @ObservationIgnored var onExit: (() -> Void)?

    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var pipObservation: NSKeyValueObservation?
    @ObservationIgnored private weak var inlineLayer: AVPlayerLayer?
    @ObservationIgnored private weak var fullLayer: AVPlayerLayer?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var scrubStart: Double = 0

    /// Keeps picture in picture going after its page was closed.
    private static var floating: PlayerChrome?

    init(model: PlayerModel) {
        self.model = model
    }

    // MARK: Controls

    func showControls() {
        controlsVisible = true
        scheduleHide()
    }

    func toggleControls() {
        if controlsVisible {
            cancelHide()
            controlsVisible = false
        } else {
            showControls()
        }
    }

    /// Hides the controls after a few quiet seconds, only while the video plays.
    func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self, model.isPlaying, scrubTime == nil, !episodesShown else { return }
            controlsVisible = false
        }
    }

    private func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    func show(_ symbol: String, _ text: String) {
        flash = Flash(symbol: symbol, text: text)
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.flash = nil
        }
    }

    // MARK: Gestures

    func tap() {
        guard model.playRequested else { return model.requestPlay() }
        toggleControls()
    }

    /// Double tap: the left third goes back 10 seconds, the right third forward, the middle plays or pauses.
    func doubleTap(at fraction: CGFloat) {
        guard model.playRequested else { return model.requestPlay() }
        if fraction < 0.35 {
            model.skip(by: -10)
            show("gobackward.10", "后退 10 秒")
        } else if fraction > 0.65 {
            model.skip(by: 10)
            show("goforward.10", "前进 10 秒")
        } else {
            togglePlay()
        }
    }

    func togglePlay() {
        let wasPlaying = model.isPlaying
        model.togglePlay()
        if model.playRequested { show(wasPlaying ? "pause.fill" : "play.fill", wasPlaying ? "暂停" : "播放") }
        if wasPlaying { cancelHide() } else { scheduleHide() }
    }

    func longPress(_ began: Bool) {
        if began {
            boostRate = model.boost(true)
        } else if boostRate != nil {
            model.boost(false)
            boostRate = nil
        }
    }

    /// Dragging across the picture: the full width moves up to five minutes.
    func scrubPicture(_ phase: ScrubPhase) {
        guard model.playRequested, model.duration > 0 else { return }
        switch phase {
        case .began:
            scrubStart = model.position
            beginScrub()
            scrubTime = model.position
        case let .changed(fraction):
            let span = min(model.duration, 300)
            scrubTime = min(max(0, scrubStart + Double(fraction) * span), model.duration)
        case .ended:
            endScrub(commit: true)
        case .cancelled:
            endScrub(commit: false)
        }
    }

    /// Dragging the progress bar to a time.
    func scrub(to seconds: Double) {
        guard model.playRequested, model.duration > 0 else { return }
        if scrubTime == nil { beginScrub() }
        scrubTime = min(max(0, seconds), model.duration)
    }

    func endScrub(commit: Bool) {
        if commit, let scrubTime { model.seek(to: scrubTime) }
        scrubTime = nil
        scheduleHide()
    }

    private func beginScrub() {
        controlsVisible = true
        cancelHide()
    }

    func pinch(zoomIn: Bool) {
        guard fullScreen, fill != zoomIn else { return }
        fill = zoomIn
        show(zoomIn ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
             zoomIn ? "铺满屏幕" : "完整画面")
    }

    // MARK: Full screen

    func setFullScreen(_ on: Bool) {
        guard on != fullScreen else { return }
        fullScreen = on
        if !on {
            fill = false
            episodesShown = false
        }
        report()
        reorient()
        showControls()
        if !on, let onExit {
            self.onExit = nil
            onExit()
        }
    }

    /// Landscape for wide videos; a portrait video stays upright. Called again once the video's
    /// real shape is known.
    /// Leaving full screen turns the screen back upright as the cover closes.
    func reorient() {
        guard fullScreen, UIDevice.current.userInterfaceIdiom == .phone else { return }
        OrientationLock.turnCover(to: coverOrientations)
    }

    /// The orientations full screen asks for, from the video's shape as far as it is known.
    var coverOrientations: UIInterfaceOrientationMask {
        model.subtitles.videoAspect >= 1 ? .landscape : .portrait
    }


    private func report() {
        model.presentationDetached = fullScreen || pipActive
    }

    // MARK: Picture in picture

    /// A player layer came on screen. Picture in picture follows the full screen layer while it shows.
    func attach(_ layer: AVPlayerLayer, fullScreen: Bool) {
        if fullScreen { fullLayer = layer } else { inlineLayer = layer }
        updatePictureInPicture()
    }

    func detach(_ layer: AVPlayerLayer) {
        if fullLayer === layer { fullLayer = nil }
        if inlineLayer === layer { inlineLayer = nil }
        updatePictureInPicture()
    }

    private func updatePictureInPicture() {
        guard !pipActive, AVPictureInPictureController.isPictureInPictureSupported(),
              let layer = fullLayer ?? inlineLayer, pip?.playerLayer !== layer,
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
        pipObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshPossible() }
        }
    }

    private func refreshPossible() {
        let possible = pip?.isPictureInPicturePossible ?? false
        if pipPossible != possible { pipPossible = possible }
    }

    func togglePictureInPicture() {
        guard let pip else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
    }
}

enum ScrubPhase {
    case began
    /// Horizontal distance dragged, as a fraction of the picture's width.
    case changed(CGFloat)
    case ended
    case cancelled
}

extension PlayerChrome: @MainActor AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        pipActive = true
        Self.floating = self
        report()
        if fullScreen { setFullScreen(false) }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        pipActive = false
        report()
        Self.floating = nil
        // The page was closed while the video floated: stop it now.
        if !pageVisible { model.stop() }
        updatePictureInPicture()
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(pageVisible)
    }
}
