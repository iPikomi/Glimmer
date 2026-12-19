import Foundation

/// The parts of an HLS playlist the subtitle pipeline needs.
public enum HLSPlaylist: Sendable, Equatable {
    case master(audio: URL?, variants: [Variant])
    case media([Segment])

    public struct Variant: Sendable, Equatable {
        public var url: URL
        public var bandwidth: Int
    }

    public struct Key: Sendable, Equatable {
        public var url: URL
        public var iv: Data?
    }

    public struct Segment: Sendable, Equatable {
        public var url: URL
        public var start: Double
        public var duration: Double
        public var sequence: Int
        public var key: Key?
        public var end: Double { start + duration }
    }

    public enum ParseError: Error, Equatable {
        case notPlaylist, unsupported(String)
    }

    public static func parse(_ text: String, base: URL) throws -> HLSPlaylist {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first?.hasPrefix("#EXTM3U") == true else { throw ParseError.notPlaylist }
        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) { return parseMaster(lines, base: base) }
        if lines.contains(where: { $0.hasPrefix("#EXT-X-MAP") }) { throw ParseError.unsupported("fMP4") }
        return try .media(parseMedia(lines, base: base))
    }

    /// The lowest-bandwidth variant: every variant carries the same audio.
    public static func audioPlaylist(in playlist: HLSPlaylist) -> URL? {
        guard case let .master(audio, variants) = playlist else { return nil }
        return audio ?? variants.min(by: { $0.bandwidth < $1.bandwidth })?.url
    }

    private static func parseMaster(_ lines: [String], base: URL) -> HLSPlaylist {
        var audio: URL?
        var variants: [Variant] = []
        var pendingBandwidth: Int?
        for line in lines {
            if line.hasPrefix("#EXT-X-MEDIA:") {
                let attributes = attributes(of: line)
                if attributes["TYPE"] == "AUDIO", audio == nil || attributes["DEFAULT"] == "YES",
                   let uri = attributes["URI"], let url = URL(string: uri, relativeTo: base)?.absoluteURL {
                    audio = url
                }
            } else if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pendingBandwidth = Int(attributes(of: line)["BANDWIDTH"] ?? "") ?? Int.max
            } else if !line.isEmpty, !line.hasPrefix("#"), let bandwidth = pendingBandwidth {
                if let url = URL(string: line, relativeTo: base)?.absoluteURL {
                    variants.append(Variant(url: url, bandwidth: bandwidth))
                }
                pendingBandwidth = nil
            }
        }
        return .master(audio: audio, variants: variants)
    }

    private static func parseMedia(_ lines: [String], base: URL) throws -> [Segment] {
        var segments: [Segment] = []
        var sequence = 0
        var time = 0.0
        var duration: Double?
        var key: Key?
        for line in lines {
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                sequence = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line.hasPrefix("#EXTINF:") {
                let value = line.dropFirst("#EXTINF:".count).prefix { $0 != "," }
                duration = Double(value)
            } else if line.hasPrefix("#EXT-X-KEY:") {
                let attributes = attributes(of: line)
                switch attributes["METHOD"] {
                case "NONE", nil: key = nil
                case "AES-128":
                    guard let uri = attributes["URI"], let url = URL(string: uri, relativeTo: base)?.absoluteURL else {
                        throw ParseError.unsupported("key")
                    }
                    key = Key(url: url, iv: attributes["IV"].flatMap(hexData))
                default: throw ParseError.unsupported("encryption")
                }
            } else if line.hasPrefix("#EXT-X-BYTERANGE") {
                throw ParseError.unsupported("byterange")
            } else if !line.isEmpty, !line.hasPrefix("#"), let length = duration {
                if let url = URL(string: line, relativeTo: base)?.absoluteURL {
                    segments.append(Segment(url: url, start: time, duration: length, sequence: sequence, key: key))
                }
                time += length
                sequence += 1
                duration = nil
            }
        }
        return segments
    }

    static func attributes(of line: String) -> [String: String] {
        guard let colon = line.firstIndex(of: ":") else { return [:] }
        var result: [String: String] = [:]
        var name = ""
        var value = ""
        var readingValue = false
        var quoted = false
        for character in line[line.index(after: colon)...] {
            if readingValue {
                if character == "\"" { quoted.toggle(); continue }
                if character == ",", !quoted {
                    result[name] = value
                    name = ""; value = ""; readingValue = false
                    continue
                }
                value.append(character)
            } else if character == "=" {
                readingValue = true
            } else {
                name.append(character)
            }
        }
        if readingValue { result[name] = value }
        return result
    }

    private static func hexData(_ text: String) -> Data? {
        var hex = text.lowercased()
        if hex.hasPrefix("0x") { hex.removeFirst(2) }
        guard hex.count % 2 == 0 else { return nil }
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
