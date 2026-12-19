import Foundation
import Observation
import SwiftData
import FrameCore

public struct FavoriteEntry: Identifiable, Hashable, Sendable {
    public var media: MediaSummary
    public var addedAt: Date
    public var id: MediaRef { media.ref }
}

/// Where the user stopped in a work.
public struct HistoryEntry: Identifiable, Hashable, Sendable {
    public var media: MediaSummary
    public var unitId: String
    public var unitIndex: Int
    public var unitTitle: String
    public var position: PlaybackPosition
    public var updatedAt: Date
    public var id: MediaRef { media.ref }
}

/// Local favorites, history and progress, stored with SwiftData.
/// Pages observe `revision` to refresh after changes.
@MainActor @Observable
public final class LibraryStore {
    @ObservationIgnored let context: ModelContext
    /// Bumped after every change.
    public private(set) var revision = 0

    /// - Parameter inMemory: for tests and previews.
    public init(inMemory: Bool = false) {
        let schema = Schema([FavoriteRecord.self, HistoryRecord.self, DownloadRecord.self, CreatorFavoriteRecord.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            let directory = URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            configuration = ModelConfiguration(schema: schema, url: directory.appending(path: "library.store"))
        }
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: configuration)
        } catch {
            // A broken store should not stop the app; fall back to memory for this launch.
            container = try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        }
        context = ModelContext(container)
    }

    // MARK: Favorites

    public func isFavorite(_ ref: MediaRef) -> Bool {
        _ = revision
        return favoriteRecord(ref.key) != nil
    }

    public func setFavorite(_ media: MediaSummary, _ on: Bool) {
        if on {
            if let record = favoriteRecord(media.ref.key) {
                record.snapshot = SummarySnapshot.encode(media)
            } else {
                context.insert(FavoriteRecord(key: media.ref.key, snapshot: SummarySnapshot.encode(media), addedAt: .now))
            }
        } else if let record = favoriteRecord(media.ref.key) {
            context.delete(record)
        }
        save()
    }

    public func favorites() -> [FavoriteEntry] {
        _ = revision
        let descriptor = FetchDescriptor<FavoriteRecord>(sortBy: [SortDescriptor(\.addedAt, order: .reverse)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap { record in
            SummarySnapshot.decode(record.snapshot).map { FavoriteEntry(media: $0, addedAt: record.addedAt) }
        }
    }

    // MARK: History

    public func history(_ ref: MediaRef) -> HistoryEntry? {
        _ = revision
        return historyRecord(ref.key).flatMap(Self.entry)
    }

    public func history(limit: Int? = nil) -> [HistoryEntry] {
        _ = revision
        var descriptor = FetchDescriptor<HistoryRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).compactMap(Self.entry)
    }

    public func record(_ media: MediaSummary, unit: MediaUnit, index: Int, position: PlaybackPosition) {
        if media.ref.kind == .article, case let .time(seconds, duration) = position {
            recordClip(media, unit: unit.ref, seconds: seconds, duration: duration)
            return
        }
        guard let positionData = try? JSONEncoder().encode(position) else { return }
        if let record = historyRecord(media.ref.key) {
            record.snapshot = SummarySnapshot.encode(media)
            record.unitId = unit.ref.id
            record.unitIndex = index
            record.unitTitle = unit.title
            record.position = positionData
            record.updatedAt = .now
        } else {
            context.insert(HistoryRecord(key: media.ref.key, snapshot: SummarySnapshot.encode(media), unitId: unit.ref.id,
                                         unitIndex: index, unitTitle: unit.title, position: positionData, updatedAt: .now))
        }
        save()
    }

    public func removeHistory(_ ref: MediaRef) {
        if let record = historyRecord(ref.key) { context.delete(record) }
        save()
    }

    public func clearHistory() {
        try? context.delete(model: HistoryRecord.self)
        save()
    }

    // MARK: Internals

    private func favoriteRecord(_ key: String) -> FavoriteRecord? {
        try? context.fetch(FetchDescriptor<FavoriteRecord>(predicate: #Predicate { $0.key == key })).first
    }

    private func historyRecord(_ key: String) -> HistoryRecord? {
        try? context.fetch(FetchDescriptor<HistoryRecord>(predicate: #Predicate { $0.key == key })).first
    }

    private static func entry(_ record: HistoryRecord) -> HistoryEntry? {
        guard let media = SummarySnapshot.decode(record.snapshot),
              let position = try? JSONDecoder().decode(PlaybackPosition.self, from: record.position) else { return nil }
        return HistoryEntry(media: media, unitId: record.unitId, unitIndex: record.unitIndex, unitTitle: record.unitTitle,
                            position: position, updatedAt: record.updatedAt)
    }

    func save() {
        try? context.save()
        revision += 1
    }
}
