import Foundation
import FrameCore

/// Everything JM-specific the client needs: keys, versions, hosts.
/// Built-in values come from `JMDefaults`; anything set in Settings → Sources overrides them.
struct JMConfiguration: Sendable, Equatable {
    enum Key {
        static let apiSecret = "apiSecret"
        static let apiVersion = "apiVersion"
        static let settingSecretAlt = "settingSecretAlt"
        static let hostConfigURLs = "hostConfigURLs"
        static let hostConfigSeed = "hostConfigSeed"
        static let fallbackEndpoints = "fallbackEndpoints"
        static let imageHosts = "imageHosts"
        static let imageReferer = "imageReferer"
        static let userAgent = "userAgent"
    }

    /// Every value has a built-in default (`JMDefaults`); these fields only override it.
    static let fields: [ConfigField] = [
        ConfigField(key: Key.apiSecret, title: "接口密钥", help: "请求签名和响应解密用的密钥",
                    isSecret: true, isRequired: false, hasDefault: true),
        ConfigField(key: Key.apiVersion, title: "接口版本号", help: "随请求发送的 App 版本号",
                    isRequired: false, hasDefault: true),
        ConfigField(key: Key.settingSecretAlt, title: "设置接口备用密钥", help: "解密 /setting 响应的第二个密钥",
                    isSecret: true, isRequired: false, hasDefault: true),
        ConfigField(key: Key.hostConfigURLs, title: "线路配置地址", help: "下发 API 域名列表的地址，可多个",
                    isSecret: true, isRequired: false, isList: true, hasDefault: true),
        ConfigField(key: Key.hostConfigSeed, title: "线路配置密钥", help: "解密线路配置用的种子",
                    isSecret: true, isRequired: false, hasDefault: true),
        ConfigField(key: Key.fallbackEndpoints, title: "备用 API 域名", help: "线路配置取不到时使用，可多个",
                    isRequired: false, isList: true, hasDefault: true),
        ConfigField(key: Key.imageHosts, title: "备用图片域名", help: "接口没有返回图片域名时使用，可多个",
                    isRequired: false, isList: true, hasDefault: true),
        ConfigField(key: Key.imageReferer, title: "图片 Referer", help: "请求图片时带的 Referer",
                    isRequired: false, hasDefault: true),
        ConfigField(key: Key.userAgent, title: "User-Agent", help: "请求时带的 User-Agent",
                    isRequired: false, hasDefault: true),
    ]

    var apiSecret: String
    var apiVersion: String
    var settingSecretAlt: String?
    var hostConfigURLs: [URL]
    var hostConfigSeed: String?
    var fallbackEndpoints: [String]
    var imageHosts: [String]
    var imageReferer: String?
    var userAgent: String

    static let defaultUserAgent =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8 Build/UQ1A.240205.004; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/124.0.6367.82 Mobile Safari/537.36"

    /// `overrides` on top of `defaults`, validated. Throws `SourceError.needsConfig` naming what
    /// is missing, which with the built-in defaults only happens if they are passed empty.
    init(_ overrides: SourceConfig, defaults: SourceConfig = JMDefaults.config) throws {
        let config = overrides.layered(over: defaults)
        var missing: [String] = []
        let secret = config.string(Key.apiSecret)
        let version = config.string(Key.apiVersion)
        if secret == nil { missing.append(Key.apiSecret) }
        if version == nil { missing.append(Key.apiVersion) }

        hostConfigURLs = config.list(Key.hostConfigURLs).compactMap { URL(string: $0) }.filter { $0.scheme == "https" || $0.scheme == "http" }
        hostConfigSeed = config.string(Key.hostConfigSeed)
        fallbackEndpoints = config.list(Key.fallbackEndpoints).compactMap(Self.normalizeOrigin)
        imageHosts = config.list(Key.imageHosts).compactMap { Self.normalizeOrigin($0, allowHTTP: true) }
        if fallbackEndpoints.isEmpty && hostConfigURLs.isEmpty {
            missing.append(Key.fallbackEndpoints)
        }
        if !hostConfigURLs.isEmpty && hostConfigSeed == nil && fallbackEndpoints.isEmpty {
            missing.append(Key.hostConfigSeed)
        }
        guard missing.isEmpty, let secret, let version else { throw SourceError.needsConfig(missing) }
        apiSecret = secret
        apiVersion = version
        settingSecretAlt = config.string(Key.settingSecretAlt)
        imageReferer = config.string(Key.imageReferer)
        userAgent = config.string(Key.userAgent) ?? Self.defaultUserAgent
    }

    var signer: JMSigner { JMSigner(secret: apiSecret, version: apiVersion) }

    /// `host`, `host/`, `https://host` → `https://host`. Rejects paths, queries and credentials.
    static func normalizeOrigin(_ value: String) -> String? { normalizeOrigin(value, allowHTTP: false) }

    static func normalizeOrigin(_ value: String, allowHTTP: Bool) -> String? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || (allowHTTP && scheme == "http"),
              let host = components.host, !host.isEmpty,
              components.path.isEmpty || components.path == "/",
              components.query == nil, components.fragment == nil,
              components.user == nil, components.password == nil else { return nil }
        let port = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host.lowercased())\(port)"
    }
}
