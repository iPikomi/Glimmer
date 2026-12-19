import Foundation
import Testing
@testable import FrameSubtitles
import FrameStorage

struct HLSPlaylistTests {
    let base = URL(string: "https://cdn.example.org/v/index.m3u8")!

    @Test func masterPicksAudioRenditionOrLowestBandwidth() throws {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080
        1080p/video.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        360p/video.m3u8
        """
        let playlist = try HLSPlaylist.parse(master, base: base)
        #expect(HLSPlaylist.audioPlaylist(in: playlist) == URL(string: "https://cdn.example.org/v/360p/video.m3u8"))

        let withAudio = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="ja",DEFAULT=YES,URI="audio/ja.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,AUDIO="a"
        360p.m3u8
        """
        #expect(HLSPlaylist.audioPlaylist(in: try HLSPlaylist.parse(withAudio, base: base))
                == URL(string: "https://cdn.example.org/v/audio/ja.m3u8"))
    }

    @Test func mediaSegmentsCarryTimesAndKeys() throws {
        let media = """
        #EXTM3U
        #EXT-X-TARGETDURATION:10
        #EXT-X-MEDIA-SEQUENCE:5
        #EXTINF:10.0,
        seg0.ts
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.org/k",IV=0x000102030405060708090a0b0c0d0e0f
        #EXTINF:8.5,
        https://other.example.org/seg1.jpeg
        #EXT-X-ENDLIST
        """
        guard case let .media(segments) = try HLSPlaylist.parse(media, base: base) else {
            Issue.record("expected media playlist"); return
        }
        #expect(segments.count == 2)
        #expect(segments[0].url.absoluteString == "https://cdn.example.org/v/seg0.ts")
        #expect(segments[0].key == nil && segments[0].sequence == 5)
        #expect(segments[1].start == 10 && segments[1].end == 18.5 && segments[1].sequence == 6)
        #expect(segments[1].key?.url.absoluteString == "https://keys.example.org/k")
        #expect(segments[1].key?.iv == Data(0..<16))
    }

    @Test func rejectsFragmentedMP4() {
        #expect(throws: HLSPlaylist.ParseError.unsupported("fMP4")) {
            try HLSPlaylist.parse("#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:4,\na.m4s", base: base)
        }
    }

    @Test func spansGroupSegmentsAndFoldShortTail() {
        let segments = (0..<9).map {
            HLSPlaylist.Segment(url: URL(string: "https://x.org/\($0).ts")!, start: Double($0) * 6, duration: 6,
                                sequence: $0, key: nil)
        }
        // 54 s: 0-24, 24-48, then a 6 s tail folded into the second span.
        #expect(AudioSpanPlanner.groups(segments) == [0..<4, 4..<9])
        #expect(AudioSpanPlanner.spans(duration: 45).map(\.end) == [20, 40, 45])
    }
}

struct TSAudioDemuxerTests {
    /// Builds a 188-byte TS packet with the given PID and payload (stuffed with an adaptation field).
    func packet(pid: Int, start: Bool, payload: [UInt8]) -> [UInt8] {
        precondition(payload.count <= 184)
        var bytes: [UInt8] = [0x47, UInt8((start ? 0x40 : 0) | (pid >> 8)), UInt8(pid & 0xFF)]
        let stuffing = 184 - payload.count
        if stuffing == 0 {
            bytes.append(0x10)
        } else {
            bytes.append(0x30)
            bytes.append(UInt8(stuffing - 1))
            if stuffing > 1 { bytes.append(0x00); bytes += Array(repeating: 0xFF, count: stuffing - 2) }
        }
        return bytes + payload
    }

    func section(_ body: [UInt8], table: UInt8) -> [UInt8] {
        // pointer, table id, length (body + 5 header bytes + 4 CRC), then id/version/section numbers.
        let length = body.count + 5 + 4
        return [0, table, UInt8(0xB0 | (length >> 8)), UInt8(length & 0xFF), 0, 1, 0xC1, 0, 0] + body + [0, 0, 0, 0]
    }

