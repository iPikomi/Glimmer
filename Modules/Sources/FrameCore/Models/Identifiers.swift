import Foundation

/// Identifies a content source, for example `"jm"`.
public struct SourceID: Hashable, Codable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case comic, video, article
}

/// Globally identifies a work. Favorites, history and downloads are keyed by it.
public struct MediaRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let source: SourceID
    public let kind: MediaKind
    /// The source's own id.
    public let id: String

    public init(source: SourceID, kind: MediaKind, id: String) {
        self.source = source
        self.kind = kind
        self.id = id
    }

    /// Stable string form, `source:kind:id`, used as a storage key.
    public var key: String { "\(source.rawValue):\(kind.rawValue):\(id)" }
    public var description: String { key }
}

/// One unit inside a work: a comic chapter or a video episode.
public struct UnitRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let media: MediaRef
    public let id: String

    public init(media: MediaRef, id: String) {
        self.media = media
        self.id = id
    }

    public var key: String { "\(media.key):\(id)" }
    public var description: String { key }
}
