import SwiftUI

/// Built-in theme colors. The raw value is what `AppSettings.accentTheme` stores.
public enum AccentTheme: String, CaseIterable, Identifiable, Sendable {
    case glimmer, dusk, sakura, mint, amber, coral

    public var id: String { rawValue }

    public init(stored: String) { self = AccentTheme(rawValue: stored) ?? .glimmer }

    public var name: String {
        switch self {
        case .glimmer: "微光紫"
        case .dusk: "暮蓝"
        case .sakura: "樱粉"
        case .mint: "薄荷"
        case .amber: "琥珀"
        case .coral: "珊瑚"
        }
    }

    public var color: Color {
        switch self {
        case .glimmer: Color(red: 0.53, green: 0.30, blue: 1.00)
        case .dusk: Color(red: 0.30, green: 0.48, blue: 0.96)
        case .sakura: Color(red: 0.95, green: 0.38, blue: 0.62)
        case .mint: Color(red: 0.16, green: 0.72, blue: 0.58)
        case .amber: Color(red: 0.96, green: 0.65, blue: 0.16)
        case .coral: Color(red: 0.97, green: 0.43, blue: 0.36)
        }
    }
}

extension EnvironmentValues {
    /// The current theme color, for places that need a `Color` rather than `.tint`.
    @Entry public var accent: Color = AccentTheme.glimmer.color
}
