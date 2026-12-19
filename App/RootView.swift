import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FeatureBrowse
import FeatureLibrary
import FeatureSettings

enum MainTab: Hashable { case discover, library, mine, search }

/// Tabs, the shared environment values and the presented reader/player.
struct RootView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(AppSettings.self) private var settings
    @Environment(\.accent) private var accent
    @State private var selection: MainTab = Self.initialTab
    @State private var paths: [MainTab: NavigationPath] = [:]
    @State private var presented: ReaderLaunch?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    var body: some View {
        TabView(selection: reselectBinding) {
            Tab("发现", systemImage: "safari", value: .discover) {
                stack(.discover) { HomeView() }
            }
            Tab("书架", systemImage: "books.vertical", value: .library) {
                stack(.library) { LibraryView() }
            }
            Tab("我的", systemImage: "person", value: .mine) {
                stack(.mine) { MineView() }
            }
            Tab(value: .search, role: .search) {
                stack(.search) { SearchView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(environment.library)
        .environment(environment.downloads)
        .environment(\.sources, settings.showSampleSource ? environment.registry : environment.primarySources)
        .environment(\.imagePipeline, environment.images)
        .environment(\.coversHidden, settings.hideCovers)
        .environment(\.present, EnvironmentAction { route in present(route) })
        .environment(\.showToast, EnvironmentAction { message in show(message) })
        .environment(\.solveChallenge, EnvironmentAction { request in environment.challenges.request(request) })
        .sheet(item: challengeBinding) { active in
            ChallengeSheet(active: active) { solved in
                environment.challenges.finish(solved: solved)
                if solved { show("验证完成") }
            }
        }
        .fullScreenCover(item: $presented) { launch in
            ReaderDestination(launch: launch)
                .environment(settings)
                .environment(environment.library)
                .environment(\.imagePipeline, environment.images)
                .environment(\.accent, accent)
                .tint(accent)
        }
        .overlay(alignment: .top) {
            if let toast { Toast(message: toast).padding(.top, 8) }
        }
        .animation(.spring(duration: 0.3), value: toast)
        .task {
            #if DEBUG
            // `-GlimmerDebugChallenge https://…` opens the verification sheet for the anime source.
            if let page = UserDefaults.standard.string(forKey: "GlimmerDebugChallenge"), let url = URL(string: page) {
                environment.challenges.request(ChallengeRequest(source: "hanime", url: url, automatic: false) {})
            }
            // `-GlimmerDebugDetail mock:video:shorts` opens that work's detail page, to check it
            // in the simulator; add `-GlimmerDebugPlay YES` to press its play button too.
            if let key = UserDefaults.standard.string(forKey: "GlimmerDebugDetail") {
                let parts = key.split(separator: ":", maxSplits: 2).map(String.init)
                if parts.count == 3, let kind = MediaKind(rawValue: parts[1]) {
                    let ref = MediaRef(source: SourceID(rawValue: parts[0]), kind: kind, id: parts[2])
                    paths[.discover, default: NavigationPath()].append(Route.detail(MediaSummary(ref: ref, title: "")))
                }
            }
            #endif
            environment.downloads.restore()
        }
    }

    /// Swiping the sheet away counts as cancelling.
    private var challengeBinding: Binding<ChallengeCenter.Active?> {
        Binding(get: { environment.challenges.active }, set: { value in
            if value == nil, environment.challenges.active != nil { environment.challenges.finish(solved: false) }
        })
    }

    private static var initialTab: MainTab {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "GlimmerDebugPage") != nil { return .mine }
        #endif
        return .discover
    }

    /// Tapping the selected tab again pops it back to its root.
    private var reselectBinding: Binding<MainTab> {
        Binding(get: { selection }, set: { tab in
            if tab == selection { paths[tab] = NavigationPath() }
            selection = tab
        })
    }

    private func stack<Content: View>(_ tab: MainTab, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack(path: Binding(get: { paths[tab] ?? NavigationPath() }, set: { paths[tab] = $0 })) {
            content().routeDestinations()
        }
    }

    private func present(_ route: Route) {
        switch route {
        case .reader(let launch):
            presented = launch
        default:
            paths[selection, default: NavigationPath()].append(route)
        }
    }

    private func show(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }
}
