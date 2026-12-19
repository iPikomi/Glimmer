import Foundation

/// The spoken language of a video. Chinese needs no translation.
/// `auto` is a setting only: the engine detects one of the others for each video.
public enum SpokenLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto = "auto"
    case japanese = "ja-JP"
    case english = "en-US"
    case korean = "ko-KR"
    case chinese = "zh-CN"

    public var id: String { rawValue }
    public var locale: Locale { Locale(identifier: rawValue) }
    public var language: Locale.Language { Locale.Language(identifier: rawValue) }
    public var needsTranslation: Bool { self != .chinese }

    /// The languages a video can be detected as, most likely first.
    public static let detectable: [SpokenLanguage] = [.japanese, .english, .korean, .chinese]

    public var label: String {
        switch self {
        case .auto: "自动识别"
        case .japanese: "日语"
        case .english: "英语"
        case .korean: "韩语"
        case .chinese: "中文"
        }
    }
}

/// What the subtitle line shows, like the bilingual modes of web page translators.
public enum SubtitleDisplay: String, CaseIterable, Codable, Sendable, Identifiable {
    case bilingual, translation, original

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .bilingual: "双语"
        case .translation: "仅中文"
        case .original: "仅原文"
        }
    }
}

public enum SubtitleSize: String, CaseIterable, Codable, Sendable, Identifiable {
    case small, medium, large

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .small: "小"
        case .medium: "中"
        case .large: "大"
        }
    }

    /// Font size as a share of the video's width, so full screen scales up.
    public var widthRatio: Double {
        switch self {
        case .small: 0.028
        case .medium: 0.034
        case .large: 0.042
        }
    }
}

/// Subtitle preferences remembered on this device.
public struct SubtitlePreferences: Sendable, Equatable {
    public var language: SpokenLanguage
    public var display: SubtitleDisplay
    public var size: SubtitleSize
    public var service: TranslationService

    static let prefix = "subtitles."
    // "spokenLanguage" replaced "language" when automatic detection became the default.

    public init(language: SpokenLanguage = .auto, display: SubtitleDisplay = .bilingual,
                size: SubtitleSize = .medium, service: TranslationService = .system) {
        self.language = language
        self.display = display
        self.size = size
        self.service = service
    }

    public static func load(_ defaults: UserDefaults = .standard) -> SubtitlePreferences {
        SubtitlePreferences(
            language: defaults.string(forKey: prefix + "spokenLanguage").flatMap(SpokenLanguage.init) ?? .auto,
            display: defaults.string(forKey: prefix + "display").flatMap(SubtitleDisplay.init) ?? .bilingual,
            size: defaults.string(forKey: prefix + "size").flatMap(SubtitleSize.init) ?? .medium,
            service: defaults.string(forKey: prefix + "service").flatMap(TranslationService.init) ?? .system)
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: Self.prefix + "spokenLanguage")
        defaults.set(display.rawValue, forKey: Self.prefix + "display")
        defaults.set(size.rawValue, forKey: Self.prefix + "size")
        defaults.set(service.rawValue, forKey: Self.prefix + "service")
    }

    /// Whether lines need a Chinese translation at all.
    public var translates: Bool { language.needsTranslation && display != .original }
}
