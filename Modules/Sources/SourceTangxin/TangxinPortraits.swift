import Foundation
import FrameCore
import SwiftSoup

/// Only load the legacy directory when portraits are visible. All cells share
/// the same request, including searches made while the first page is loading.
actor TangxinPortraits {
    private var portraits = [String: ImageRequest]()
    private var pending: Task<[String: ImageRequest], Never>?
    private var nextRefresh = Date.distantPast

    func lookup(_ name: String, load: @escaping @Sendable () async throws -> Data) async -> ImageRequest? {
        if Date() < nextRefresh { return portraits[name] }
        if let pending { return await pending.value[name] }
        let task = Task { [portraits] in
            do {
                let result = try Self.parse(await load())
                return result.isEmpty ? portraits : result
            } catch { return portraits }
        }
        pending = task
        portraits = await task.value
        pending = nil
        nextRefresh = Date().addingTimeInterval(portraits.isEmpty ? 60 : 21_600)
        return portraits[name]
    }

    // Legacy slugs verified against shared video IDs. Display names on the
    // cards can be different from both the main index and the image filename.
    private static let aliases = [
        "Nana": "Nana_taipei", "苏畅": "我是苏畅", "潘潘pan": "潘潘Pan",
        "小晚酱": "糖心小晚酱接1v1", "小汤圆": "糖心小汤圆1v1", "KittyxkumKit": "Kittyxkum",
        "明纱悠子": "明纱•悠子", "柚奈": "明纱•柚奈", "精主tv": "精主TV", "1原味": "冰凡接1/1原味"
    ]

    static func parse(_ data: Data) throws -> [String: ImageRequest] {
        let doc = try SwiftSoup.parse(String(decoding: data, as: UTF8.self))
        let base = URL(string: "https://\(TangxinSource.legacy)/avatars/")!
        var result = [String: ImageRequest]()
        for card in try doc.select("a.artist-card[href]").array() {
            guard let href = try card.attr("href").removingPercentEncoding,
                  let match = href.wholeMatch(of: /\/artists\/([^\/?#\\]+)\/?/),
                  let img = try card.select(".artist-avatar img[src]").first(),
                  let path = try img.attr("src").removingPercentEncoding else { continue }
            let slug = String(match.1)
            guard path == "/avatars/\(slug).webp" else { continue }
            let url = base.appending(component: slug + ".webp")
            result[aliases[slug] ?? slug] = ImageRequest(url: url, headers: TangxinSource.headers(TangxinSource.legacy))
        }
        return result
    }
}
