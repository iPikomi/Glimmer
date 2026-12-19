import Foundation
import Testing
import FrameCore
@testable import FrameStorage

@MainActor
struct LibraryStoreTests {
    let media = MediaSummary(ref: MediaRef(source: "test", kind: .comic, id: "42"), title: "Title", subtitle: "Author",
                             cover: ImageRequest(url: URL(string: "https://img.example/42.jpg")!, headers: ["Referer": "x"]),
                             badges: ["完结"])

    func unit(_ id: String, _ index: Int) -> MediaUnit {
        MediaUnit(ref: UnitRef(media: media.ref, id: id), title: "第\(index + 1)话", index: index)
    }

    @Test func favoritesRoundTripWithSnapshot() {
        let store = LibraryStore(inMemory: true)
        #expect(!store.isFavorite(media.ref))
        store.setFavorite(media, true)
        #expect(store.isFavorite(media.ref))
        let saved = try! #require(store.favorites().first)
        #expect(saved.media == media)
        store.setFavorite(media, true)
        #expect(store.favorites().count == 1)
        store.setFavorite(media, false)
        #expect(store.favorites().isEmpty)
    }

    @Test func historyKeepsLatestPositionPerWork() {
        let store = LibraryStore(inMemory: true)
        store.record(media, unit: unit("a", 0), index: 0, position: .page(index: 3, count: 20))
        store.record(media, unit: unit("b", 1), index: 1, position: .page(index: 5, count: 30))
        let entries = store.history()
        #expect(entries.count == 1)
        let entry = try! #require(store.history(media.ref))
        #expect(entry.unitId == "b")
        #expect(entry.unitIndex == 1)
        #expect(entry.position == .page(index: 5, count: 30))
        #expect(entry.unitTitle == "第2话")
    }

    @Test func historyIsNewestFirstAndClears() {
        let store = LibraryStore(inMemory: true)
        var other = media
        other = MediaSummary(ref: MediaRef(source: "test", kind: .comic, id: "43"), title: "Other")
        store.record(media, unit: unit("a", 0), index: 0, position: .page(index: 0, count: 1))
        store.record(other, unit: MediaUnit(ref: UnitRef(media: other.ref, id: "x"), title: "x", index: 0), index: 0,
                     position: .page(index: 0, count: 1))
        #expect(store.history().map(\.media.ref.id) == ["43", "42"])
        #expect(store.history(limit: 1).count == 1)
        store.removeHistory(other.ref)
        #expect(store.history().map(\.media.ref.id) == ["42"])
        store.clearHistory()
        #expect(store.history().isEmpty)
    }
}

struct AccountStoreTests {
    @Test func savesCredentialsApartFromSourceConfig() throws {
        let secrets = MemorySecretStore()
        let defaults = UserDefaults(suiteName: "AccountStoreTests-\(UUID().uuidString)")!
        let store = AccountStore(source: "test", secrets: secrets, defaults: defaults)
        #expect(store.load() == nil)
        try store.save(.init(username: "user", password: "pass"))
        #expect(store.load() == .init(username: "user", password: "pass"))
        #expect(store.autoLogin)
        store.autoCheckIn = false
        #expect(!AccountStore(source: "test", secrets: secrets, defaults: defaults).autoCheckIn)
        try store.clear()
        #expect(store.load() == nil)
    }
}

@MainActor
struct SavedCreatorTests {
    @Test func saveUnsaveAndKeepWorksSeparate() throws {
        let store = LibraryStore(inMemory: true)
        let query = ListQuery(id: "actress", title: "Actor", params: ["slug": "original"])
        let actor = SavedCreator(source: "sample", key: "original", works: query)
        let other = SavedCreator(source: "another", key: "original", works: query)
        store.setSaved(actor, true)
        store.setSaved(actor, true)
        #expect(store.isSaved(actor))
        #expect(!store.isSaved(other))
        #expect(store.savedCreators().map(\.works) == [query])
        #expect(store.favorites().isEmpty)
        store.setSaved(actor, false)
        #expect(store.savedCreators().isEmpty)
    }

    @Test func versionBadgePersists() {
        let store = LibraryStore(inMemory: true)
        let media = MediaSummary(ref: MediaRef(source: "test", kind: .video, id: "a-001"),
                                 title: "test", cornerLabel: "中文字幕")
        store.setFavorite(media, true)
        #expect(store.favorites().first?.media.cornerLabel == "中文字幕")
    }
}

@MainActor
@Test func articleReadingAndClipProgressAreMergedByArticle() throws {
    let store = LibraryStore(inMemory: true)
    let ref = MediaRef(source: "news", kind: .article, id: "42")
    let cover = ImageRequest(url: URL(string: "https://img.example/42.jpg")!, provider: "news")
    let media = MediaSummary(ref: ref, title: "Title", cover: cover)
    store.setFavorite(media, true)
    let viewport = ArticleProgress.Viewport(width: 375, height: 10000, offset: 950)
    store.recordReading(media, blockID: "a", fraction: 0.1, viewport: viewport)
    for (id, time) in [("first", 40.0), ("second", 15.0)] {
        let unit = MediaUnit(ref: UnitRef(media: ref, id: id), title: "Video", index: 0)
        store.record(media, unit: unit, index: 0, position: .time(seconds: time, duration: 60))
    }
    #expect(store.articleProgress(ref).viewport == viewport)
    store.recordReading(media, blockID: "b", fraction: 0.6)
    let latest = store.articleProgress(ref)
    #expect(latest.clips["first"]?.seconds == 40)
    #expect(latest.clips["second"]?.seconds == 15)
    #expect(latest.blockID == "b")
    #expect(store.history().count == 1)
    #expect(store.history().first?.position.fraction == 0.6)
    store.removeHistory(ref)
    #expect(store.articleProgress(ref) == ArticleProgress())
    #expect(store.favorites().first?.media == media)
}
