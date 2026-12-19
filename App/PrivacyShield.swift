import SwiftUI
import UIKit
import FrameUI

/// Puts `PrivacyShieldView` over everything, including the full-screen reader and player, as
/// soon as the app stops being active: swiping up to the app switcher, pulling down Control
/// Centre or leaving the app. The system takes its app switcher snapshot after this, so the
/// snapshot shows the shield too. The shield fades out when the app is active again.
///
/// It lives in its own window above the app's, because a SwiftUI overlay would sit under
/// anything presented full screen.
@MainActor
final class PrivacyShield {
    static let shared = PrivacyShield()

    var isEnabled = false {
        didSet { if !isEnabled { windows.values.forEach { $0.isHidden = true } } }
    }

    private var windows: [ObjectIdentifier: UIWindow] = [:]
    /// Bumped on every show, so a fade that finishes late does not hide a newer shield.
    private var generation = 0

    private init() {
        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { note in
            let scene = note.object as? UIWindowScene
            MainActor.assumeIsolated { PrivacyShield.shared.show(in: scene) }
        }
        _ = center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { note in
            let scene = note.object as? UIWindowScene
            MainActor.assumeIsolated { PrivacyShield.shared.hide(in: scene) }
        }
        _ = center.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: .main) { note in
            let scene = note.object as? UIWindowScene
            MainActor.assumeIsolated {
                guard let scene else { return }
                PrivacyShield.shared.windows[ObjectIdentifier(scene)] = nil
            }
        }
    }

    private func show(in scene: UIWindowScene?) {
        guard isEnabled, let scene else { return }
        generation += 1
        let window = windows[ObjectIdentifier(scene)] ?? makeWindow(scene)
        window.layer.removeAllAnimations()
        window.alpha = 1
        window.isHidden = false
        window.layoutIfNeeded()
    }

    private func hide(in scene: UIWindowScene?) {
        guard let scene, let window = windows[ObjectIdentifier(scene)], !window.isHidden else { return }
        let shown = generation
        UIView.animate(withDuration: 0.28, delay: 0.05, options: [.curveEaseOut, .beginFromCurrentState]) {
            window.alpha = 0
        } completion: { _ in
            guard shown == self.generation else { return }
            window.isHidden = true
            window.alpha = 1
        }
    }

    private func makeWindow(_ scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .black
        window.overrideUserInterfaceStyle = .dark
        let host = UIHostingController(rootView: ShieldRoot(accent: accent))
        host.view.backgroundColor = .black
        window.rootViewController = host
        windows[ObjectIdentifier(scene)] = window
        return window
    }

    /// The shield is drawn in the theme colour.
    var accent: Color = AccentTheme.glimmer.color {
        didSet {
            for window in windows.values {
                (window.rootViewController as? UIHostingController<ShieldRoot>)?.rootView = ShieldRoot(accent: accent)
            }
        }
    }
}

private struct ShieldRoot: View {
    let accent: Color
    var body: some View {
        PrivacyShieldView().environment(\.accent, accent)
    }
}
