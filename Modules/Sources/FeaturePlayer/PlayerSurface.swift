import SwiftUI
import AVKit
import UIKit

/// The picture, drawn by an `AVPlayerLayer`, plus the gestures on it: tap, double tap,
/// long press, horizontal drag to seek, pinch and (full screen) drag down to close.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let chrome: PlayerChrome
    let fullScreen: Bool
    let fill: Bool
    var onClose: (() -> Void)?

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        configure(view)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        let gravity: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
        configure(view)
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) {
        view.onWindowChange(false)
    }

    private func configure(_ view: PlayerLayerView) {
        let chrome = chrome
        let fullScreen = fullScreen
        view.onTap = { chrome.tap() }
        view.onDoubleTap = { chrome.doubleTap(at: $0) }
        view.onLongPress = { chrome.longPress($0) }
        view.onScrub = { chrome.scrubPicture($0) }
        view.onPinch = fullScreen ? { chrome.pinch(zoomIn: $0) } : nil
        view.onSwipeDown = onClose
        view.onWindowChange = { [weak view] inWindow in
            guard let layer = view?.playerLayer else { return }
            if inWindow {
                chrome.attach(layer, fullScreen: fullScreen)
            } else {
                chrome.detach(layer)
            }
        }
        if view.window != nil { view.onWindowChange(true) }
    }
}

final class PlayerLayerView: UIView, UIGestureRecognizerDelegate {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    var onTap: () -> Void = {}
    var onDoubleTap: (CGFloat) -> Void = { _ in }
    var onLongPress: (Bool) -> Void = { _ in }
    var onScrub: (ScrubPhase) -> Void = { _ in }
    var onPinch: ((Bool) -> Void)?
    var onSwipeDown: (() -> Void)?
    var onWindowChange: (Bool) -> Void = { _ in }

    private enum Axis { case horizontal, down }
    private var axis: Axis?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        single.require(toFail: double)
        let long = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        long.minimumPressDuration = 0.4
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        for recognizer in [double, single, long, pan, pinch] { addGestureRecognizer(recognizer) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange(window != nil)
    }

    @objc private func tapped() { onTap() }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        guard bounds.width > 0 else { return }
        onDoubleTap(recognizer.location(in: self).x / bounds.width)
    }

    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began: onLongPress(true)
        case .ended, .cancelled, .failed: onLongPress(false)
        default: break
        }
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        switch recognizer.state {
        case .began:
            let velocity = recognizer.velocity(in: self)
            axis = abs(velocity.x) >= abs(velocity.y) ? .horizontal : .down
            if axis == .horizontal { onScrub(.began) }
        case .changed:
            if axis == .horizontal, bounds.width > 0 { onScrub(.changed(translation.x / bounds.width)) }
        case .ended:
            if axis == .horizontal { onScrub(.ended) }
            if axis == .down, translation.y > 80 { onSwipeDown?() }
            axis = nil
        case .cancelled, .failed:
            if axis == .horizontal { onScrub(.cancelled) }
            axis = nil
        default: break
        }
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        if recognizer.scale > 1.15 { onPinch?(true) }
        if recognizer.scale < 0.87 { onPinch?(false) }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer is UIPinchGestureRecognizer { return onPinch != nil }
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: self)
        // Vertical drags belong to the page's scroll view, except dragging down to close full screen.
        if abs(velocity.x) > abs(velocity.y) { return true }
        return onSwipeDown != nil && velocity.y > 0
    }
}

/// The system AirPlay button.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
