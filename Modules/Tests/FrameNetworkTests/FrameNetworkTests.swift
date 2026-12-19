import Foundation
import Testing
import FrameCore
@testable import FrameNetwork

struct MirrorSetTests {
    @Test func failsOverOnTransientErrors() async throws {
        let mirrors = MirrorSet(mirrors: ["a", "b", "c"])
        let value = try await mirrors.perform { mirror -> String in
            if mirror == "a" { throw URLError(.timedOut) }
            if mirror == "b" { throw HTTPStatusError(status: 503) }
            return mirror
        }
        #expect(value == "c")
        let state = await mirrors.state()
        #expect(state.current == "c")
        // a and b are cooling down, so c is tried first next time.
        #expect(await mirrors.candidates().first == "c")
    }

    @Test func stopsOnPermanentErrors() async {
        let mirrors = MirrorSet(mirrors: ["a", "b"])
        await #expect(throws: SourceError.self) {
            try await mirrors.perform { mirror -> String in
                #expect(mirror == "a")
                throw SourceError.notFound
            }
        }
    }

    @Test func emptySetNeedsConfig() async {
        let mirrors = MirrorSet()
        await #expect(throws: SourceError.needsConfig([])) {
            try await mirrors.perform { $0 }
        }
    }

    @Test func probePicksFastestWorkingMirror() async {
        let mirrors = MirrorSet(mirrors: ["slow", "dead", "fast"])
        let state = await mirrors.probe { mirror in
            switch mirror {
            case "dead": throw URLError(.cannotConnectToHost)
            case "slow": try await Task.sleep(for: .milliseconds(150))
            default: break
            }
        }
        #expect(state.current == "fast")
        #expect(state.endpoints.first { $0.id == "dead" }?.available == false)
        #expect(state.endpoints.first { $0.id == "slow" }?.available == true)
        #expect(await mirrors.candidates() == ["fast", "slow"])
    }

    @Test func pinnedMirrorComesFirst() async {
        let mirrors = MirrorSet(mirrors: ["a", "b"])
        await mirrors.select("b")
        #expect(await mirrors.candidates().first == "b")
        #expect(await mirrors.state().selected == "b")
        await mirrors.select(nil)
        #expect(await mirrors.state().isAutomatic)
    }
}

struct CookieJarTests {
    @Test func storesAndMatchesByDomainAndPath() throws {
        let jar = CookieJar()
        let url = URL(string: "https://www.example.com/app/login")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            "Set-Cookie": "session=abc; Domain=example.com; Path=/; Secure",
        ])!
        jar.store(from: response, for: url)
        #expect(jar.header(for: URL(string: "https://api.example.com/x")!) == "session=abc")
        #expect(jar.header(for: URL(string: "http://api.example.com/x")!) == nil)
        #expect(jar.header(for: URL(string: "https://other.com/")!) == nil)
        jar.clear()
        #expect(jar.isEmpty)
    }

    @Test func persistsToFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let cookie = try #require(HTTPCookie(properties: [
            .name: "t", .value: "1", .domain: "example.com", .path: "/",
            .expires: Date().addingTimeInterval(3600),
        ]))
        CookieJar(fileURL: file).store([cookie])
        #expect(CookieJar(fileURL: file).header(for: URL(string: "https://example.com/")!) == "t=1")
    }
}

struct RedactionTests {
    @Test func hidesQueryValuesAndSecrets() {
        let url = URL(string: "https://user:pw@api.example.com/path?token=secret&page=2")!
        let redacted = Redaction.url(url)
        #expect(!redacted.contains("secret"))
        #expect(!redacted.contains("pw"))
        #expect(redacted.contains("page=***"))
        let headers = Redaction.headers(["Cookie": "a=b", "token": "x", "Accept": "*/*"])
        #expect(headers == ["Cookie": "***", "token": "***", "Accept": "*/*"])
    }

    @Test func statusErrorsMapToSourceErrors() {
        #expect(HTTPStatusError(status: 404).sourceError == .notFound)
        #expect(HTTPStatusError(status: 503).isTransient)
        #expect(!HTTPStatusError(status: 403).isTransient)
        #expect(mapNetworkError(HTTPStatusError(status: 429)) as? SourceError == .rateLimited(retryAfter: nil))
    }
}
