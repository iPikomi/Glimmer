import Foundation
import Observation
import FrameCore

/// Infinite list over a cursor-paged source. Refresh keeps current items on screen;
/// a generation counter drops responses from superseded loads.
@MainActor @Observable
public final class Paginator<Item: Identifiable & Sendable> {
    public typealias Fetch = @MainActor (PageCursor?) async throws -> Page<Item>

    public private(set) var items: [Item] = []
    public private(set) var isLoading = false
    public private(set) var error: SourceError?
    public private(set) var loaded = false
    private var next: PageCursor?
    private var hasNext = true
    private var generation = 0
    private let fetch: Fetch

    public init(fetch: @escaping Fetch) { self.fetch = fetch }

    public var hasMore: Bool { hasNext }

    public func loadIfNeeded() async { if !loaded && !isLoading { await refresh() } }

    public func refresh() async {
        generation += 1
        let current = generation
        isLoading = true
        defer { if current == generation { isLoading = false } }
        do {
            let page = try await fetch(nil)
            guard current == generation else { return }
            items = dedupe(page.items)
            next = page.next
            hasNext = page.next != nil && !page.items.isEmpty
            error = nil
            loaded = true
        } catch is CancellationError {
        } catch {
            guard current == generation else { return }
            self.error = Self.map(error)
            loaded = true
        }
    }

    public func loadMoreIfNeeded(_ item: Item) async {
        guard hasNext, !isLoading, error == nil, let index = items.firstIndex(where: { $0.id == item.id }),
              index >= items.count - 6 else { return }
        await loadMore()
    }

    public func loadMore() async {
        guard hasNext, !isLoading else { return }
        let current = generation
        isLoading = true
        defer { if current == generation { isLoading = false } }
        do {
            let page = try await fetch(next)
            guard current == generation else { return }
            items = dedupe(items + page.items)
            next = page.next
            hasNext = page.next != nil && !page.items.isEmpty
            error = nil
        } catch is CancellationError {
        } catch {
            guard current == generation else { return }
            self.error = Self.map(error)
        }
    }

    public func retry() async {
        error = nil
        if items.isEmpty { await refresh() } else { await loadMore() }
    }

    public func remove(_ id: Item.ID) { items.removeAll { $0.id == id } }

    private func dedupe(_ list: [Item]) -> [Item] {
        var seen = Set<Item.ID>()
        return list.filter { seen.insert($0.id).inserted }
    }

    private static func map(_ error: any Error) -> SourceError {
        SourceError.from(error) as? SourceError ?? .site(error.localizedDescription)
    }
}
