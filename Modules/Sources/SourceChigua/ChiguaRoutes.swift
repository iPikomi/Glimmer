import Foundation
import FrameCore
import FrameNetwork
import SwiftSoup

/// Entry names are stable settings IDs. Several may advertise the same
/// temporary origin, so timing, requests and failure handling use the origin.
actor ChiguaRoutes {
    static let entries = ["chigua.com", "51cgo38.com", "51cge39.com", "51cgf39.com",
                          "cg51.com", "51cgf38.com", "cgicg24.com", "cgicg25.com"]

    static func trusted(_ host: String) -> Bool {
        if entries.contains(host) || host == "51cg1.com" { return true }
        return host.wholeMatch(of: #/[a-z0-9-]{1,63}\.(kpvfwcyzz|gmkocvzz|urwlmwryc|ryaemqwqi|oadmlqqcp)\.cc/#) != nil
    }

    static func target(_ value: String) throws -> String {
        guard let url = URL(string: value), url.scheme == "https",
              let host = url.host?.lowercased(), trusted(host),
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/" else {
            throw SourceError.site("未验证的跳转地址")
        }
        return host
    }

    /// Only recognize the simple entry shell or the relay's explicit main link.
    /// Never execute navigation scripts or use arbitrary links from the page.
    static func destination(_ html: String, from host: String) throws -> String? {
        if html.contains("post-card-title") { return nil }
        let relay = html.contains("data-entry-key")
        guard relay || html.utf8.count < 2048 else { throw SourceError.site("未识别的线路页面") }
        let selector = relay ? "a[data-entry-key=main][href]" : "body > a[target=_self][href]"
        let links = try SwiftSoup.parse(html).select(selector).array()
        guard links.count == 1 else { throw SourceError.site("未找到内容站入口") }
        let next = try target(links[0].attr("href"))
        guard next != host else { throw SourceError.site("线路循环跳转") }
        return next
    }

    typealias Fetch = @Sendable (_ host: String, _ path: String, _ probe: Bool) async throws -> String
    private let fetch: Fetch
    private var status: [String: EndpointStatus] = [:]
    private var selected: String?
    private var probeTask: Task<Void, Never>?
    private var failuresDuringProbe: [String: String] = [:]
    private var refreshAfter = ContinuousClock.now
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var firstPage: (host: String, html: String, until: ContinuousClock.Instant)?

    init(fetch: @escaping Fetch) { self.fetch = fetch }

    init(http: HTTPClient) {
        fetch = { host, path, probe in
            guard Self.trusted(host), let url = URL(string: "https://" + host + path),
                  url.host == host else { throw SourceError.notFound }
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: probe ? 5 : 10)
            // Anonymous pages only. Prevent URLSession from silently following
            // an unvalidated destination or forwarding a search to another site.
            let (data, response) = try await http.session.data(for: request, delegate: NoRedirect())
            guard let response = response as? HTTPURLResponse, response.url == url else {
                throw SourceError.site("线路地址不匹配")
            }
            guard (200..<300).contains(response.statusCode) else {
                throw HTTPStatusError(status: response.statusCode, body: Data())
            }
            return String(decoding: data, as: UTF8.self)
        }
    }

    private var best: EndpointStatus? {
        if let selected, let line = status[selected], line.available == true { return line }
        return Self.entries.compactMap { status[$0] }.filter { $0.available == true }
            .min { ($0.latency ?? .seconds(60)) < ($1.latency ?? .seconds(60)) }
    }

    var origin: URL {
        get async {
            startProbe()
            await waitForFirst()
            if let host = best?.destination, let url = URL(string: "https://\(host)/") { return url }
            return ChiguaSource.root
        }
    }

    private var state: EndpointState {
        EndpointState(current: best?.id, selected: selected,
                      endpoints: Self.entries.map { status[$0] ?? EndpointStatus(id: $0) })
    }

    func select(_ id: String?) async throws -> EndpointState {
        if let id, !Self.entries.contains(id) { throw SourceError.notFound }
        _ = await endpoints()
        if let id, status[id]?.available != true { throw SourceError.site("该入口暂不可用，请重新测速") }
        selected = id
        return state
    }

    func endpoints(force: Bool = false) async -> EndpointState {
        startProbe(force: force)
        await probeTask?.value
        return state
    }

    private func startProbe(force: Bool = false) {
        guard probeTask == nil, force || .now >= refreshAfter else { return }
        failuresDuringProbe.removeAll()
        let round = ProbeRound(fetch: fetch)
        probeTask = Task {
            await withTaskGroup(of: Measurement.self) { group in
                for entry in Self.entries {
                    group.addTask { await round.measure(entry) }
                }
                for await result in group {
                    // A request can fail after the first alias reports success
                    // but before a slower alias resolves to that same host.
                    if let host = result.line.destination, let failure = failuresDuringProbe[host] {
                        var failed = result.line
                        failed.available = false
                        failed.error = failure
                        status[failed.id] = failed
                        continue
                    }
                    status[result.line.id] = result.line
                    if let html = result.html, let host = result.line.destination, best?.destination == host {
                        firstPage = (host, html, .now.advanced(by: .seconds(10)))
                    }
                    if best != nil { wakeWaiters() }
                }
            }
            refreshAfter = .now.advanced(by: best == nil || !failuresDuringProbe.isEmpty ? .seconds(30) : .seconds(900))
            probeTask = nil
            wakeWaiters()
        }
    }

    private func waitForFirst() async {
        if best == nil, probeTask != nil {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private func wakeWaiters() {
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }

    func load<T: Sendable>(_ path: String, parse: @Sendable (String) throws -> T) async throws -> T {
        startProbe()
        var tried = Set<String>()
        var last: (any Error)?
        // A page that no host can parse is a problem with that page, not with
        // the routes. Only disable these hosts once another one succeeds.
        var unparsed: [String: String] = [:]
        while true {
            await waitForFirst()
            // A slower line may still report while this one is being tried.
            while candidate(excluding: tried) == nil, probeTask != nil {
                await withCheckedContinuation { waiters.append($0) }
            }
            try Task.checkCancellation()
            guard let host = candidate(excluding: tried) else {
                throw last ?? SourceError.site("掠影暂无可用线路，请稍后重新测速")
            }
            tried.insert(host)
            do {
                let html: String
                if path == "/", let cached = firstPage, cached.host == host, .now < cached.until {
                    firstPage = nil
                    html = cached.html
                } else {
                    html = try await fetch(host, path, false)
                }
                try Task.checkCancellation()
                let value: T
                do { value = try parse(html) } catch {
                    if error is CancellationError { throw error }
                    let mapped = mapNetworkError(error)
                    last = mapped
                    unparsed[host] = SourceError.message(mapped)
                    continue
                }
                for (failed, message) in unparsed { markFailed(failed, message: message) }
                return value
            } catch {
                try Task.checkCancellation()
                if let http = error as? HTTPStatusError, http.status == 404 { throw SourceError.notFound }
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                let mapped = mapNetworkError(error)
                last = mapped
                markFailed(host, message: SourceError.message(mapped))
            }
        }
    }

    /// The preferred line first, then the fastest other host not tried yet.
    private func candidate(excluding tried: Set<String>) -> String? {
        if let host = best?.destination, !tried.contains(host) { return host }
        return Self.entries.compactMap { status[$0] }
            .filter { $0.available == true && !tried.contains($0.destination ?? "") }
            .min { ($0.latency ?? .seconds(60)) < ($1.latency ?? .seconds(60)) }?
            .destination
    }

    private func markFailed(_ host: String, message: String) {
        if probeTask != nil { failuresDuringProbe[host] = message }
        // Do not retry through another alias pointing to the same failing server.
        for id in Self.entries where status[id]?.destination == host {
            status[id]?.available = false
            status[id]?.error = message
        }
        refreshAfter = min(refreshAfter, .now.advanced(by: .seconds(30)))
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

private struct Measurement: Sendable {
    var line: EndpointStatus
    var html: String?
}

/// Share a single timed GET per host within a round, including failed requests.
private actor ProbeRound {
    let fetch: ChiguaRoutes.Fetch
    private enum Home: Sendable {
        case relay(String)
        case content(String, Duration)
    }
    private var requests: [String: Task<Home, any Error>] = [:]
    init(fetch: @escaping ChiguaRoutes.Fetch) { self.fetch = fetch }

    private func home(_ host: String) async throws -> Home {
        if let request = requests[host] { return try await request.value }
        // Parsing another page on this actor must not inflate the measured
        // latency while an HTTP response waits to resume.
        let task = Task.detached { [fetch] () throws -> Home in
            let start = ContinuousClock.now
            let html = try await fetch(host, "/", true)
            let latency = start.duration(to: .now)
            if let next = try ChiguaRoutes.destination(html, from: host) { return .relay(next) }
            _ = try ChiguaParser.listing(html, prefix: "/page/", number: 1, verifyOrigin: true)
            return .content(html, latency)
        }
        requests[host] = task
        return try await task.value
    }

    func measure(_ entry: String) async -> Measurement {
        var line = EndpointStatus(id: entry)
        do {
            var host = entry
            var visited = Set<String>()
            // An entry may lead to a relay directory before reaching the site.
            while visited.count < 3, visited.insert(host).inserted {
                line.destination = host
                switch try await home(host) {
                case let .relay(next):
                    host = next
                case let .content(html, latency):
                    line.latency = latency
                    line.available = true
                    return Measurement(line: line, html: html)
                }
            }
            throw SourceError.site("线路循环或跳转次数过多")
        } catch {
            line.available = false
            line.error = SourceError.message(mapNetworkError(error))
            return Measurement(line: line)
        }
    }
}
