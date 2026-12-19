import Foundation
import FrameCore
import FrameNetwork
import Testing
@testable import SourceChigua

private actor StubOrigins {
    var requests: [String: Int] = [:]
    let home = """
    <link rel="canonical" href="https://51cg1.com/">
    <a href="/archives/42/"><div class="post-card"><h2 class="post-card-title">样本</h2></div></a>
    """
    func fetch(_ host: String, _ path: String, _ probe: Bool) async throws -> String {
        requests[host + path, default: 0] += 1
        if !probe {
            if path == "/missing/" { throw HTTPStatusError(status: 404, body: Data()) }
            if host == "www.kpvfwcyzz.cc" { throw URLError(.timedOut) }
            if host == "51cg1.com" { return "<html>跳转页</html>" }
            return host
        }
        switch host {
        case "cg51.com":
            return #"<a href="https://invalid.example">推广</a><a data-entry-key="main" href="https://51cg1.com">主站</a>"#
        case "chigua.com":
            try await Task.sleep(for: .milliseconds(75))
            return home
        case "www.kpvfwcyzz.cc":
            return home
        case "51cg1.com":
            try await Task.sleep(for: .milliseconds(40))
            return home
        case "cgicg24.com": throw URLError(.timedOut)
        case "cgicg25.com": return #"<a href="https://invalid.example/" target="_self">错误入口</a>"#
        default:
            return #"<html><body><a id="go"href="https://www.kpvfwcyzz.cc/"target="_self">加载中...</a></body></html>"#
        }
    }
    func count(_ key: String) -> Int { requests[key, default: 0] }
}

struct ChiguaRoutesTests {
    @Test func oneCheckPerTargetAndFullRoundSelection() async throws {
        let stub = StubOrigins()
        let routes = ChiguaRoutes(fetch: stub.fetch)
        async let first = routes.endpoints()
        async let second = routes.endpoints()
        let (a, b) = await (first, second)
        #expect(a.endpoints.count == 8)
        #expect(a.current == "51cgo38.com")
        #expect(a.current == b.current)
        #expect(a.endpoints.filter { $0.available == true }.count == 6)
        #expect(a.endpoints.filter { $0.destination == "www.kpvfwcyzz.cc" }.count == 4)
        #expect(await stub.count("www.kpvfwcyzz.cc/") == 1)
        #expect(await stub.count("invalid.example/") == 0)
        let pinned = try await routes.select("cg51.com")
        #expect(pinned.current == "cg51.com")
        let retested = await routes.endpoints(force: true)
        #expect(retested.current == pinned.current)
        #expect(await stub.count("www.kpvfwcyzz.cc/") == 2)
        #expect(try await routes.select(nil).current == "51cgo38.com")
        await #expect(throws: SourceError.self) { try await routes.select("unknown.example") }
        await #expect(throws: SourceError.self) { try await routes.select("cgicg25.com") }
    }

    @Test func automaticProbeSkipsFailedTargetsAndRejectsFalseSuccess() async throws {
        let stub = StubOrigins()
        let routes = ChiguaRoutes(fetch: stub.fetch)
        let front = try await routes.load("/") { $0 }
        #expect(front.contains("post-card-title"))
        let first = await routes.endpoints()
        #expect(first.isAutomatic)
        #expect(await stub.count("www.kpvfwcyzz.cc/") == 1)
        await #expect(throws: SourceError.notFound) { try await routes.load("/missing/") { $0 } }
        #expect(await routes.endpoints().current == first.current)
        let host = try await routes.load("/next/") { html in
            guard !html.contains("<html>") else { throw SourceError.parsing("无效页面") }
            return html
        }
        #expect(host == "chigua.com")
        #expect(await stub.count("www.kpvfwcyzz.cc/next/") == 1)
        let state = await routes.endpoints()
        #expect(state.current == "chigua.com")
        #expect(state.endpoints.filter { $0.available == true }.count == 1)
    }

    @Test func twoHopsShareOneOriginAndCyclesFailClosed() async throws {
        let routes = ChiguaRoutes { host, _, _ in
            switch host {
            case "51cg1.com":
                return """
                <link rel="canonical" href="https://51cg1.com/">
                <a href="/archives/42/"><div class="post-card"><h2 class="post-card-title">样本</h2></div></a>
                """
            case "cg51.com", "www.kpvfwcyzz.cc":
                return #"<a data-entry-key="main" href="https://51cg1.com/">主站</a>"#
            case "cgicg24.com":
                return #"<a target="_self" href="https://cgicg25.com/">跳转</a>"#
            case "cgicg25.com":
                return #"<a target="_self" href="https://cgicg24.com/">跳转</a>"#
            default:
                return #"<a target="_self" href="https://www.kpvfwcyzz.cc/">跳转</a>"#
            }
        }
        let state = await routes.endpoints()
        let good = state.endpoints.filter { $0.available == true }
        #expect(good.count == 6)
        #expect(Set(good.compactMap(\.destination)) == ["51cg1.com"])
        #expect(Set(good.compactMap(\.latency)).count == 1)
    }

    @Test func firstSuccessDoesNotWaitForTheSlowestEntry() async throws {
        let gate = SlowEntry()
        let routes = ChiguaRoutes { host, _, _ in
            if host == "cg51.com" { await gate.wait() }
            guard host == "chigua.com" else { throw URLError(.timedOut) }
            return """
            <link rel="canonical" href="https://51cg1.com/">
            <a href="/archives/42/"><div class="post-card"><h2 class="post-card-title">样本</h2></div></a>
            """
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(3))
            await gate.release()
        }
        let html = try await routes.load("/") { $0 }
        #expect(html.contains("post-card-title"))
        #expect(await !gate.released)
        timeout.cancel()
        await gate.release()
        #expect(await routes.endpoints().current == "chigua.com")
    }

    @Test func pageNoHostCanParseKeepsRoutesAvailable() async throws {
        let routes = ChiguaRoutes { host, _, probe in
            guard probe else { return host }
            return """
            <link rel="canonical" href="https://chigua.com/">
            <a href="/archives/42/"><div class="post-card"><h2 class="post-card-title">样本</h2></div></a>
            """
        }
        let before = await routes.endpoints()
        let working = before.endpoints.filter { $0.available == true }.count
        #expect(working == ChiguaRoutes.entries.count)
        await #expect(throws: SourceError.self) {
            try await routes.load("/archives/1/") { _ -> String in throw SourceError.parsing("正文为空") }
        }
        let after = await routes.endpoints()
        #expect(after.current == before.current)
        #expect(after.endpoints.filter { $0.available == true }.count == working)
    }

    @Test func rejectsUnexpectedDestinations() throws {
        for candidate in ["http://chigua.com/", "https://localhost/", "https://127.0.0.1/",
                          "https://chigua.com:4000/", "https://x.urwlmwryc.cc/track",
                          "https://x.urwlmwryc.cc.invalid.example/", "https://fake@51cg1.com/"] {
            #expect(throws: SourceError.self) { try ChiguaRoutes.target(candidate) }
        }
        #expect(try ChiguaRoutes.target("https://q5my3.urwlmwryc.cc/") == "q5my3.urwlmwryc.cc")
    }
}

private actor SlowEntry {
    private(set) var released = false
    private var waiter: CheckedContinuation<Void, Never>?

    func wait() async {
        if !released { await withCheckedContinuation { waiter = $0 } }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
