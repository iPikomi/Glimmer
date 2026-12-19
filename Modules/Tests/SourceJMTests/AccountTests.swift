import Foundation
import Testing
import FrameCore
@testable import SourceJM

struct AccountParsingTests {
    let mapping = JMMapping(imageHost: "https://img.example", referer: nil)

    @Test func loginMapsTokenAndAccount() throws {
        let json = try JSON(data: Data(#"{"uid":"123","jwttoken":"tok","username":"reader","photo":"u123.jpg","level_name":"Lv 3","coin":50}"#.utf8))
        let dto = JMLoginDTO(json)
        #expect(dto.token == "tok")
        #expect(dto.uid == "123")
        let account = mapping.account(dto, fallbackName: "typed")
        #expect(account.isLoggedIn)
        #expect(account.username == "reader")
        #expect(account.avatar?.url.absoluteString == "https://img.example/media/users/u123.jpg")
        #expect(account.info.map(\.value) == ["Lv 3", "50"])
    }

    @Test func loginWithoutTokenHasNoSession() throws {
        let dto = JMLoginDTO(try JSON(data: Data(#"{"uid":0}"#.utf8)))
        #expect(dto.token == nil)
        #expect(dto.uid == nil)
    }

    @Test func dailyFindsTodaysRecord() throws {
        let json = try JSON(data: Data(#"{"daily_id":7,"record":[[{"date":"2026-12-10","signed":true}],[{"date":"2026-12-11","signed":"0"}]]}"#.utf8))
        let daily = JMDailyDTO(json)
        #expect(daily.dailyId == "7")
        #expect(daily.signed(on: "2026-12-10"))
        #expect(!daily.signed(on: "2026-12-11"))
    }

    @Test func chinaDateUsesUTCPlus8() {
        // 2026-12-10 20:00 UTC is already the 11th in China.
        let date = Date(timeIntervalSince1970: 1_796_932_800)
        #expect(JMSource.chinaDate(date) == "2026-12-11")
    }

    @Test func commentsMapRepliesAvatarsAndHTML() throws {
        let json = try JSON(data: Data(#"""
        {"total":"1","list":[{"CID":456,"UID":1,"username":"u","nickname":"Nick","content":"hi<br>there &amp; you",
          "likes":"12","addtime":"2 天前","spoiler":"1","photo":"nopic-Male.gif",
          "replys":[{"CID":457,"username":"r","nickname":"","content":"<a href=\"#\">reply</a>","photo":"https://cdn.example/r.jpg"}]}]}
        """#.utf8))
        let list = JMCommentListDTO(json)
        #expect(list.total == 1)
        let comment = mapping.comment(try #require(list.list.first))
        #expect(comment.id == "456")
        #expect(comment.author == "Nick")
        #expect(comment.avatar == nil)
        #expect(comment.content == "hi\nthere & you")
        #expect(comment.likes == 12)
        #expect(!comment.isSpoiler)
        #expect(comment.dateText == "2 天前")
        let reply = try #require(comment.replies.first)
        #expect(reply.author == "r")
        #expect(reply.content == "reply")
        #expect(reply.avatar?.url.absoluteString == "https://cdn.example/r.jpg")
    }
}
