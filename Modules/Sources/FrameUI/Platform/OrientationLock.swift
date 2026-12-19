import UIKit

/// Which orientations the app allows right now. The app delegate answers the system with
/// `mask`. A page shown by `orientedCover` picks its own orientations, and the screen turns
/// to them as part of the page coming up, and back upright just before it leaves.
@MainActor
public enum OrientationLock {
    /// Everything the app's Info.plist allows.
    public static let standard: UIInterfaceOrientationMask = .allButUpsideDown

    public private(set) static var mask: UIInterfaceOrientationMask = standard

    /// The page `orientedCover` shows, while it is on screen.
    static weak var cover: OrientedHostingController?

    private static var deviceObserver: (any NSObjectProtocol)?
    /// Runs while the screen may still be turning back upright.
    private static var settling: Task<Void, Never>?

    /// Turns the page shown by `orientedCover` to `orientations`, such as upright for a tall
    /// video. Does nothing when no such page is on screen.
    public static func turnCover(to orientations: UIInterfaceOrientationMask) {
        guard let cover else { return }
        cover.orientations = orientations
        cover.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    /// Lets the screen follow the device again.
    static func release() {
        stopWatchingDevice()
        guard mask != standard else { return }
        mask = standard
        refresh()
    }

    /// Holds the app upright, so the page under a cover that is leaving comes back in portrait.
    static func holdUpright() {
        stopWatchingDevice()
        mask = .portrait
    }

    /// Allows every orientation again without turning now, for a cover about to come up: its own
    /// orientations decide. Asking for a turn here would swing the page under it first.
    static func allowCover() {
        stopWatchingDevice()
        mask = standard
    }

    /// Keeps the app upright until the screen has turned back and the phone itself is held
    /// upright, then lets it follow the device again. Releasing any sooner cancels the turn
    /// back, or swings a phone still held sideways to landscape a moment after the player closed.
    static func releaseWhenUpright() {
        guard mask != standard, deviceObserver == nil else { return }
        // The device reports no orientation until notifications are on.
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        deviceObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { releaseIfUpright() }
        }
        settling = Task {
            // The turn back may still be running when the cover is gone.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            settling = nil
            releaseIfUpright()
        }
    }

    private static func releaseIfUpright() {
        guard settling == nil, UIDevice.current.orientation == .portrait,
              scene?.effectiveGeometry.interfaceOrientation == .portrait else { return }
        release()
    }

    private static func stopWatchingDevice() {
        settling?.cancel()
        settling = nil
        guard let observer = deviceObserver else { return }
        NotificationCenter.default.removeObserver(observer)
        deviceObserver = nil
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static func refresh() {
        guard let root = scene?.keyWindow?.rootViewController else { return }
        var controller: UIViewController? = root
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
    }
}
