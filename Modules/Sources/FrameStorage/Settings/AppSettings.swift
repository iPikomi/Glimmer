import Foundation
import Observation

public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
    public var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

public enum ReadMode: String, CaseIterable, Identifiable, Sendable {
    case strip, paged
    public var id: String { rawValue }
    public var title: String { self == .strip ? "条漫" : "翻页" }
}

/// Local preferences, kept in UserDefaults.
@MainActor @Observable
public final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    public var theme: AppTheme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    /// Raw value of FrameUI's `AccentTheme`.
    public var accentTheme: String { didSet { defaults.set(accentTheme, forKey: "accentTheme") } }
    /// Id of the built-in animated avatar shown on 我的.
    public var avatar: String { didSet { defaults.set(avatar, forKey: "avatar") } }
    public var nickname: String { didSet { defaults.set(nickname, forKey: "nickname") } }
    public var hideCovers: Bool { didSet { defaults.set(hideCovers, forKey: "hideCovers") } }
    /// Covers the screen while the app is in the app switcher or not active. On unless turned off.
    public var privacyShield: Bool { didSet { defaults.set(privacyShield, forKey: "privacyShield") } }
    public var readMode: ReadMode { didSet { defaults.set(readMode.rawValue, forKey: "readMode") } }
    public var rightToLeft: Bool { didSet { defaults.set(rightToLeft, forKey: "rightToLeft") } }
    public var searchHistory: [String] { didSet { defaults.set(searchHistory, forKey: "searchHistory") } }
    /// Shows the built-in sample source (test videos and a generated comic) in browse and search.
    public var showSampleSource: Bool { didSet { defaults.set(showSampleSource, forKey: "showSampleSource") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AppTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        accentTheme = defaults.string(forKey: "accentTheme") ?? ""
        avatar = defaults.string(forKey: "avatar") ?? ""
        nickname = defaults.string(forKey: "nickname") ?? ""
        hideCovers = defaults.bool(forKey: "hideCovers")
        privacyShield = defaults.object(forKey: "privacyShield") as? Bool ?? true
        readMode = ReadMode(rawValue: defaults.string(forKey: "readMode") ?? "") ?? .strip
        rightToLeft = defaults.bool(forKey: "rightToLeft")
        searchHistory = defaults.stringArray(forKey: "searchHistory") ?? []
        showSampleSource = defaults.bool(forKey: "showSampleSource")
    }

    public func remember(_ keyword: String) {
        let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        searchHistory.removeAll { $0 == word }
        searchHistory.insert(word, at: 0)
        if searchHistory.count > 20 { searchHistory.removeLast(searchHistory.count - 20) }
    }
}