    @Test func extractsAACFromPES() {
        let pat = packet(pid: 0, start: true, payload: section([0, 1, 0xE1, 0x00], table: 0))
        // PMT: PCR PID, program info length 0, then video (0x1B, PID 0x100) and AAC (0x0F, PID 0x101).
        let pmt = packet(pid: 0x100, start: true, payload: section(
            [0xE1, 0x00, 0xF0, 0x00, 0x1B, 0xE1, 0x00, 0xF0, 0x00, 0x0F, 0xE1, 0x01, 0xF0, 0x00], table: 2))
        let audio1: [UInt8] = [0xFF, 0xF1, 1, 2, 3]
        let audio2: [UInt8] = [4, 5, 6]
        let pes: [UInt8] = [0, 0, 1, 0xC0, 0, 0, 0x80, 0x80, 5, 0x21, 0, 1, 0, 1] + audio1
        var demuxer = TSAudioDemuxer()
        // PAT points at PMT on PID 0x100; that PID also carries the PMT before any video.
        demuxer.append(Data(pat + pmt + packet(pid: 0x101, start: true, payload: pes)
                            + packet(pid: 0x101, start: false, payload: audio2)))
        #expect(demuxer.codec == .aac)
        #expect([UInt8](demuxer.finish()) == audio1 + audio2)
    }
}

struct CueBuilderTests {
    @Test func splitsAtSentenceEndsPausesAndLength() {
        let words = [
            TimedWord(text: "こんにちは", start: 0, end: 0.8),
            TimedWord(text: "。", start: 0.8, end: 0.9),
            TimedWord(text: "今日は", start: 1.0, end: 1.5),
            TimedWord(text: "いい天気", start: 1.5, end: 2.2),
            TimedWord(text: "ですね", start: 4.0, end: 4.5),
        ]
        let cues = CueBuilder.cues(from: words)
        #expect(cues.map(\.text) == ["こんにちは。", "今日はいい天気", "ですね"])
        #expect(cues[1].start == 1.0 && cues[1].end == 2.2)

        let english = (0..<20).map { TimedWord(text: " word", start: Double($0) * 0.5, end: Double($0) * 0.5 + 0.4) }
        let lines = CueBuilder.cues(from: english)
        #expect(lines.count > 1)
        #expect(lines.allSatisfy { $0.end - $0.start <= 6.5 })
    }

    @Test func longLinesBreakAtTheLastComma() {
        let words = [
            TimedWord(text: "不好意思", start: 0, end: 1.5),
            TimedWord(text: " ，", start: 1.5, end: 2),
            TimedWord(text: "下个星期六", start: 2, end: 4.5),
            TimedWord(text: "怎", start: 4.5, end: 6.1),
            TimedWord(text: "么样", start: 6.1, end: 6.6),
            TimedWord(text: " ？", start: 6.6, end: 6.8),
        ]
        let cues = CueBuilder.cues(from: words)
        #expect(cues.map(\.text) == ["不好意思，", "下个星期六怎么样？"])
        #expect(cues.map(\.start) == [0, 2])
    }

    @Test func findsTheLineShowingNow() {
        let cues = [SubtitleCue(start: 1, end: 2, text: "a"), SubtitleCue(start: 2.5, end: 4, text: "b"),
                    SubtitleCue(start: 10, end: 11, text: "c")]
        #expect(CueBuilder.cue(at: 0.5, in: cues) == nil)
        #expect(CueBuilder.cue(at: 1.5, in: cues)?.text == "a")
        #expect(CueBuilder.cue(at: 2.4, in: cues)?.text == "a")
        #expect(CueBuilder.cue(at: 3, in: cues)?.text == "b")
        #expect(CueBuilder.cue(at: 4.5, in: cues)?.text == "b")
        #expect(CueBuilder.cue(at: 6, in: cues) == nil)
    }

    @Test func wavHeaderDescribesMonoPCM() {
        let data = WAVFile.data(pcm: Data(count: 32), sampleRate: 16_000)
        #expect(data.count == 44 + 32)
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        #expect(data[22] == 1 && data[34] == 16)
    }

