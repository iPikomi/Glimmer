import Foundation
import FrameCore

// Login, daily check-in and comments. The app no longer shows a login; comments work without one.

extension JMSource: AccountProviding {
    public var loginMethod: LoginMethod { .password }

    public func account() async throws -> AccountState {
        guard client.token != nil else { return .loggedOut }
        return client.accountState() ?? .loggedOut
    }

    public func login(_ credentials: Credentials) async throws -> AccountState {
        client.setSession(token: nil, userId: nil)
        let json = try await client.post("login", form: ["username": credentials.username,
                                                         "password": credentials.password])
        let dto = JMLoginDTO(json)
        guard let token = dto.token, !token.isEmpty, let uid = dto.uid else {
            throw SourceError.site(dto.message ?? "登录失败")
        }
        client.setSession(token: token, userId: uid)
        let state = try await mapping().account(dto, fallbackName: credentials.username)
        client.setAccountState(state)
        return state
    }

    public func logout() async throws {
        client.setSession(token: nil, userId: nil)
        client.setAccountState(nil)
    }
}

extension JMSource: CheckInProviding {
    public func checkIn() async throws -> CheckInResult {
        guard client.token != nil, let userId = client.userId else { throw SourceError.needsLogin }
        let daily = JMDailyDTO(try await client.get("daily", query: ["user_id": userId]))
        if daily.signed(on: JMSource.chinaDate()) {
            return CheckInResult(message: "今天已签到", alreadyDone: true)
        }
        guard let dailyId = daily.dailyId else { throw SourceError.parsing("签到信息缺少 daily_id") }
        let json = try await client.post("daily_chk", form: ["user_id": userId, "daily_id": dailyId])
        let message = json["msg"].optionalString.flatMap { $0.isEmpty ? nil : $0 } ?? "签到成功"
        return CheckInResult(message: message)
    }

    /// Today's date on the site's calendar (UTC+8), as `yyyy-MM-dd`.
    static func chinaDate(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

extension JMSource: CommentsProviding {
    public func comments(_ ref: MediaRef, cursor: PageCursor?) async throws -> Page<Comment> {
        let page = max(cursor?.pageNumber ?? 1, 1)
        let json = try await client.get("forum", query: ["page": String(page), "aid": ref.id, "mode": "manhua"])
        let dto = JMCommentListDTO(json)
        let mapping = try await mapping()
        let comments = dto.list.map(mapping.comment)
        let next: PageCursor? = comments.isEmpty ? nil : .page(page + 1)
        return Page(items: comments, next: next)
    }

    /// Replies come inline with each comment; there is no separate endpoint.
    public func replies(_ id: Comment.ID, cursor: PageCursor?) async throws -> Page<Comment> {
        Page(items: [], next: nil)
    }
}

// MARK: - DTOs

struct JMLoginDTO {
    var token: String?
    var uid: String?
    var username: String?
    var photo: String?
    var level: String?
    var levelName: String?
    var coin: String?
    var message: String?

    init(_ json: JSON) {
        token = json["jwttoken"].optionalString
        let uid = json["uid"].string
        self.uid = uid.isEmpty || uid == "0" ? nil : uid
        username = json["username"].optionalString
        photo = json["photo"].optionalString
        level = json["level"].optionalString
        levelName = json["level_name"].optionalString
        coin = json["coin"].optionalString
        message = json["message"].optionalString ?? json["msg"].optionalString
    }
}

struct JMDailyDTO {
    var dailyId: String?
    var records: [(date: String, signed: Bool)]

    init(_ json: JSON) {
        let id = json["daily_id"].string
        dailyId = id.isEmpty || id == "0" ? nil : id
        records = json["record"].array.flatMap(\.array).map { ($0["date"].string, $0["signed"].bool) }
    }

    func signed(on date: String) -> Bool { records.contains { $0.date == date && $0.signed } }
}

struct JMCommentDTO {
    var id: String
    var username: String
    var nickname: String
    var photo: String?
    var content: String
    var likes: Int
    var time: String
    var spoiler: Bool
    var replies: [JMCommentDTO]

    init(_ json: JSON) {
        id = json["CID"].string
        username = json["username"].string
        nickname = json["nickname"].string
        photo = json["photo"].optionalString
        content = json["content"].string
        likes = json["likes"].int
        time = json["addtime"].string
        spoiler = json["spoiler"].bool
        replies = json["replys"].array.map(JMCommentDTO.init)
    }
}

struct JMCommentListDTO {
    var total: Int
    var list: [JMCommentDTO]

    init(_ json: JSON) {
        total = json["total"].int
        list = json["list"].array.map(JMCommentDTO.init)
    }
}

// MARK: - Mapping

extension JMMapping {
    func comment(_ dto: JMCommentDTO) -> Comment {
        Comment(id: dto.id,
                author: dto.nickname.isEmpty ? dto.username : dto.nickname,
                avatar: avatar(dto.photo),
                content: Self.plainText(dto.content),
                dateText: dto.time.isEmpty ? nil : dto.time,
                likes: dto.likes,
                // The app API sends spoiler "1" on every comment (seen 2026-12), so the flag
                // carries no information; showing all comments hidden helps nobody.
                isSpoiler: false,
                replies: dto.replies.map(comment),
                replyCount: dto.replies.count)
    }

    func account(_ dto: JMLoginDTO, fallbackName: String) -> AccountState {
        var info: [Stat] = []
        if let level = dto.levelName ?? dto.level { info.append(Stat(symbol: "star", label: "等级", value: level)) }
        if let coin = dto.coin { info.append(Stat(symbol: "bitcoinsign.circle", label: "J Coins", value: coin)) }
        return AccountState(isLoggedIn: true, username: dto.username ?? fallbackName,
                            displayName: dto.username ?? fallbackName, avatar: avatar(dto.photo), info: info)
    }

    /// User photos are file names under `/media/users/`, or full URLs. "nopic-*" means none.
    func avatar(_ photo: String?) -> ImageRequest? {
        guard let photo, !photo.isEmpty, !photo.hasPrefix("nopic") else { return nil }
        if photo.hasPrefix("http"), let url = URL(string: photo) { return ImageRequest(url: url) }
        return image("/media/users/" + photo)
    }

    /// Comment bodies may contain simple HTML.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<br>", with: "\n").replacingOccurrences(of: "<br/>", with: "\n")
            .replacingOccurrences(of: "<br />", with: "\n")
        while let open = text.range(of: "<"), let close = text.range(of: ">", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return text.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
