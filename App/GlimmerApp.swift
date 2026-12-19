import SwiftUI
import FrameCore
import FrameUI
import FrameStorage

@main
struct GlimmerApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var settings = AppSettings()
    @State private var environment = AppEnvironment()

    private var accent: Color { AccentTheme(stored: settings.accentTheme).color }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(environment)
                .preferredColorScheme(settings.theme.scheme)
                .tint(accent)
                .environment(\.accent, accent)
                .onChange(of: settings.privacyShield, initial: true) { _, on in PrivacyShield.shared.isEnabled = on }
                .onChange(of: settings.accentTheme, initial: true) { PrivacyShield.shared.accent = accent }
                .task { await MosaicVeil.prewarm() }
        }
    }
}

extension AppTheme {
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Lets the full screen player hold the screen in one orientation.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
