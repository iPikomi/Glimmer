import SwiftUI
import UIKit
import FrameUI

/// Home screen icons the user can switch between in 外观. The names match the icon sets in
/// App/Assets.xcassets, which design/icon/generate.py writes, and the alternate icon names
/// listed in project.yml.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case glimmer, midnight, firefly, sunset, mint, paper, mono, neon, pixel

    var id: Self { self }

    var title: String {
        switch self {
        case .glimmer: "微光"
        case .midnight: "夜幕"
        case .firefly: "萤火"
        case .sunset: "晚霞"
        case .mint: "薄荷"
        case .paper: "纸本"
        case .mono: "素白"
        case .neon: "霓虹"
        case .pixel: "像素"
        }
    }

    private var assetSuffix: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The alternate icon name for `setAlternateIconName`; nil is the primary icon.
    var iconName: String? { self == .glimmer ? nil : "AppIcon-\(assetSuffix)" }

    /// Alternate app icons can't be loaded as images, so the picker shows a copy from the main bundle.
    var previewName: String { self == .glimmer ? "AppIconPreview" : "AppIconPreview-\(assetSuffix)" }

    init(iconName: String?) {
        self = Self.allCases.first { $0.iconName == iconName } ?? .glimmer
    }
}

/// Grid of icon tiles; tapping one changes the home screen icon right away.
struct AppIconPicker: View {
    @State private var current: AppIconChoice = .glimmer
    @State private var failed = false
    @Environment(\.accent) private var accent

    private let side: CGFloat = 62

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 18) {
            ForEach(AppIconChoice.allCases) { choice in
                tile(choice, selected: choice == current)
            }
        }
        .onAppear { current = AppIconChoice(iconName: UIApplication.shared.alternateIconName) }
        .alert("没能更换图标", isPresented: $failed) {
            Button("好", role: .cancel) {}
        }
    }

    private func tile(_ choice: AppIconChoice, selected: Bool) -> some View {
        Button { select(choice) } label: {
            VStack(spacing: 8) {
                Image(choice.previewName)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: side, height: side)
                    .clipShape(.rect(cornerRadius: side * 0.2237, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    .padding(4)
                    .overlay {
                        RoundedRectangle(cornerRadius: (side + 8) * 0.2237, style: .continuous)
                            .strokeBorder(accent, lineWidth: 2.5)
                            .opacity(selected ? 1 : 0)
                    }
                Text(choice.title)
                    .font(.footnote.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != current, UIApplication.shared.supportsAlternateIcons else { return }
        let previous = current
        withAnimation(.snappy) { current = choice }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
            } catch {
                withAnimation(.snappy) { current = previous }
                failed = true
            }
        }
    }
}