    @Test func decryptsAES128Segments() throws {
        // AES-128-CBC of 16 zero bytes + PKCS7 block with an all-zero key and IV.
        let key = Data(count: 16)
        let iv = Data(count: 16)
        let cipher = Data([0x66, 0xe9, 0x4b, 0xd4, 0xef, 0x8a, 0x2c, 0x3b, 0x88, 0x4c, 0xfa, 0x59, 0xca, 0x34, 0x2b, 0x2e,
                           0x94, 0x34, 0xde, 0xc2, 0xd0, 0x0f, 0xda, 0xc7, 0x65, 0xf0, 0x0c, 0x0c, 0x11, 0x62, 0x8c, 0xd1])
        #expect(try HLSAudioSource.decrypt(cipher, key: key, iv: iv) == Data(count: 16))
    }
}

struct OpenAITranslatorTests {
    func reply(_ content: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
    }

    @Test func parsesArraysFencesAndRows() throws {
        #expect(try OpenAITranslator.parse(reply(#"["你好","天气不错"]"#), count: 2) == ["你好", "天气不错"])
        #expect(try OpenAITranslator.parse(reply("```json\n[\"你好\", \"天气不错\"]\n```"), count: 2) == ["你好", "天气不错"])
        #expect(try OpenAITranslator.parse(reply("你好\n天气不错"), count: 2) == ["你好", "天气不错"])
        #expect(try OpenAITranslator.parse(reply("<think>[1] hmm</think>[\"你好\"]"), count: 1) == ["你好"])
        #expect(throws: OpenAIError.badResponse) { try OpenAITranslator.parse(reply(#"["只有一行"]"#), count: 2) }
    }

    @Test func endpointAcceptsBaseOrFullURL() {
        #expect(OpenAIConfig(baseURL: "https://api.example.com/v1/").endpoint?.absoluteString
                == "https://api.example.com/v1/chat/completions")
        #expect(OpenAIConfig(baseURL: "https://x.org/v1/chat/completions").endpoint?.absoluteString
                == "https://x.org/v1/chat/completions")
        #expect(OpenAIConfig(baseURL: "https://x.org").endpoint?.absoluteString == "https://x.org/v1/chat/completions")
        #expect(OpenAIConfig(baseURL: "ftp://x.org").endpoint == nil)
        #expect(!OpenAIConfig(baseURL: "https://x.org/v1", model: " ").isComplete)
    }

    @Test func configKeepsKeyInSecretStore() throws {
        let defaults = UserDefaults(suiteName: "subtitle-tests-\(UUID())")!
        let secrets = MemorySecretStore()
        try OpenAIConfig(baseURL: "https://x.org/v1", model: "m", apiKey: " sk-1 ").save(defaults: defaults, secrets: secrets)
        #expect(defaults.string(forKey: "subtitles.openai.apiKey") == nil)
        #expect(OpenAIConfig.load(defaults: defaults, secrets: secrets) == OpenAIConfig(baseURL: "https://x.org/v1", model: "m", apiKey: "sk-1"))
    }
}

struct LanguageDetectionTests {
    func words(_ confidences: [Double]) -> [TimedWord] {
        confidences.enumerated().map { TimedWord(text: "w\($0.offset)", start: Double($0.offset), end: Double($0.offset) + 0.5,
                                                 confidence: $0.element) }
    }

    @Test func scoresNeedEnoughWords() {
        #expect(LanguageDetector.score(words([0.9, 0.9])) == nil)
        #expect(LanguageDetector.score(words([0.75, 0.5, 0.75, 1])) == 0.75)
    }

    @Test func bestKeepsEarlierOnTies() {
        #expect(LanguageDetector.best([(.japanese, 0.62), (.english, 0.63), (.korean, 0.4)]) == .japanese)
        #expect(LanguageDetector.best([(.japanese, 0.42), (.english, 0.81)]) == .english)
        #expect(LanguageDetector.best([]) == nil)
    }

    @Test func titleMovesItsLanguageFirstButChineseOnlySecond() {
        #expect(LanguageDetector.candidates(title: nil) == [.japanese, .english, .korean, .chinese])
        #expect(LanguageDetector.candidates(title: "The quick brown fox jumps over the lazy dog")[0] == .english)
        #expect(LanguageDetector.candidates(title: "今天的天气非常好，我们一起去公园散步吧")[0] == .japanese)
    }

    func sentence(_ text: String, _ confidence: Double) -> [TimedWord] {
        text.enumerated().map { TimedWord(text: String($0.element), start: Double($0.offset), end: Double($0.offset) + 1,
                                          confidence: confidence) }
    }

