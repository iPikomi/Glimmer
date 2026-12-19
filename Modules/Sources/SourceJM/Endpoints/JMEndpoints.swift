import Foundation
import Synchronization
import FrameCore
import FrameNetwork

/// API and image hosts for JM: discovered from the configured host-config URLs (or the
/// configured fallbacks), measured and failed over with `MirrorSet`.
final class JMEndpoints: Sendable {
    let api = MirrorSet()
    let images = MirrorSet(maxAttempts: 2)
    private let http: HTTPClient
    private let discovery = Mutex<Task<Void, Never>?>(nil)
    /// Image host each API endpoint announced, with when it was fetched.
    private let announced = Mutex<[String: (host: String, at: Date)]>([:])
    private static let imageHostTTL: TimeInterval = 60 * 60

    init(http: HTTPClient) { self.http = http }

    /// Forget everything; called when the configuration changes.
    func reset() {
        discovery.withLock { $0?.cancel(); $0 = nil }
        announced.withLock { $0.removeAll() }
    }

    /// Fills the API mirror list once: configured fallbacks first, then hosts from the
    /// first host-config URL that answers.
    func prepare(_ config: JMConfiguration) async {
        let task = discovery.withLock { task -> Task<Void, Never> in
            if let task { return task }
            let http = self.http, api = self.api, images = self.images
            let created = Task {
                await api.setMirrors(config.fallbackEndpoints)
                await images.setMirrors(config.imageHosts)
                guard !config.hostConfigURLs.isEmpty, let seed = config.hostConfigSeed else { return }
                if let hosts = await Self.discover(config.hostConfigURLs, seed: seed, http: http) {
                    await api.setMirrors(config.fallbackEndpoints + hosts)
                }
            }
            task = created
            return created
        }
        await task.value
    }

    static func discover(_ urls: [URL], seed: String, http: HTTPClient) async -> [String]? {
        await withTaskGroup(of: [String]?.self) { group in
            for url in urls {
                group.addTask {
                    var request = URLRequest(url: url, timeoutInterval: 15)
                    request.setValue("text/plain,*/*", forHTTPHeaderField: "Accept")
                    guard let body = try? await http.data(for: request).0,
                          let text = String(data: body, encoding: .utf8) else { return nil }
                    return try? decodeHostConfig(text, seed: seed)
                }
            }
            for await hosts in group {
                if let hosts, !hosts.isEmpty {
                    group.cancelAll()
                    return hosts
                }
            }
            return nil
        }
    }

    /// Decrypts the host-config document: Base64 AES-ECB keyed by `md5(seed)`, containing
    /// `{"Server": ["host", ...]}`.
    static func decodeHostConfig(_ body: String, seed: String) throws -> [String] {
        let plain = try JMCipher.decrypt(base64: body, key: md5Hex(seed))
        let hosts = try JSON(data: plain)["Server"].strings.compactMap(JMConfiguration.normalizeOrigin)
        guard !hosts.isEmpty else { throw SourceError.parsing("线路配置里没有可用域名") }
        return hosts
    }

    // MARK: Image hosts

    /// The image host to use now: one announced by an API endpoint, else a configured one.
    func imageHost(_ config: JMConfiguration) async throws -> String {
        await prepare(config)
        if let host = await images.candidates().first, isFresh(host) || config.imageHosts.contains(host) {
            return host
        }
        do {
            let host = try await api.perform { endpoint in
                try await self.fetchImageHost(endpoint: endpoint, config: config)
            }
            await images.setMirrors([host] + (await images.all).filter { $0 != host })
            return host
        } catch {
            if let host = await images.candidates().first { return host }
            if error is CancellationError { throw error }
            if let error = error as? SourceError, case .needsConfig = error { throw SourceError.needsConfig([JMConfiguration.Key.imageHosts]) }
            throw mapNetworkError(error)
        }
    }

    private func isFresh(_ host: String) -> Bool {
        announced.withLock { entries in
            entries.values.contains { $0.host == host && Date().timeIntervalSince($0.at) < Self.imageHostTTL }
        }
    }

    /// Calls `/setting` on `endpoint` and returns the image host it announces.
    func fetchImageHost(endpoint: String, config: JMConfiguration) async throws -> String {
        let signer = config.signer
        let signature = signer.setting()
        guard var components = URLComponents(string: endpoint + "/setting") else { throw SourceError.parsing("域名无效") }
        components.queryItems = [URLQueryItem(name: "app_img_shunt", value: "1"), URLQueryItem(name: "t", value: signature.ts)]
        var request = URLRequest(url: components.url!, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(signature.token, forHTTPHeaderField: "token")
        request.setValue(signature.tokenParam, forHTTPHeaderField: "tokenparam")
        request.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")
        let body: Data
        do {
            body = try await http.data(for: request, retries: 0).0
        } catch let error as HTTPStatusError {
            throw JMEnvelope.httpError(status: error.status, body: error.body)
        }
        let keys = [config.apiSecret, config.settingSecretAlt].compactMap { $0 }.map { signer.responseKey(ts: signature.ts, seed: $0) }
        let data = try JMEnvelope.decode(body, keys: keys)
        guard let host = JMConfiguration.normalizeOrigin(try JSON(data: data)["img_host"].string, allowHTTP: true) else {
            throw SourceError.parsing("接口没有返回图片域名")
        }
        announced.withLock { $0[endpoint] = (host, Date()) }
        return host
    }

    /// Measures every API endpoint through `/setting`, then rebuilds the image host list
    /// from what the working endpoints announce.
    func probe(_ config: JMConfiguration) async -> EndpointState {
        await prepare(config)
        let state = await api.probe { endpoint in
            _ = try await self.fetchImageHost(endpoint: endpoint, config: config)
        }
        let hosts = announced.withLock { entries in
            state.endpoints.filter { $0.available == true }
                .sorted { ($0.latency ?? .seconds(999)) < ($1.latency ?? .seconds(999)) }
                .compactMap { entries[$0.id]?.host }
        }
        await images.setMirrors(hosts + config.imageHosts)
        return state
    }
}
