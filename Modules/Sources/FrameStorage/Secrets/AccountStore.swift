import Foundation
import FrameCore

/// Saved login for one source: username and password in the Keychain, preferences in
/// UserDefaults. Kept apart from source configuration, so clearing one never clears the other.
public struct AccountStore {
    public struct Saved: Sendable, Equatable {
        public var username: String
        public var password: String
        public init(username: String, password: String) {
            self.username = username
            self.password = password
        }
    }

    private let secrets: any SecretStoring
    private let defaults: UserDefaults
    private let source: SourceID

    public init(source: SourceID, secrets: any SecretStoring = SecretStore(servicePrefix: "FrameNest.account"),
                defaults: UserDefaults = .standard) {
        self.source = source
        self.secrets = secrets
        self.defaults = defaults
    }

    public func load() -> Saved? {
        guard let username = try? secrets.read("username", source: source.rawValue),
              let password = try? secrets.read("password", source: source.rawValue),
              !username.isEmpty, !password.isEmpty else { return nil }
        return Saved(username: username, password: password)
    }

    public func save(_ saved: Saved) throws {
        try secrets.write(saved.username, for: "username", source: source.rawValue)
        try secrets.write(saved.password, for: "password", source: source.rawValue)
    }

    public func clear() throws {
        try secrets.deleteAll(source: source.rawValue)
    }

    /// Log in at launch with the saved account. On by default.
    public var autoLogin: Bool {
        get { defaults.object(forKey: key("autoLogin")) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: key("autoLogin")) }
    }

    /// Check in once a day after logging in. On by default.
    public var autoCheckIn: Bool {
        get { defaults.object(forKey: key("autoCheckIn")) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: key("autoCheckIn")) }
    }

    private func key(_ name: String) -> String { "account.\(source.rawValue).\(name)" }
}
