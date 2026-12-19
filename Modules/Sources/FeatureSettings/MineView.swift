import SwiftUI
import FrameCore
import FrameUI
import FrameStorage

/// Pages one level under 我的. Kept inside this module; other features are reached through `Route`.
enum MinePage: String, Hashable {
    case lines, appearance, reading, subtitles, storage, about
}

/// The 我的 tab: a profile header, then grouped entries that each open their own page.
/// There is no separate Settings page any more; everything lives here.
public struct MineView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.sources) private var sources
    @State private var editing = false
    #if DEBUG
    @State private var debugPage: MinePage?
    #endif

    public init() {}

    public var body: some View {
        List {
            Section {
                ProfileHeader(avatar: AvatarKind(stored: settings.avatar),
                              nickname: settings.nickname.isEmpty ? "微光读者" : settings.nickname,
                              status: status) { editing = true }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }

            Section {
                if !lineSources.isEmpty {
                    NavigationLink(value: MinePage.lines) {
                        MineRow(.lines, "线路") { Text(lineSources.count > 1 ? "\(lineSources.count) 个来源" : "") }
                    }
                }
            }

            Section {
                NavigationLink(value: MinePage.appearance) {
                    MineRow(.appearance, "外观") { Text(AccentTheme(stored: settings.accentTheme).name) }
                }
                NavigationLink(value: MinePage.reading) {
                    MineRow(.reading, "阅读") { Text(settings.readMode.title) }
                }
                NavigationLink(value: MinePage.subtitles) {
                    MineRow(.subtitles, "字幕")
                }
            }

            Section {
                NavigationLink(value: MinePage.storage) { MineRow(.storage, "存储与缓存") }
                NavigationLink(value: MinePage.about) { MineRow(.about, "关于微光") }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
        }
        .sheet(isPresented: $editing) {
            @Bindable var settings = settings
            ProfileEditor(avatar: $settings.avatar, nickname: $settings.nickname)
        }
        .navigationDestination(for: MinePage.self) { page(for: $0) }
        #if DEBUG
        // Screenshots: `-GlimmerDebugPage appearance` (or `profile`) opens a page at launch.
        .navigationDestination(item: $debugPage) { page(for: $0) }
        .task {
            let requested = UserDefaults.standard.string(forKey: "GlimmerDebugPage") ?? ""
            if requested == "profile" { editing = true } else { debugPage = MinePage(rawValue: requested) }
        }
        #endif
    }

    @ViewBuilder private func page(for page: MinePage) -> some View {
        switch page {
        case .lines: LinesView()
        case .appearance: AppearanceView()
        case .reading: ReadingSettingsView()
        case .subtitles: SubtitleSettingsView()
        case .storage: StorageView()
        case .about: AboutView()
        }
    }

    private var lineSources: [any MediaSource] { sources.sources.filter { $0 is any EndpointProviding } }

    private var status: String { "本地书架" }
}
