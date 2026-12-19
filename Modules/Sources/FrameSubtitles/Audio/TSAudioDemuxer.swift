import Foundation

/// Pulls the first audio elementary stream out of MPEG-TS segments, so the audio of an
/// HLS stream can be transcribed without downloading or decoding the video track.
/// Supports ADTS AAC and MPEG audio, which is what TS-based HLS carries in practice.
public struct TSAudioDemuxer: Sendable {
    public enum Codec: Sendable, Equatable {
        case aac, mpeg

        /// The file extension Core Audio uses to recognise the raw stream.
        public var fileExtension: String { self == .aac ? "aac" : "mp3" }
    }

    public private(set) var codec: Codec?
    private var pmtPID: Int?
    private var audioPID: Int?
    private var pes = Data()
    private var output = Data()

    public init() {}

    /// Feeds one segment. Segments must arrive in playback order.
    public mutating func append(_ data: Data) {
        let bytes = [UInt8](data)
        var offset = 0
        // Some CDNs disguise segments behind a small image header: find the first sync byte run.
        while offset + 188 * 2 < bytes.count, !(bytes[offset] == 0x47 && bytes[offset + 188] == 0x47) { offset += 1 }
        while offset + 188 <= bytes.count {
            if bytes[offset] == 0x47 { packet(bytes, at: offset) }
            offset += 188
        }
    }

    /// Returns the audio collected so far and resets the output buffer.
    public mutating func finish() -> Data {
        flushPES()
        defer { output = Data() }
        return output
    }

    private mutating func packet(_ b: [UInt8], at start: Int) {
        let unitStart = b[start + 1] & 0x40 != 0
        let pid = Int(b[start + 1] & 0x1F) << 8 | Int(b[start + 2])
        let adaptation = (b[start + 3] >> 4) & 0x3
        var payload = start + 4
        if adaptation == 2 { return }
        if adaptation == 3 { payload += 1 + Int(b[start + 4]) }
        let end = start + 188
        guard payload < end else { return }

        if pid == 0 {
            guard unitStart else { return }
            parsePAT(b, from: payload + 1 + Int(b[payload]), to: end)
        } else if pid == pmtPID, audioPID == nil {
            guard unitStart else { return }
            parsePMT(b, from: payload + 1 + Int(b[payload]), to: end)
        } else if pid == audioPID {
            if unitStart { flushPES() }
            pes.append(contentsOf: b[payload..<end])
        }
    }

    private mutating func parsePAT(_ b: [UInt8], from start: Int, to end: Int) {
        guard start + 8 <= end else { return }
        let sectionLength = Int(b[start + 1] & 0x0F) << 8 | Int(b[start + 2])
        let limit = min(end, start + 3 + sectionLength - 4)
        var i = start + 8
        while i + 4 <= limit {
            let program = Int(b[i]) << 8 | Int(b[i + 1])
            let pid = Int(b[i + 2] & 0x1F) << 8 | Int(b[i + 3])
            if program != 0 { pmtPID = pid; return }
            i += 4
        }
    }

    private mutating func parsePMT(_ b: [UInt8], from start: Int, to end: Int) {
        guard start + 12 <= end else { return }
        let sectionLength = Int(b[start + 1] & 0x0F) << 8 | Int(b[start + 2])
        let infoLength = Int(b[start + 10] & 0x0F) << 8 | Int(b[start + 11])
        let limit = min(end, start + 3 + sectionLength - 4)
        var i = start + 12 + infoLength
        while i + 5 <= limit {
            let type = b[i]
            let pid = Int(b[i + 1] & 0x1F) << 8 | Int(b[i + 2])
            let esLength = Int(b[i + 3] & 0x0F) << 8 | Int(b[i + 4])
            switch type {
            case 0x0F: audioPID = pid; codec = .aac; return
            case 0x03, 0x04: audioPID = pid; codec = .mpeg; return
            default: i += 5 + esLength
            }
        }
    }

    private mutating func flushPES() {
        defer { pes.removeAll(keepingCapacity: true) }
        let b = [UInt8](pes)
        guard b.count > 9, b[0] == 0, b[1] == 0, b[2] == 1 else { return }
        let headerLength = Int(b[8])
        guard 9 + headerLength <= b.count else { return }
        output.append(contentsOf: b[(9 + headerLength)...])
    }
}
