import SwiftUI
import FrameCore
import FrameUI
import FrameImages
import FrameStorage

// MARK: - Building blocks

/// A titled card with an optional footnote, the layout every preference page uses.
struct PreferenceCard<Content: View>: View {
    let title: String
    let footer: String?
    let content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 20)
            content
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous))
            if let footer {
                Text(footer).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
            }
        }
    }
}

struct PreferencePage<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A selectable card with a small drawn preview above its label.
struct OptionCard<Preview: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    let preview: Preview
    @Environment(\.accent) private var accent

    init(_ title: String, selected: Bool, action: @escaping () -> Void, @ViewBuilder preview: () -> Preview) {
        self.title = title
        self.selected = selected
        self.action = action
        self.preview = preview()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                preview
                    .frame(height: 78)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                Text(title).font(.subheadline.weight(selected ? .semibold : .regular)).foregroundStyle(.primary)
            }
            .padding(8)
            .padding(.bottom, 2)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? accent : Color(uiColor: .separator).opacity(0.6), lineWidth: selected ? 2.5 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row of a preference card with one of the app's tile icons and a switch.
struct ToggleCardRow: View {
    let icon: MineIcon
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        ToggleRow(isOn: $isOn) {
            HStack(spacing: 14) {
                MineIconTile(icon)
                Text(title)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - 外观

struct AppearanceView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.accent) private var accent

    var body: some View {
        @Bindable var settings = settings
        PreferencePage("外观") {
            PreferenceCard("显示模式") {
                HStack(spacing: 10) {
                    ForEach([AppTheme.light, .dark, .system]) { theme in
                        OptionCard(theme.title, selected: settings.theme == theme) {
                            withAnimation(.snappy) { settings.theme = theme }
                        } preview: {
                            ModePreview(theme: theme, accent: accent)
                        }
                    }
                }
                .padding(14)
            }

            PreferenceCard("主题配色") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 20) {
                    ForEach(AccentTheme.allCases) { theme in
                        ThemeSwatch(theme: theme, selected: AccentTheme(stored: settings.accentTheme) == theme) {
                            withAnimation(.snappy) { settings.accentTheme = theme.rawValue }
                        }
                    }
                }
                .padding(.vertical, 22)
                .padding(.horizontal, 10)
            }

            PreferenceCard("应用图标", footer: "更换后系统会弹窗提示。") {
                AppIconPicker()
                    .padding(.vertical, 20)
                    .padding(.horizontal, 10)
            }

            PreferenceCard("隐私", footer: "封面保护用马赛克遮住列表封面；后台遮罩在离开应用时盖住画面。") {
                VStack(spacing: 0) {
                    ToggleCardRow(icon: .coverShield, title: "封面保护", isOn: $settings.hideCovers)
                    if settings.hideCovers {
                        CoverShieldPreview()
                            .padding(.horizontal, 16)
                            .padding(.bottom, 14)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    Divider().padding(.leading, 60)
                    ToggleCardRow(icon: .appSwitcher, title: "后台遮罩", isOn: $settings.privacyShield)
                    if settings.privacyShield {
                        PrivacyShieldView(animated: false)
                            .frame(height: 150)
                            .clipShape(.rect(cornerRadius: 16, style: .continuous))
                            .padding(.horizontal, 16)
                            .padding(.bottom, 14)
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .clipped()
            }
        }
    }
}

/// A few hidden covers in a row, so the effect can be seen before leaving the page.
private struct CoverShieldPreview: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { i in
                MosaicVeil(palette: nil, seed: MosaicNoise.seed("preview-\(i)"), depth: 0.15 + 0.12 * Double(i))
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Mini screen for a display mode; 跟随系统 shows light and dark side by side.
private struct ModePreview: View {
    let theme: AppTheme
    let accent: Color

    var body: some View {
        switch theme {
        case .light: page(dark: false)
        case .dark: page(dark: true)
        case .system:
            GeometryReader { geo in
                HStack(spacing: 0) {
                    page(dark: false).frame(width: geo.size.width).frame(width: geo.size.width / 2, alignment: .leading).clipped()
                    page(dark: true).frame(width: geo.size.width).frame(width: geo.size.width / 2, alignment: .trailing).clipped()
                }
            }
        }
    }

    private func page(dark: Bool) -> some View {
        let background = dark ? Color(white: 0.07) : Color(white: 0.96)
        let line = dark ? Color(white: 0.22) : Color.white
        return ZStack(alignment: .topLeading) {
            background
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(accent).frame(width: 22, height: 7)
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().fill(line).frame(height: 8)
                }
            }
            .padding(10)
        }
    }
}

private struct ThemeSwatch: View {
    let theme: AccentTheme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Circle()
                    .fill(theme.color.gradient)
                    .frame(width: 52, height: 52)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark").font(.title3.weight(.bold)).foregroundStyle(.white)
                        }
                    }
                    .overlay {
                        Circle().strokeBorder(theme.color.opacity(selected ? 0.35 : 0), lineWidth: 4).padding(-6)
                    }
                Text(theme.name).font(.subheadline).foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - 阅读

