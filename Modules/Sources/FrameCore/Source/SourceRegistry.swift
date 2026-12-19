import Foundation

/// All sources the app knows about, in display order. Built once by the app.
public final class SourceRegistry: Sendable {
    public let sources: [any MediaSource]

    public init(_ sources: [any MediaSource]) { self.sources = sources }

    public func source(_ id: SourceID) -> (any MediaSource)? {
        sources.first { $0.descriptor.id == id }
    }

    /// The source for `id`, or `SourceError.notFound`.
    public func require(_ id: SourceID) throws -> any MediaSource {
        guard let source = source(id) else { throw SourceError.notFound }
        return source
    }

    public var descriptors: [SourceDescriptor] { sources.map(\.descriptor) }
}
