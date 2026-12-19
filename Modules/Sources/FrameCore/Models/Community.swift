import Foundation

public struct Comment: Hashable, Sendable, Identifiable {
    public typealias ID = String

    public var id: ID
    public var author: String
    public var avatar: ImageRequest?
    public var content: String
    public var date: Date?
    /// Shown when the source gives no parseable date.
    public var dateText: String?
    public var likes: Int
    public var isSpoiler: Bool
    /// Replies the source returned inline.
    public var replies: [Comment]
    /// Total replies, when more can be fetched with `CommentsProviding.replies`.
    public var replyCount: Int

    public init(id: ID, author: String, avatar: ImageRequest? = nil, content: String, date: Date? = nil,
                dateText: String? = nil, likes: Int = 0, isSpoiler: Bool = false,
                replies: [Comment] = [], replyCount: Int = 0) {
        self.id = id
        self.author = author
        self.avatar = avatar
        self.content = content
        self.date = date
        self.dateText = dateText
        self.likes = likes
        self.isSpoiler = isSpoiler
        self.replies = replies
        self.replyCount = replyCount
    }
}

public enum LoginMethod: Sendable {
    case password
    /// Log in on a web page; done when the page reaches a URL starting with `successPrefix`.
    case web(URL, successPrefix: String)
}

public struct Credentials: Sendable {
    public var username: String
    public var password: String
    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

public struct AccountState: Sendable {
    public var isLoggedIn: Bool
    public var username: String?
    public var displayName: String?
    public var avatar: ImageRequest?
    /// Level, coins, … chosen by the source.
    public var info: [Stat]

    public init(isLoggedIn: Bool, username: String? = nil, displayName: String? = nil,
                avatar: ImageRequest? = nil, info: [Stat] = []) {
        self.isLoggedIn = isLoggedIn
        self.username = username
        self.displayName = displayName
        self.avatar = avatar
        self.info = info
    }

    public static let loggedOut = AccountState(isLoggedIn: false)
}

public struct CheckInResult: Sendable {
    public var message: String
    public var alreadyDone: Bool
    public init(message: String, alreadyDone: Bool = false) {
        self.message = message
        self.alreadyDone = alreadyDone
    }
}

public struct EndpointState: Sendable {
    /// Endpoint in use now.
    public var current: String?
    /// Endpoint the user pinned; nil means automatic.
    public var selected: String?
    public var endpoints: [EndpointStatus]

    public init(current: String?, selected: String?, endpoints: [EndpointStatus]) {
        self.current = current
        self.selected = selected
        self.endpoints = endpoints
    }

    public var isAutomatic: Bool { selected == nil }
}

public struct EndpointStatus: Hashable, Sendable, Identifiable {
    public var id: String
    /// Resolved content host when this entry is a relay.
    public var destination: String?
    /// nil until probed.
    public var available: Bool?
    public var latency: Duration?
    public var error: String?

    public init(id: String, available: Bool? = nil, latency: Duration? = nil, error: String? = nil) {
        self.id = id
        self.available = available
        self.latency = latency
        self.error = error
    }
}
