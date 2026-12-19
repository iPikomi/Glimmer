import Foundation
import FrameCore

enum MissAVStreams {
    /// Only read the player's string table. Never evaluate scripts from the page.
    private static func unpack(_ html: String) -> [String] {
        let packs = html.matches(of: #/\}\s*\(\s*'((?:\\.|[^'\\]){1,4096})'\s*,\s*([0-9]+)\s*,\s*[0-9]+\s*,\s*'([^']{1,4096})'\.split\('\|'\)/#)
        return packs.compactMap { match in
            guard match.3.contains("m3u8"), let radix = Int(match.2), (2...36).contains(radix) else { return nil }
            let words = match.3.split(separator: "|", omittingEmptySubsequences: false)
            let template = String(match.1).replacingOccurrences(of: "\\'", with: "'")
            return template.replacing(/[0-9a-z]+/) { token in
                guard let index = Int(token.output, radix: radix), words.indices.contains(index),
                      !words[index].isEmpty else { return String(token.output) }
                return String(words[index])
            }
        }
    }

    private static let mediaHosts = ["surrit.com", "nineyu.com", "fourhoi.com", "missav.ws", "missav.live"]

    static func parse(_ html: String) -> VideoStreams {
        var variants = [VideoVariant]()
        var seen = Set<String>()
        for text in unpack(html) + [html] {
            let plain = text.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
            for match in plain.matches(of: #/https://[a-zA-Z0-9.-]+/[^\s'"<>\\]+?\.m3u8(?:\?[^\s'"<>\\]*)?/#) {
                guard let url = URL(string: String(match.output)), let host = url.host?.lowercased(),
                      mediaHosts.contains(where: {
                          host == $0 || host.hasSuffix("." + $0)
                      }), !url.path.contains("preview") else { continue }
                let folder = url.deletingLastPathComponent().lastPathComponent
                let height = folder.firstMatch(of: /^(?:[0-9]+x)?([0-9]{3,4})p?$/)?.1
                let label = height.map { "\($0)p" } ?? "自动"
                guard seen.insert(label).inserted else { continue }
                var variant = VideoVariant(label: label, url: url, headers: MissAVSource.mediaHeaders,
                                           format: .hls, isDefault: label == "自动")
                variant.downloadHosts = mediaHosts
                variants.append(variant)
            }
        }
        return VideoStreams(variants: variants)
    }
}
