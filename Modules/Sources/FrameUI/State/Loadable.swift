import Foundation
import FrameCore

/// State of a value loaded asynchronously.
public enum Loadable<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(SourceError)

    public var value: Value? {
        if case .loaded(let value) = self { value } else { nil }
    }

    public var error: SourceError? {
        if case .failed(let error) = self { error } else { nil }
    }

    public var isLoading: Bool {
        if case .loading = self { true } else { false }
    }

    /// Converts any error to `.failed`, mapping it to `SourceError`.
    public static func failure(_ error: any Error) -> Loadable {
        .failed(SourceError.from(error) as? SourceError ?? .site(error.localizedDescription))
    }
}

extension Loadable: Sendable where Value: Sendable {}
