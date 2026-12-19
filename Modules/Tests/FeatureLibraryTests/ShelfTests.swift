import Foundation
import FrameCore
import FrameStorage
import Testing
@testable import FeatureLibrary

struct ShelfTests {
    private struct Item: ShelfItem { var media: MediaSummary }

    private func media(_ source: SourceID, _ kind: MediaKind, _ id: String, title: String? = nil) -> MediaSummary {
        MediaSummary(ref: MediaRef(source: source, kind: kind, id: id), title: title ?? id)
    }

    @Test func unknownSourcesAreNotLost() {
        let registry = SourceRegistry([])
        let ids: Set<SourceID> = ["jm", "mock", "missav", "hanime"]
        #expect(registry.shelfOrder(ids).map(\.id) == ["hanime", "jm", "missav", "mock"])
    }

    @Test func sectionsAreByKindNotSource() {
        let items = [
            Item(media: media("missav", .video, "a")),
            Item(media: media("jm", .comic, "b")),
            Item(media: media("hanime", .video, "c")),
            Item(media: media("newsource", .comic, "d")),
        ]
        let sections = ShelfFilter().sections(items)
        #expect(sections.map(\.kind) == [.comic, .video])
        #expect(sections[0].items.map(\.media.ref.id) == ["b", "d"])
        #expect(sections[1].items.map(\.media.ref.id) == ["a", "c"])
    }

    @Test func filterBySourcesAndKind() {
        let items = [
            Item(media: media("missav", .video, "a")),
            Item(media: media("jm", .comic, "b")),
            Item(media: media("hanime", .video, "c")),
        ]
        var filter = ShelfFilter(sources: ["missav", "jm"])
        #expect(filter.sections(items).flatMap(\.items).map(\.media.ref.id) == ["b", "a"])
        filter.kind = .video
        #expect(filter.sections(items).flatMap(\.items).map(\.media.ref.id) == ["a"])
    }

    @Test func sortByTitleKeepsRecentOrderOtherwise() {
        let items = [Item(media: media("jm", .comic, "1", title: "b")), Item(media: media("jm", .comic, "2", title: "a"))]
        #expect(items.shelfSorted(.recent).map(\.media.title) == ["b", "a"])
        #expect(items.shelfSorted(.title).map(\.media.title) == ["a", "b"])
    }

    @Test func downloadsGroupByWorkNewestFirst() {
        let old = media("jm", .comic, "old")
        let new = media("missav", .video, "new")
        func entry(_ work: MediaSummary, _ index: Int, _ time: TimeInterval) -> DownloadEntry {
            let unit = MediaUnit(ref: UnitRef(media: work.ref, id: "\(index)"), title: "\(index)", index: index)
            return DownloadEntry(media: work, unit: unit, createdAt: Date(timeIntervalSince1970: time))
        }
        let groups = DownloadGroup.group([entry(old, 2, 1), entry(old, 1, 2), entry(new, 1, 3)])
        #expect(groups.map(\.media.ref.id) == ["new", "old"])
        #expect(groups[1].entries.map(\.unit.index) == [1, 2])
    }

    @Test func searchMatchesTitleAndIdIgnoringCase() {
        let item = MediaSummary(ref: MediaRef(source: "missav", kind: .video, id: "abc-123"), title: "Night City")
        #expect(ShelfFilter.matches(item, "night"))
        #expect(ShelfFilter.matches(item, "ABC-123"))
        #expect(ShelfFilter.matches(item, "city abc"))
        #expect(!ShelfFilter.matches(item, "city xyz"))
        #expect(ShelfFilter.matches(item, "  "))
    }

    @Test func shelfSearchListsEachWorkOnceWithItsPlaces() {
        let a = media("jm", .comic, "a", title: "星海旅人")
        let b = media("hanime", .video, "b", title: "星空")
        let c = media("jm", .comic, "c", title: "雨夜")
        let hits = ShelfHit.search("星", history: [a], favorites: [b, a, c], downloads: [a])
        #expect(hits.map(\.media.ref.id) == ["a", "b"])
        #expect(hits[0].places == [.history, .favorites, .downloads])
        #expect(hits[0].placesText == "看过 · 收藏 · 已下载")
        #expect(hits[1].places == [.favorites])
    }
}
