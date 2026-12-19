import Foundation
import SwiftUI
import FrameCore

/// What the reader opens: a work, its units, which one and where.
public struct ReaderLaunch: Hashable, Identifiable, Sendable {
    public var media: MediaSummary
    public var units: [MediaUnit]
    public var index: Int
    public var position: PlaybackPosition?

    public init(media: MediaSummary, units: [MediaUnit], index: Int, position: PlaybackPosition? = nil) {
        self.media = media
        self.units = units
        self.index = index
        self.position = position
    }

    public var unit: UnitRef { units[index].ref }
    public var id: String { "\(unit.key)#\(index)" }
}

/// Every navigation between pages goes through a `Route`; the app maps routes to pages,
/// so feature modules never import each other.
public enum Route: Hashable, Sendable {
    case detail(MediaSummary)
    case list(SourceID, ListQuery)
    case search(SourceID, SearchQuery)
    case reader(ReaderLaunch)
    case player(ReaderLaunch)
    case comments(MediaSummary)
    case endpoints(SourceID)
}

/// A callable stored in the environment. Equal to every other instance, so setting it does
/// not invalidate views; the closure it holds reads current state when called.
public struct EnvironmentAction<Value>: Equatable {
    private let handler: @MainActor (Value) -> Void
    public init(_ handler: @escaping @MainActor (Value) -> Void) { self.handler = handler }
    @MainActor public func callAsFunction(_ value: Value) { handler(value) }
    public static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Asks the app to show a source's web verification page. `onSolved` runs after the user
/// passes it; `automatic` requests are skipped for a while after the user cancels one.
public struct ChallengeRequest {
    public let source: SourceID
    public let url: URL
    public let automatic: Bool
    public let onSolved: @MainActor () -> Void

    public init(source: SourceID, url: URL, automatic: Bool, onSolved: @escaping @MainActor () -> Void) {
        self.source = source
        self.url = url
        self.automatic = automatic
        self.onSolved = onSolved
    }
}

extension EnvironmentValues {
    /// Shows the web verification page for a `SourceError.needsChallenge`.
    @Entry public var solveChallenge = EnvironmentAction<ChallengeRequest> { _ in }
    /// Opens routes that are presented rather than pushed (reader, player).
    @Entry public var present = EnvironmentAction<Route> { _ in }
    /// All registered sources.
    @Entry public var sources: SourceRegistry = SourceRegistry([])
    /// Show placeholders instead of covers.
    @Entry public var coversHidden: Bool = false
    /// Short confirmation message at the top of the screen.
    @Entry public var showToast = EnvironmentAction<String> { _ in }
}
