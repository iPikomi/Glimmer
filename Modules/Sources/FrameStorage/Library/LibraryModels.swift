import Foundation
import SwiftData
import FrameCore

/// A favorite on this device. Keyed by `MediaRef.key`, with a summary snapshot so it shows
/// offline and whichever source it came from.
@Model
final class FavoriteRecord {
    @Attribute(.unique) var key: String
    var snapshot: Data
    var addedAt: Date

    init(key: String, snapshot: Data, addedAt: Date) {
        self.key = key
        self.snapshot = snapshot
        self.addedAt = addedAt
    }
}

/// Last position in a work: which unit and where in it.
@Model
final class HistoryRecord {
    @Attribute(.unique) var key: String
    var snapshot: Data
    var unitId: String
    var unitIndex: Int
    var unitTitle: String
    var position: Data
    var updatedAt: Date

    init(key: String, snapshot: Data, unitId: String, unitIndex: Int, unitTitle: String, position: Data, updatedAt: Date) {
        self.key = key
        self.snapshot = snapshot
        self.unitId = unitId
        self.unitIndex = unitIndex
        self.unitTitle = unitTitle
        self.position = position
        self.updatedAt = updatedAt
    }
}

/// Codable copy of a `MediaSummary`. Image transforms are not stored: covers never need one.
struct SummarySnapshot: Codable {
    var source: String
    var kind: MediaKind
    var id: String
    var title: String
    var subtitle: String?
    var coverURL: URL?
    var coverProvider: SourceID?
    var coverHeaders: [String: String]?
    var badges: [String]
    /// Missing in records saved before shapes existed; then the kind's default applies.
    var coverShape: CoverShape?
    var cornerLabel: String?

    init(_ media: MediaSummary) {
        source = media.ref.source.rawValue
        kind = media.ref.kind
        id = media.ref.id
        title = media.title
        subtitle = media.subtitle
        coverURL = media.cover?.url
        coverProvider = media.cover?.provider
        coverHeaders = media.cover?.headers
        badges = media.badges
        coverShape = media.coverShape
        cornerLabel = media.cornerLabel
    }

    var summary: MediaSummary {
        MediaSummary(ref: MediaRef(source: SourceID(source), kind: kind, id: id), title: title, subtitle: subtitle,
                     cover: coverURL.map { ImageRequest(url: $0, headers: coverHeaders ?? [:], provider: coverProvider) }, badges: badges,
                     coverShape: coverShape, cornerLabel: cornerLabel)
    }

    static func encode(_ media: MediaSummary) -> Data {
        (try? JSONEncoder().encode(SummarySnapshot(media))) ?? Data()
    }

    static func decode(_ data: Data) -> MediaSummary? {
        (try? JSONDecoder().decode(SummarySnapshot.self, from: data))?.summary
    }
}
