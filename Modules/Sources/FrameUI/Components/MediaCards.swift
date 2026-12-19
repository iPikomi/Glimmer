import SwiftUI
import FrameCore

/// 3:4 cover of a work. Hidden behind a placeholder when covers are hidden.
public struct CoverImage: View {
    let media: MediaSummary
    var maxPixel: Int
    var radius: CGFloat
    var ignoreProtection: Bool
    var shape: CoverShape
    @Environment(\.coversHidden) private var coversHidden

    /// - Parameter shape: overrides the cover's own shape, for layouts that need one shape.
    public init(_ media: MediaSummary, maxPixel: Int = 480, radius: CGFloat = 10, ignoreProtection: Bool = false,
                shape: CoverShape? = nil) {
        self.media = media
        self.maxPixel = maxPixel
        self.radius = radius
        self.ignoreProtection = ignoreProtection
        self.shape = shape ?? media.coverShape
    }

    public var body: some View {
        Color.clear
            .aspectRatio(shape.aspectRatio, contentMode: .fit)
            .overlay {
                if coversHidden && !ignoreProtection {
                    ProtectedCover(media.cover)
                } else if media.ref.kind == .article && media.cover == nil {
                    Rectangle().fill(.white.opacity(0.08))
                        .overlay { Image(systemName: "newspaper").font(.title2).foregroundStyle(.secondary) }
                } else {
                    RemoteImage(media.cover, maxPixel: maxPixel)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let label = media.cornerLabel, !coversHidden || ignoreProtection {
                    CoverLabel(label).padding(5)
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
            }
    }
}

public struct CoverLabel: View {
    private let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        Text(title)
            .font(.caption2.bold())
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.black.opacity(0.8), in: .rect(cornerRadius: 5))
    }
}

/// Card widths and grid columns for each cover shape: landscape video thumbnails need about
/// twice the width of a portrait comic cover to show the same amount of picture.
extension CoverShape {
    /// Width of a card in a horizontal rail.
    public var railWidth: CGFloat { self == .portrait ? 112 : 196 }

    public var gridColumns: [GridItem] {
        self == .portrait
            ? [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)]
            : [GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 12, alignment: .top)]
    }

    /// The shape most of `items` use, so one list keeps one card size.
    public static func dominant(_ items: some Collection<MediaSummary>) -> CoverShape {
        let landscape = items.prefix(24).filter { $0.coverShape == .landscape }.count
        return landscape * 2 > min(items.count, 24) ? .landscape : .portrait
    }
}

/// Vertical card: cover, two-line title in a fixed slot, one-line subtitle.
public struct MediaCard: View {
    let media: MediaSummary
    let shape: CoverShape?
    /// - Parameter shape: the list's shape, so a stray portrait cover in a video list lines up.
    public init(_ media: MediaSummary, shape: CoverShape? = nil) {
        self.media = media
        self.shape = shape
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(media, shape: shape)
            Text(media.title)
                .font(.footnote.weight(.medium))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)
            Text(media.subtitle ?? " ")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(.rect)
    }
}

/// Horizontal row: small cover with title, subtitle and badges.
public struct MediaRow<Accessory: View>: View {
    let media: MediaSummary
    let accessory: Accessory

