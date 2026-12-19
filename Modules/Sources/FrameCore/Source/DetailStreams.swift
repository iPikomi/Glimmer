import Foundation

/// The watch page already contains the links. Hand them off once, so a retry
/// (including a downloader's 403 retry) still fetches fresh signed URLs.
public actor DetailStreams {
    public init() {}

    private var entry: (unit: UnitRef, streams: VideoStreams, until: Date)?

    public func store(_ streams: VideoStreams, for unit: UnitRef, now: Date = .now) {
        entry = (unit, streams, now.addingTimeInterval(60))
    }

    public func take(for unit: UnitRef, now: Date = .now) -> VideoStreams? {
        guard let entry, entry.unit == unit else { return nil }
        self.entry = nil
        guard now < entry.until, !entry.streams.variants.isEmpty,
              entry.streams.variants.allSatisfy({ ($0.expiresAt ?? .distantFuture).timeIntervalSince(now) > 30 })
        else { return nil }
        return entry.streams
    }
}
