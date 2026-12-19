import Foundation

/// A content source: one base protocol, one content protocol and optional capabilities.
/// Pages check capabilities with `source as? XxxProviding`.
public protocol MediaSource: AnyObject, Sendable {
    var descriptor: SourceDescriptor { get }
    func feed() async throws -> Feed
    func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary>
    func searchSchema() async throws -> FilterSchema
    func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary>
    func detail(_ ref: MediaRef) async throws -> MediaDetail
}

public protocol ComicProviding: MediaSource {
    func pages(_ unit: UnitRef) async throws -> ComicPages
}

public protocol VideoProviding: MediaSource {
    func streams(_ unit: UnitRef) async throws -> VideoStreams
}

// MARK: - Optional capabilities

public protocol CommentsProviding: Sendable {
    func comments(_ ref: MediaRef, cursor: PageCursor?) async throws -> Page<Comment>
    func replies(_ id: Comment.ID, cursor: PageCursor?) async throws -> Page<Comment>
}

public protocol AccountProviding: Sendable {
    var loginMethod: LoginMethod { get }
    func account() async throws -> AccountState
    func login(_ credentials: Credentials) async throws -> AccountState
    func logout() async throws
}

public protocol CheckInProviding: Sendable {
    func checkIn() async throws -> CheckInResult
}

/// The site's own favorites, watch-later lists, playlists and follows.
public protocol RemoteLibraryProviding: Sendable {
    func remoteFavorites(cursor: PageCursor?) async throws -> Page<MediaSummary>
    func setRemoteFavorite(_ ref: MediaRef, _ on: Bool) async throws
}

public protocol EndpointProviding: Sendable {
    func endpoints() async throws -> EndpointState
    func select(_ id: String?) async throws -> EndpointState
    func probe() async throws -> EndpointState
}

/// A source whose keys, versions or hosts come from user-imported configuration.
public protocol ConfigurableSource: Sendable {
    /// Validates and applies the configuration. Throws `SourceError.needsConfig`
    /// listing missing required keys.
    func apply(_ config: SourceConfig) throws
    /// True once a complete configuration has been applied.
    var isConfigured: Bool { get }
}

// MARK: - Descriptor

public struct SourceDescriptor: Sendable, Identifiable {
    public var id: SourceID
    public var name: String
    /// SF Symbol name.
    public var symbol: String
    public var kinds: [MediaKind]
    public var configFields: [ConfigField]

    public init(id: SourceID, name: String, symbol: String, kinds: [MediaKind], configFields: [ConfigField] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.kinds = kinds
        self.configFields = configFields
    }

    public func field(_ key: String) -> ConfigField? { configFields.first { $0.key == key } }
}

/// One configuration value a source needs.
public struct ConfigField: Sendable, Hashable, Identifiable {
    public var key: String
    public var title: String
    public var help: String
    /// Secret values go to the Keychain and are never shown in full.
    public var isSecret: Bool
    public var isRequired: Bool
    /// A list of strings instead of one string.
    public var isList: Bool
    /// The source ships a built-in value; setting this field only overrides it.
    public var hasDefault: Bool

    public var id: String { key }

    public init(key: String, title: String, help: String = "", isSecret: Bool = false,
                isRequired: Bool = true, isList: Bool = false, hasDefault: Bool = false) {
        self.key = key
        self.title = title
        self.help = help
        self.isSecret = isSecret
        self.isRequired = isRequired
        self.isList = isList
        self.hasDefault = hasDefault
    }
}

/// A source whose site may put a browser check (Cloudflare and similar) in front of its pages.
/// The source throws `SourceError.needsChallenge(url)`; the app opens `url` in a web view with
/// `challengeUserAgent`, waits until a page is no longer a challenge, hands the site's cookies
/// back with `acceptChallengeCookies`, and retries.
public protocol ChallengeSolving: Sendable {
    /// The clearance cookie is tied to the user agent, so the web view must send this one.
    var challengeUserAgent: String { get }
    /// True while `html` is still the check, not the site.
    func isChallengePage(_ html: String) -> Bool
    /// Stores the cookies the web view collected for the site.
    func acceptChallengeCookies(_ cookies: [HTTPCookie])
}