    public init(_ media: MediaSummary, @ViewBuilder accessory: () -> Accessory) {
        self.media = media
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(media, maxPixel: 320, radius: 8).frame(width: media.coverShape == .portrait ? 66 : 118)
            VStack(alignment: .leading, spacing: 4) {
                Text(media.title).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                if let subtitle = media.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                accessory
                if !media.badges.isEmpty {
                    Text(media.badges.prefix(4).joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
    }
}

extension MediaRow where Accessory == EmptyView {
    public init(_ media: MediaSummary) { self.init(media) { EmptyView() } }
}

/// Adaptive cover grid over a paginator, with loading, error and empty states.
public struct MediaGrid: View {
    let paginator: Paginator<MediaSummary>
    let source: SourceID?

    public init(_ paginator: Paginator<MediaSummary>, source: SourceID? = nil) {
        self.paginator = paginator
        self.source = source
    }

    public var body: some View {
        let shape = CoverShape.dominant(paginator.items)
        LazyVGrid(columns: shape.gridColumns, spacing: 18) {
            ForEach(paginator.items) { media in
                NavigationLink(value: Route.detail(media)) { MediaCard(media, shape: shape) }
                    .buttonStyle(.plain)
                    .task { await paginator.loadMoreIfNeeded(media) }
            }
        }
        .padding(.horizontal, 16)
        PaginatorStates(paginator, source: source)
        PaginatorFooter(paginator)
    }
}

/// Initial loading / error / empty states of a paginated screen.
public struct PaginatorStates<Item: Identifiable & Sendable>: View {
    let paginator: Paginator<Item>
    let source: SourceID?
    var emptyTitle: String
    var emptySymbol: String

    public init(_ paginator: Paginator<Item>, source: SourceID? = nil, emptyTitle: String = "暂无内容", emptySymbol: String = "tray") {
        self.paginator = paginator
        self.source = source
        self.emptyTitle = emptyTitle
        self.emptySymbol = emptySymbol
    }

    public var body: some View {
        if paginator.items.isEmpty {
            if !paginator.loaded || (paginator.isLoading && paginator.error == nil) {
                ProgressView().frame(maxWidth: .infinity, minHeight: 280)
            } else if let error = paginator.error {
                SourceErrorView(error, source: source) { await paginator.refresh() }
            } else {
                ContentUnavailableView(emptyTitle, systemImage: emptySymbol).frame(minHeight: 280)
            }
        }
    }
}

public struct PaginatorFooter<Item: Identifiable & Sendable>: View {
    let paginator: Paginator<Item>
    public init(_ paginator: Paginator<Item>) { self.paginator = paginator }

    public var body: some View {
        Group {
            if paginator.isLoading && !paginator.items.isEmpty {
                ProgressView()
            } else if let error = paginator.error, !paginator.items.isEmpty {
                VStack(spacing: 8) {
                    Text(error.localizedDescription).font(.footnote).foregroundStyle(.secondary)
                    Button("重试") { Task { await paginator.retry() } }.buttonStyle(.bordered)
                }
            } else if !paginator.hasMore && !paginator.items.isEmpty {
                Text("没有更多了").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56)
    }
}

/// Error with the right action: verify in a web page, update the app, or retry.
public struct SourceErrorView: View {
    let error: SourceError
    let source: SourceID?
    let retry: () async -> Void
    @Environment(\.solveChallenge) private var solveChallenge

    public init(_ error: SourceError, source: SourceID?, retry: @escaping () async -> Void) {
        self.error = error
        self.source = source
        self.retry = retry
    }

    public var body: some View {
        if case .needsChallenge(let url) = error, let source {
            ContentUnavailableView {
                Label("需要网页验证", systemImage: "checkmark.shield")
            } description: {
                Text("站点需要验证，完成一次即可继续浏览。")
            } actions: {
                Button("去验证") { verify(source, url, automatic: false) }
                    .buttonStyle(.borderedProminent)
                Button("重试") { Task { await retry() } }
            }
            .frame(minHeight: 280)
            .task(id: url) { verify(source, url, automatic: true) }
        } else if case .needsConfig = error {
            ContentUnavailableView {
                Label("来源暂时不可用", systemImage: "key.horizontal")
            } description: {
                Text("站点接口可能变了，更新到最新版本后再试。")
            } actions: {
                Button("重试") { Task { await retry() } }
                    .buttonStyle(.borderedProminent)
            }
            .frame(minHeight: 280)
        } else {
            ErrorState(message: error.localizedDescription, retry: retry)
        }
    }

    private func verify(_ source: SourceID, _ url: URL, automatic: Bool) {
        let retry = self.retry
        solveChallenge(ChallengeRequest(source: source, url: url, automatic: automatic) { Task { await retry() } })
    }
}

/// Section title with a trailing "更多" link.
public struct MoreLink: View {
    let route: Route
    public init(_ route: Route) { self.route = route }
    public var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: 2) {
                Text("更多")
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.subheadline)
        }
    }
}
