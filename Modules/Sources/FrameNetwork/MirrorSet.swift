import Foundation
import FrameCore

/// A set of interchangeable hosts for one service: measures them, remembers which work,
/// and fails over to the next one when a request fails for network reasons.
public actor MirrorSet {
    struct Health {
        var available: Bool?
        var latency: Duration?
        var error: String?
        var coolingUntil: ContinuousClock.Instant?
    }

    public let maxAttempts: Int
    public let cooldown: Duration
    public let probeConcurrency: Int

    private(set) var mirrors: [String]
    private var current: String?
    private var selected: String?
    private var health: [String: Health] = [:]
    private let clock = ContinuousClock()

    public init(mirrors: [String] = [], maxAttempts: Int = 4, cooldown: Duration = .seconds(60), probeConcurrency: Int = 6) {
        self.mirrors = Self.unique(mirrors)
        self.maxAttempts = maxAttempts
        self.cooldown = cooldown
        self.probeConcurrency = probeConcurrency
        current = self.mirrors.first
    }

    /// Replaces the list (for example after discovery). Keeps health of mirrors still present.
    public func setMirrors(_ list: [String]) {
        mirrors = Self.unique(list)
        health = health.filter { mirrors.contains($0.key) }
        if let current, mirrors.contains(current) { return }
        current = mirrors.first
    }

    public var all: [String] { mirrors }
    public var isEmpty: Bool { mirrors.isEmpty }

    /// Pins one mirror; nil returns to automatic choice.
    public func select(_ mirror: String?) {
        selected = mirror
        if let mirror {
            if !mirrors.contains(mirror) { mirrors.append(mirror) }
            current = mirror
        }
    }

    public func state() -> EndpointState {
        EndpointState(current: current, selected: selected, endpoints: mirrors.map { mirror in
            let health = health[mirror]
            return EndpointStatus(id: mirror, available: health?.available, latency: health?.latency, error: health?.error)
        })
    }

    /// Order to try mirrors in: the pinned one, the current one, the fastest known-good ones, the rest.
    /// Mirrors that failed recently are skipped while they cool down.
    public func candidates() -> [String] {
        var list: [String] = []
        func add(_ mirror: String?) {
            if let mirror, !list.contains(mirror) { list.append(mirror) }
        }
        if let selected, health[selected]?.available != false { add(selected) }
        add(current)
        let good = mirrors.filter { health[$0]?.available == true }
            .sorted { (health[$0]?.latency ?? .seconds(999)) < (health[$1]?.latency ?? .seconds(999)) }
        good.forEach(add)
        mirrors.filter { health[$0]?.available != false }.forEach(add)
        let now = clock.now
        let ready = list.filter { mirror in
            guard let until = health[mirror]?.coolingUntil else { return true }
            return until <= now
        }
        // If everything is cooling down, try anyway rather than fail without a request.
        return ready.isEmpty ? Array(list.prefix(1)) + mirrors.filter { !list.contains($0) } : ready
    }

    /// Runs `operation` against mirrors in order until one succeeds or fails with a
    /// non-transient error.
    public func perform<T: Sendable>(_ operation: @Sendable (String) async throws -> T) async throws -> T {
        let candidates = candidates()
        guard !candidates.isEmpty else { throw SourceError.needsConfig([]) }
        var lastError: (any Error)?
        for mirror in candidates.prefix(maxAttempts) {
            let started = clock.now
            do {
                let value = try await operation(mirror)
                reportSuccess(mirror, latency: clock.now - started)
                return value
            } catch {
                try Task.checkCancellation()
                guard isTransientNetworkError(error) else { throw error }
                reportFailure(mirror, error)
                lastError = error
            }
        }
        throw lastError ?? SourceError.offline
    }

    /// Checks every mirror with `check` (concurrently) and switches to the fastest working one
    /// unless a mirror is pinned.
    public func probe(_ check: @escaping @Sendable (String) async throws -> Void) async -> EndpointState {
        let mirrors = self.mirrors
        let limit = probeConcurrency
        let results = await withTaskGroup(of: (String, Result<Duration, any Error>).self) { group in
            var iterator = mirrors.makeIterator()
            var results: [(String, Result<Duration, any Error>)] = []
            func addNext() -> Bool {
                guard let mirror = iterator.next() else { return false }
                group.addTask {
                    let clock = ContinuousClock()
                    let started = clock.now
                    do {
                        try await check(mirror)
                        return (mirror, .success(clock.now - started))
                    } catch {
                        return (mirror, .failure(error))
                    }
                }
                return true
            }
            for _ in 0..<limit where addNext() {}
            while let result = await group.next() {
                results.append(result)
                _ = addNext()
            }
            return results
        }
        for (mirror, result) in results {
            switch result {
            case .success(let latency):
                health[mirror] = Health(available: true, latency: latency)
            case .failure(let error):
                health[mirror] = Health(available: false, error: Self.describe(error))
            }
        }
        if selected == nil,
           let fastest = mirrors.filter({ health[$0]?.available == true })
               .min(by: { (health[$0]?.latency ?? .seconds(999)) < (health[$1]?.latency ?? .seconds(999)) }) {
            current = fastest
        }
        return state()
    }

    private func reportSuccess(_ mirror: String, latency: Duration) {
        current = mirror
        var entry = health[mirror] ?? Health()
        entry.available = true
        entry.latency = latency
        entry.error = nil
        entry.coolingUntil = nil
        health[mirror] = entry
    }

    private func reportFailure(_ mirror: String, _ error: any Error) {
        var entry = health[mirror] ?? Health()
        entry.error = Self.describe(error)
        entry.coolingUntil = clock.now + cooldown
        health[mirror] = entry
        if current == mirror, selected != mirror {
            current = mirrors.first { $0 != mirror && health[$0]?.coolingUntil == nil }
        }
    }

    private static func describe(_ error: any Error) -> String {
        (mapNetworkError(error) as? LocalizedError)?.errorDescription ?? String(describing: error)
    }

    private static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
