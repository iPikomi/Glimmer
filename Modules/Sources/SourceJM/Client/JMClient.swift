import Foundation
import Synchronization
import FrameCore
import FrameNetwork

/// Signed, encrypted requests to the JM app API with endpoint failover.
final class JMClient: Sendable {
    let http: HTTPClient
    let endpoints: JMEndpoints
    private let state = Mutex<State>(State())

    struct State {
        var configuration: JMConfiguration?
        var token: String?
        var userId: String?
        var account: AccountState?
    }

    init(http: HTTPClient) {
        self.http = http
        endpoints = JMEndpoints(http: http)
    }

    func configure(_ configuration: JMConfiguration?) {
        let changed = state.withLock { state -> Bool in
            defer { state.configuration = configuration }
            return state.configuration != configuration
        }
        if changed { endpoints.reset() }
    }

    var isConfigured: Bool { state.withLock { $0.configuration != nil } }

    func configuration() throws -> JMConfiguration {
        guard let configuration = state.withLock({ $0.configuration }) else { throw SourceError.needsConfig([]) }
        return configuration
    }

    var token: String? {
        get { state.withLock { $0.token } }
    }

    func setToken(_ token: String?) { state.withLock { $0.token = token } }

    var userId: String? { state.withLock { $0.userId } }

    func accountState() -> AccountState? { state.withLock { $0.account } }
    func setAccountState(_ account: AccountState?) { state.withLock { $0.account = account } }

    /// Stores the session from a login, or clears it.
    func setSession(token: String?, userId: String?) {
        state.withLock {
            $0.token = token
            $0.userId = userId
        }
    }

    /// GET `path` and return the decoded `data` JSON.
    func get(_ path: String, query: [String: String] = [:]) async throws -> JSON {
        try await send(path, method: "GET", query: query, form: nil)
    }

    /// POST a form to `path` and return the decoded `data` JSON.
    func post(_ path: String, form: [String: String], query: [String: String] = [:]) async throws -> JSON {
        try await send(path, method: "POST", query: query, form: form)
    }

    private func send(_ path: String, method: String, query: [String: String], form: [String: String]?) async throws -> JSON {
        let configuration = try configuration()
        await endpoints.prepare(configuration)
        let token = self.token
        let http = self.http
        do {
            let data = try await endpoints.api.perform { endpoint -> Data in
                let signature = configuration.signer.request()
                let request = try Self.makeRequest(endpoint: endpoint, path: path, method: method, query: query, form: form,
                                                   signature: signature, configuration: configuration, token: token)
                let body: Data
                do {
                    body = try await http.data(for: request, retries: 0).0
                } catch let error as HTTPStatusError {
                    throw JMEnvelope.httpError(status: error.status, body: error.body)
                }
                return try JMEnvelope.decode(body, keys: [configuration.signer.responseKey(ts: signature.ts)])
            }
            return try JSON(data: data)
        } catch {
            throw mapNetworkError(error)
        }
    }

    static func makeRequest(endpoint: String, path: String, method: String, query: [String: String], form: [String: String]?,
                            signature: JMSigner.Signature, configuration: JMConfiguration, token: String?) throws -> URLRequest {
        guard var components = URLComponents(string: endpoint + "/" + path) else { throw SourceError.parsing("域名无效") }
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw SourceError.parsing("请求地址无效") }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(signature.token, forHTTPHeaderField: "token")
        request.setValue(signature.tokenParam, forHTTPHeaderField: "tokenparam")
        request.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let form {
            var body = URLComponents()
            body.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpBody = Data((body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}
