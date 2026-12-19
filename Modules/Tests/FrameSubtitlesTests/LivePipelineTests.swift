import AVFoundation
import Foundation
import Speech
import Testing
import FrameCore
@testable import FrameSubtitles

/// Runs the real audio extraction, speech model and translation on a clip.
/// Off by default: set `GLIMMER_SUBTITLES_MP4` and `GLIMMER_SUBTITLES_HLS` to URLs of a clip with speech,
/// and `GLIMMER_SUBTITLES_LANGUAGE` to its language (Japanese by default).
/// With xcodebuild, prefix the names with `TEST_RUNNER_`.
@Suite(.serialized) struct LivePipelineTests {
    static func url(_ name: String) -> URL? { ProcessInfo.processInfo.environment[name].flatMap(URL.init(string:)) }

    static var language: SpokenLanguage {
        ProcessInfo.processInfo.environment["GLIMMER_SUBTITLES_LANGUAGE"].flatMap(SpokenLanguage.init) ?? .japanese
    }

    @Test(.enabled(if: url("GLIMMER_SUBTITLES_MP4") != nil)) func mp4() async throws {
        let variant = VideoVariant(label: "t", url: try #require(Self.url("GLIMMER_SUBTITLES_MP4")), format: .mp4)
        try await check(MP4AudioSource(variant: variant))
    }

    @Test(.enabled(if: url("GLIMMER_SUBTITLES_HLS") != nil)) func hls() async throws {
        let variant = VideoVariant(label: "t", url: try #require(Self.url("GLIMMER_SUBTITLES_HLS")), format: .hls)
        try await check(HLSAudioSource(variant: variant))
    }

    private func check(_ source: some AudioSpanSource) async throws {
        let language = Self.language
        let directory = FileManager.default.temporaryDirectory
        let spans = try await source.spans()
        #expect(!spans.isEmpty)
        var files: [URL] = []
        for index in spans.indices {
            let file = try await source.extract(index, into: directory)
            let audio = try AVAudioFile(forReading: file)
            let seconds = Double(audio.length) / audio.processingFormat.sampleRate
            print("LIVE span \(spans[index].key) -> \(file.pathExtension) \(seconds)s")
            // The audio track may end before the video does.
            if index < spans.count - 1 { #expect(abs(seconds - (spans[index].end - spans[index].start)) < 0.5) }
            files.append(file)
        }
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }

        print("LIVE speech available: \(SpeechTranscriber.isAvailable), translation: \(await SubtitleTranslator.readiness(from: language.language))")
        let locale = try await SpeechRecognizer.locale(for: language)
        try await SpeechRecognizer.installModel(locale) { _ in }
        var lines: [String] = []
        for (span, file) in zip(spans, files) {
            let cues = CueBuilder.cues(from: try await SpeechRecognizer.words(in: file, locale: locale))
            for cue in cues { print("LIVE \(span.start + cue.start)-\(span.start + cue.end) \(cue.text)") }
            lines += cues.map(\.text)
        }
        #expect(!lines.isEmpty)
        guard language.needsTranslation else { return }
        let chinese = try await SubtitleTranslator.translate(lines, from: language.language)
        for line in chinese { print("LIVE zh \(line)") }
        #expect(chinese.count == lines.count && chinese.allSatisfy { !$0.isEmpty })
    }

    /// Prints how confident each installed model is on the clips in `GLIMMER_SUBTITLES_CLIPS` (comma-separated
    /// file URLs). Never downloads a model.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_SUBTITLES_CLIPS"] != nil)) func confidence() async throws {
        let clips = (ProcessInfo.processInfo.environment["GLIMMER_SUBTITLES_CLIPS"] ?? "").split(separator: ",")
            .compactMap { URL(string: String($0)) }
        let installed = await Set(SpeechTranscriber.installedLocales.map(\.identifier))
        for clip in clips {
            for language in SpokenLanguage.detectable {
                let locale = try await SpeechRecognizer.locale(for: language)
                guard installed.contains(locale.identifier) else { continue }
                let words = try await SpeechRecognizer.words(in: clip, locale: locale, confidence: true)
                let score = LanguageDetector.score(words).map { String(format: "%.3f", $0) } ?? "nil"
                print("LIVE score \(clip.lastPathComponent) model=\(locale.identifier) words=\(words.count) score=\(score) reads=\(LanguageDetector.textLanguage(words)?.rawValue ?? "nil") "
                      + words.map(\.text).joined().prefix(60))
            }
        }
    }

    /// Streams from a slow endpoint at `GLIMMER_SUBTITLES_API` (a base URL; use a local mock).
    @Test(.enabled(if: url("GLIMMER_SUBTITLES_API") != nil), arguments: ["slow", "json", "error"])
    func translator(model: String) async throws {
        let base = try #require(Self.url("GLIMMER_SUBTITLES_API")).absoluteString
        let translator = OpenAITranslator(config: OpenAIConfig(baseURL: base, model: model))
        let lines = (0..<12).map { "行\($0)" }
        let start = Date.now
        do {
            let result = try await translator.translate(lines, from: .japanese)
            print("LIVE api \(model) ok \(result.count) lines in \(Int(Date.now.timeIntervalSince(start))) s")
            #expect(model != "error" && result == (0..<12).map { "译文\($0)" })
        } catch let error as OpenAIError {
            print("LIVE api \(model) error: \(error.message)")
            #expect(model == "error")
        }
    }

    /// Translates real Japanese lines with the endpoint in `OPENAI_BASE_URL`, `OPENAI_API_KEY` and `OPENAI_MODEL`.
    /// Costs money on a paid service, so it also needs `GLIMMER_SUBTITLES_REAL_API=1`. Never prints the key.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_SUBTITLES_REAL_API"] == "1")) func realAPI() async throws {
        let environment = ProcessInfo.processInfo.environment
        let config = OpenAIConfig(baseURL: try #require(environment["OPENAI_BASE_URL"]),
                                  model: try #require(environment["OPENAI_MODEL"]),
                                  apiKey: environment["OPENAI_API_KEY"] ?? "")
        let lines = ["こんにちは、今日はいい天気ですね。", "駅の近くに新しい喫茶店ができたんだって。", "へえ、知らなかった。", "コーヒーがすごく美味しいらしいよ。",
                     "明日の午後三時に、", "一緒に行かない？", "ごめん、明日は仕事なんだ。", "じゃあ、来週の土曜日はどう？",
                     "うん、大丈夫。", "駅の前で待ち合わせしよう。", "電車が遅れたら連絡するね。", "楽しみにしてる！"]
        var translated: [String] = []
        for start in stride(from: 0, to: lines.count, by: config.batchSize) {
            let batch = Array(lines[start..<min(start + config.batchSize, lines.count)])
            let began = Date.now
            var translator = OpenAITranslator(config: config)
            translator.trace = { print("LIVE real batch@\(start) \($0) after \(String(format: "%.2f", Date.now.timeIntervalSince(began))) s") }
            do {
                let result = try await translator.translate(batch, from: .japanese, context: Array(lines[..<start].suffix(3)), title: "駅前の喫茶店")
                print("LIVE real batch@\(start) \(result.count)/\(batch.count) lines, total \(String(format: "%.2f", Date.now.timeIntervalSince(began))) s")
                #expect(result.count == batch.count)
                translated += result
            } catch let error as OpenAIError {
                Issue.record("LIVE real failed: \(error.message)")
                return
            }
        }
        for (source, text) in zip(lines, translated) { print("LIVE real \(source) => \(text)") }
    }

    /// The same single-line request as 「测试连接」 on the settings page.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_SUBTITLES_REAL_API"] == "1")) func realConnection() async throws {
        let environment = ProcessInfo.processInfo.environment
        let config = OpenAIConfig(baseURL: try #require(environment["OPENAI_BASE_URL"]),
                                  model: try #require(environment["OPENAI_MODEL"]),
                                  apiKey: environment["OPENAI_API_KEY"] ?? "")
        let lines = try await OpenAITranslator(config: config).translate(["こんにちは、今日はいい天気ですね。"], from: .japanese)
        print("LIVE connection \(lines)")
        #expect(lines.count == 1)
    }
}