    @Test @MainActor func textOverrulesAConfidentWrongModel() async throws {
        let english = "Hello, the weather is lovely today, shall we go out"
        var tried: [SpokenLanguage] = []
        let chosen = try await LanguageDetector.choose([.japanese, .chinese, .korean, .english]) { language in
            tried.append(language)
            return sentence(english, language == .english ? 0.95 : 0.9)
        }
        #expect(chosen?.0 == .english)
        // The text points straight at English, so no other model is needed.
        #expect(tried == [.japanese, .english])
    }

    @Test @MainActor func sureFirstGuessNeedsNoOtherModel() async throws {
        var tried: [SpokenLanguage] = []
        let chosen = try await LanguageDetector.choose(SpokenLanguage.detectable) { language in
            tried.append(language)
            return sentence("今日はとてもいい天気ですね。一緒に行きませんか", 0.9)
        }
        #expect(chosen?.0 == .japanese && tried == [.japanese])
    }

    @Test @MainActor func skipsLanguagesThatCannotBeTried() async throws {
        let chosen = try await LanguageDetector.choose([.japanese, .korean]) { language in
            language == .korean ? sentence("안녕하세요 오늘은 날씨가 정말 좋네요", 0.6) : nil
        }
        #expect(chosen?.0 == .korean)
        let nothing = try await LanguageDetector.choose([.japanese]) { _ in [] }
        #expect(nothing == nil)
    }

    @Test func autoIsTheDefaultAndNeverDetected() {
        #expect(SubtitlePreferences().language == .auto)
        #expect(!SpokenLanguage.detectable.contains(.auto))
    }
}

struct OpenAIStreamTests {
    @Test func readsAnswerDeltasAndSkipsReasoning() throws {
        #expect(OpenAITranslator.streamDelta(#"data: {"choices":[{"delta":{"content":"[\"你"}}]}"#) == "[\"你")
        #expect(OpenAITranslator.streamDelta(#"data: {"choices":[{"delta":{"reasoning_content":"hmm"}}]}"#) == nil)
        #expect(OpenAITranslator.streamDelta("data: [DONE]") == OpenAITranslator.streamEnd)
        #expect(OpenAITranslator.streamDelta(": keep-alive") == nil)
        #expect(OpenAITranslator.streamError(#"data: {"error":{"message":"busy","code":429}}"#) == .http(429, "busy"))
        #expect(OpenAITranslator.streamError(#"data: {"error":null,"choices":[{"delta":{"content":"a"}}]}"#) == nil)
        #expect(try OpenAITranslator.lines(from: "[\"你好\"]", count: 1) == ["你好"])
    }
}

struct OpenAIPromptTests {
    @Test func promptFollowsImmersiveTranslateAndCarriesTitle() {
        let messages = OpenAITranslator.messages(["こんにちは", "元気？"], from: .japanese, context: ["前の行"], title: "テスト動画")
        let system = messages[0]["content"] ?? ""
        #expect(system.hasPrefix("You are a professional Simplified Chinese (简体中文) native translator."))
        #expect(system.contains("## Translation Requirements"))
        #expect(system.contains("テスト動画"))
        #expect(system.contains("JSON array"))
        let user = messages[1]["content"] ?? ""
        #expect(user.contains("前の行") && user.contains(#"["こんにちは","元気？"]"#))
    }

    @Test func batchAndTemperatureAreClampedAndSaved() throws {
        #expect(OpenAIConfig(batchSize: 99, temperature: 5).batchSize == 32)
        #expect(OpenAIConfig(batchSize: 0, temperature: -1).temperature == 0)
        let defaults = UserDefaults(suiteName: "subtitle-batch-\(UUID())")!
        let secrets = MemorySecretStore()
        #expect(OpenAIConfig.load(defaults: defaults, secrets: secrets).batchSize == 8)
        #expect(OpenAIConfig.load(defaults: defaults, secrets: secrets).temperature == 0)
        try OpenAIConfig(batchSize: 16, temperature: 0.3).save(defaults: defaults, secrets: secrets)
        let loaded = OpenAIConfig.load(defaults: defaults, secrets: secrets)
        #expect(loaded.batchSize == 16 && loaded.temperature == 0.3)
    }
}
