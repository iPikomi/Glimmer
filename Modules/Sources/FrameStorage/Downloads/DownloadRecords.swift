import Foundation
import SwiftData
import FrameCore

/// One downloaded (or downloading) unit. Keyed by `UnitRef.key`.
@Model
final class DownloadRecord {
    @Attribute(.unique) var key: String
    var mediaKey: String
    var snapshot: Data
    var unitId: String
    var unitTitle: String
    var unitIndex: Int
    var state: String
    var completed: Int
    var total: Int
    var bytes: Int
    var error: String?
    var createdAt: Date

    init(key: String, mediaKey: String, snapshot: Data, unitId: String, unitTitle: String, unitIndex: Int,
         state: String, completed: Int, total: Int, bytes: Int, error: String?, createdAt: Date) {
        self.key = key
        self.mediaKey = mediaKey
        self.snapshot = snapshot
        self.unitId = unitId
        self.unitTitle = unitTitle
        self.unitIndex = unitIndex
        self.state = state
        self.completed = completed
        self.total = total
        self.bytes = bytes
        self.error = error
        self.createdAt = createdAt
    }
}

public enum DownloadState: String, Sendable, Codable {
    case queued, running, paused, failed, completed
}

public struct DownloadEntry: Identifiable, Hashable, Sendable {
    public var media: MediaSummary
    public var unit: MediaUnit
    public var state: DownloadState
    /// Pages (or bytes, for files) done and expected. `total` is 0 until known.
    public var completed: Int
    public var total: Int
    public var bytes: Int
    public var error: String?
    public var createdAt: Date

    public var id: UnitRef { unit.ref }
    public var fraction: Double { total > 0 ? Double(completed) / Double(total) : 0 }

    public init(media: MediaSummary, unit: MediaUnit, state: DownloadState = .queued, completed: Int = 0,
                total: Int = 0, bytes: Int = 0, error: String? = nil, createdAt: Date = .now) {
        self.media = media
        self.unit = unit
        self.state = state
        self.completed = completed
        self.total = total
        self.bytes = bytes
        self.error = error
        self.createdAt = createdAt
    }
}

extension LibraryStore {
    /// All downloads, oldest first, so queues run in the order they were added.
    public func downloads() -> [DownloadEntry] {
        _ = revision
        let descriptor = FetchDescriptor<DownloadRecord>(sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.unitIndex)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap(Self.entry)
    }

    public func downloads(of media: MediaRef) -> [DownloadEntry] {
        _ = revision
        let key = media.key
        let descriptor = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.mediaKey == key },
                                                         sortBy: [SortDescriptor(\.unitIndex)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap(Self.entry)
    }

    public func download(_ unit: UnitRef) -> DownloadEntry? {
        _ = revision
        return downloadRecord(unit.key).flatMap(Self.entry)
    }

    /// Inserts or replaces the record for `entry.unit`.
    public func saveDownload(_ entry: DownloadEntry) {
        if let record = downloadRecord(entry.unit.ref.key) {
            record.snapshot = SummarySnapshot.encode(entry.media)
            record.unitTitle = entry.unit.title
            record.unitIndex = entry.unit.index
            record.state = entry.state.rawValue
            record.completed = entry.completed
            record.total = entry.total
            record.bytes = entry.bytes
            record.error = entry.error
        } else {
            context.insert(DownloadRecord(key: entry.unit.ref.key, mediaKey: entry.media.ref.key,
                                          snapshot: SummarySnapshot.encode(entry.media), unitId: entry.unit.ref.id,
                                          unitTitle: entry.unit.title, unitIndex: entry.unit.index,
                                          state: entry.state.rawValue, completed: entry.completed, total: entry.total,
                                          bytes: entry.bytes, error: entry.error, createdAt: entry.createdAt))
        }
        save()
    }

    public func removeDownload(_ unit: UnitRef) {
        if let record = downloadRecord(unit.key) { context.delete(record) }
        save()
    }

    private func downloadRecord(_ key: String) -> DownloadRecord? {
        try? context.fetch(FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.key == key })).first
    }

    private static func entry(_ record: DownloadRecord) -> DownloadEntry? {
        guard let media = SummarySnapshot.decode(record.snapshot) else { return nil }
        let unit = MediaUnit(ref: UnitRef(media: media.ref, id: record.unitId), title: record.unitTitle, index: record.unitIndex)
        return DownloadEntry(media: media, unit: unit, state: DownloadState(rawValue: record.state) ?? .failed,
                             completed: record.completed, total: record.total, bytes: record.bytes,
                             error: record.error, createdAt: record.createdAt)
    }
}
