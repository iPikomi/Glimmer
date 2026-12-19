import SwiftUI
import FrameCore
import FrameUI
import FeatureBrowse
import FeatureDetail
import FeatureReader
import FeaturePlayer
import FrameStorage
import FeatureSettings

/// Maps every route to its page. Features never import each other; they meet here.
extension View {
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            RouteDestination(route: route)
        }
    }
}

struct RouteDestination: View {
    let route: Route
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        switch route {
        case .detail(let media):
            DetailView(seed: media, source: environment.registry.source(media.ref.source)) { launch in
                PlayerScreenDestination(launch: launch)
            }
        case .list(let source, let query):
            MediaListView(source: source, query: query)
        case .search(let source, let query):
            SearchResultsView(source: source, query: query)
        case .reader(let launch):
            ReaderDestination(launch: launch)
        case .player(let launch):
            PlayerDestination(launch: launch)
        case .comments(let media):
            CommentsView(media: media, provider: environment.registry.source(media.ref.source) as? any CommentsProviding)
        case .endpoints(let id):
            if let source = environment.registry.source(id), let provider = source as? any EndpointProviding {
                EndpointsView(provider: provider, title: "\(source.descriptor.name) 线路")
            } else {
                missing
            }
        }
    }

    private var missing: some View {
        ContentUnavailableView("找不到来源", systemImage: "questionmark.folder")
    }
}

struct PlayerDestination: View {
    let launch: ReaderLaunch
    var inline = false
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let resolver = environment.resolver
        PlayerView(launch: launch, inline: inline, loadStreams: { try await resolver.streams($0) }) { launch, position in
            environment.library.record(launch.media, unit: launch.units[launch.index], index: launch.index, position: position)
        }
    }
}

/// The full screen player a detail page's play button opens.
struct PlayerScreenDestination: View {
    let launch: ReaderLaunch
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let resolver = environment.resolver
        PlayerScreen(launch: launch, loadStreams: { try await resolver.streams($0) }) { launch, position in
            environment.library.record(launch.media, unit: launch.units[launch.index], index: launch.index, position: position)
        }
    }
}

struct ReaderDestination: View {
    let launch: ReaderLaunch
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let resolver = environment.resolver
        ReaderView(launch: launch, loadPages: { try await resolver.pages($0) }) { launch, position in
            environment.library.record(launch.media, unit: launch.units[launch.index], index: launch.index, position: position)
        }
    }
}
