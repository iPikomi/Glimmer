import Foundation
import FrameCore
import SwiftData

public struct SavedCreator: Codable, Identifiable, Sendable {
    public let source: SourceID
    public let key: String
    public let works: ListQuery
    public var id: String { "\(source.rawValue):\(key)" }

    public init(source: SourceID, key: String, works: ListQuery) {
        self.source = source
        self.key = key
        self.works = works
    }
}

@Model
final class CreatorFavoriteRecord {
    @Attribute(.unique) var key: String
    var snapshot: Data
    var addedAt: Date

    init(key: String, snapshot: Data) {
        self.key = key
        self.snapshot = snapshot
        self.addedAt = .now
    }
}

extension LibraryStore {
    public func savedCreators() -> [SavedCreator] {
        _ = revision
        let descriptor = FetchDescriptor<CreatorFavoriteRecord>(sortBy: [SortDescriptor(\.addedAt, order: .reverse)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap {
            try? JSONDecoder().decode(SavedCreator.self, from: $0.snapshot)
        }
    }

    private func creatorRecord(_ key: String) -> CreatorFavoriteRecord? {
        _ = revision
        return try? context.fetch(FetchDescriptor<CreatorFavoriteRecord>(predicate: #Predicate { $0.key == key })).first
    }

    public func isSaved(_ creator: SavedCreator) -> Bool { creatorRecord(creator.id) != nil }

    public func setSaved(_ creator: SavedCreator, _ saved: Bool) {
        if let existing = creatorRecord(creator.id) {
            guard !saved else { return }
            context.delete(existing)
        } else if saved, let data = try? JSONEncoder().encode(creator) {
            context.insert(CreatorFavoriteRecord(key: creator.id, snapshot: data))
        }
        save()
    }
}
