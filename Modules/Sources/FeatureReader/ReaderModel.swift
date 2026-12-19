import SwiftUI
import FrameCore
import FrameUI

/// One page in the reader, numbered within its chapter.
struct ReaderPage: Identifiable, Hashable, Sendable {
    let index: Int
    let request: ImageRequest
    var id: Int { index }
}

@MainActor @Observable
final class ReaderModel {
    let media: MediaSummary
    let units: [MediaUnit]
    let loadPages: @MainActor (UnitRef) async throws -> ComicPages
    var unitIndex: Int
    var pages: [ReaderPage] = []
    var loading = false
    var error: SourceError?
    var current = 0
    var aspects: [Int: CGFloat] = [:]
    /// Page to jump to once the chapter's pages arrive.
    var pendingPage: Int?

    init(launch: ReaderLaunch, loadPages: @escaping @MainActor (UnitRef) async throws -> ComicPages) {
        media = launch.media
        units = launch.units
        unitIndex = launch.index
        self.loadPages = loadPages
        if case .page(let index, _) = launch.position { pendingPage = index }
    }

    var unit: MediaUnit { units[unitIndex] }
    var hasPrevious: Bool { unitIndex > 0 }
    var hasNext: Bool { unitIndex < units.count - 1 }
    var unitTitle: String {
        units.count <= 1 ? "" : (unit.title.isEmpty || unit.title == media.title ? "第\(unitIndex + 1)话" : unit.title)
    }
    var position: PlaybackPosition { .page(index: current, count: pages.count) }

    func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result = try await loadPages(unit.ref)
            pages = result.pages.enumerated().map { ReaderPage(index: $0.offset, request: $0.element) }
            aspects = [:]
            current = min(max(pendingPage ?? 0, 0), max(pages.count - 1, 0))
        } catch is CancellationError {
        } catch {
            self.error = SourceError.from(error) as? SourceError ?? .site(error.localizedDescription)
        }
    }

    func open(unit index: Int, page: Int = 0) async {
        guard units.indices.contains(index) else { return }
        unitIndex = index
        pages = []
        pendingPage = page
        await load()
    }
}
