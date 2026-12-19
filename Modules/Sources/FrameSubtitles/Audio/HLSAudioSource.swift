import Foundation
import CommonCrypto
import FrameCore
import FrameNetwork

/// Fetches only the audio of a TS-based HLS stream: the lowest-bandwidth variant's
/// segments are downloaded, decrypted when needed and demuxed to raw audio.
actor HLSAudioSource: AudioSpanSource {
    private let variant: VideoVariant
    private let client: HTTPClient
    private var segments: [HLSPlaylist.Segment] = []
    private var groups: [Range<Int>] = []
    private var keys: [URL: Data] = [:]

    init(variant: VideoVariant) {
        self.variant = variant
        let config = HTTPClient.defaultConfiguration()
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        client = HTTPClient(configuration: config)
    }

    func spans() async throws -> [AudioSpan] {
        var url = variant.url
        var playlist = try await fetchPlaylist(url)
        if let audio = HLSPlaylist.audioPlaylist(in: playlist) {
            url = audio
            playlist = try await fetchPlaylist(url)
        }
        guard case let .media(list) = playlist, !list.isEmpty else { throw SubtitleError.unsupportedStream("清单为空") }
        segments = list
        groups = AudioSpanPlanner.groups(list)
        return groups.map { AudioSpan(start: list[$0.lowerBound].start, end: list[$0.upperBound - 1].end) }
    }

    func extract(_ index: Int, into directory: URL) async throws -> URL {
        guard groups.indices.contains(index) else { throw SubtitleError.noAudio }
        // Fetch a few segments at once, then demux in order.
        let parts = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for position in groups[index] {
                let segment = segments[position]
                group.addTask { (position, try await self.segmentData(segment)) }
            }
            var collected: [Int: Data] = [:]
            for try await (position, data) in group { collected[position] = data }
            return collected
        }
        var demuxer = TSAudioDemuxer()
        for position in groups[index] {
            if let data = parts[position] { demuxer.append(data) }
        }
        let audio = demuxer.finish()
        guard let codec = demuxer.codec, !audio.isEmpty else {
            throw SubtitleError.unsupportedStream("无法读取音轨")
        }
        let file = directory.appending(path: "\(UUID().uuidString).\(codec.fileExtension)")
        try audio.write(to: file)
        return file
    }

    private func fetchPlaylist(_ url: URL) async throws -> HLSPlaylist {
        let (data, response) = try await client.data(for: request(url), retries: 2)
        do {
            return try HLSPlaylist.parse(String(decoding: data, as: UTF8.self), base: response.url ?? url)
        } catch HLSPlaylist.ParseError.unsupported(let what) {
            throw SubtitleError.unsupportedStream(what == "fMP4" ? "fMP4 分片" : "加密或分段方式不支持")
        } catch {
            throw SubtitleError.unsupportedStream("无法解析播放清单")
        }
    }

    private func segmentData(_ segment: HLSPlaylist.Segment) async throws -> Data {
        let (data, _) = try await client.data(for: request(segment.url), retries: 2)
        guard let key = segment.key else { return data }
        let secret = try await keyData(key.url)
        var iv = key.iv ?? Data(count: 16)
        if key.iv == nil {
            var sequence = UInt64(segment.sequence).bigEndian
            withUnsafeBytes(of: &sequence) { iv.replaceSubrange(8..<16, with: $0) }
        }
        return try Self.decrypt(data, key: secret, iv: iv)
    }

    private func keyData(_ url: URL) async throws -> Data {
        if let cached = keys[url] { return cached }
        let (data, _) = try await client.data(for: request(url), retries: 2)
        guard data.count == 16 else { throw SubtitleError.unsupportedStream("密钥格式异常") }
        keys[url] = data
        return data
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.allHTTPHeaderFields = variant.headers
        return request
    }

    static func decrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        var output = Data(count: data.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                input.baseAddress, data.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw SubtitleError.unsupportedStream("分片解密失败") }
        output.count = written
        return output
    }
}