struct ReadingSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.accent) private var accent

    var body: some View {
        @Bindable var settings = settings
        PreferencePage("阅读") {
            PreferenceCard("阅读方式") {
                HStack(spacing: 10) {
                    ForEach(ReadMode.allCases) { mode in
                        OptionCard(mode.title, selected: settings.readMode == mode) {
                            withAnimation(.snappy) { settings.readMode = mode }
                        } preview: {
                            ReadModePreview(mode: mode, accent: accent)
                        }
                    }
                }
                .padding(14)
            }
            if settings.readMode == .paged {
                PreferenceCard("翻页方向") {
                    ToggleCardRow(icon: .reading, title: "从右往左翻页", isOn: $settings.rightToLeft)
                }
            }
        }
    }
}

private struct ReadModePreview: View {
    let mode: ReadMode
    let accent: Color

    var body: some View {
        ZStack {
            Color(uiColor: .tertiarySystemGroupedBackground)
            switch mode {
            case .strip:
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 3).fill(accent.opacity(index == 1 ? 0.75 : 0.35))
                            .frame(width: 34, height: 22)
                    }
                }
                .offset(y: 6)
            case .paged:
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(accent.opacity(0.35)).frame(width: 26, height: 44)
                    RoundedRectangle(cornerRadius: 3).fill(accent.opacity(0.75)).frame(width: 26, height: 44)
                }
            }
        }
    }
}

// MARK: - 存储与缓存

struct StorageView: View {
    @Environment(\.imagePipeline) private var pipeline
    @Environment(\.showToast) private var showToast
    @State private var cacheBytes: Int?
    @State private var clearing = false

    var body: some View {
        PreferencePage("存储与缓存") {
            PreferenceCard("图片缓存", footer: "最多 5 GB，超出自动清理。不影响已下载内容。") {
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        MineIconTile(.storage)
                        Text("已用空间")
                        Spacer()
                        Text(cacheBytes.map(formatBytes) ?? "—").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    Divider().padding(.leading, 60)
                    Button {
                        clear()
                    } label: {
                        Text(clearing ? "正在清除…" : "清除图片缓存")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .disabled(clearing || cacheBytes == 0)
                }
            }
        }
        .task { cacheBytes = pipeline?.diskBytes }
    }

    private func clear() {
        guard let pipeline else { return }
        clearing = true
        Task {
            await pipeline.clearMemory()
            await pipeline.clearDisk()
            cacheBytes = pipeline.diskBytes
            clearing = false
            showToast("已清除图片缓存")
        }
    }
}

// MARK: - 关于

struct AboutView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        PreferencePage("关于微光") {
            VStack(spacing: 10) {
                MineIconTile(.about, size: 72)
                Text("微光").font(.title2.bold())
                Text("版本 \(version)").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.top, 12)

            PreferenceCard("开发", footer: "显示示例视频和漫画，用于测试。") {
                ToggleCardRow(icon: .lab, title: "示例来源", isOn: $settings.showSampleSource)
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }
}
