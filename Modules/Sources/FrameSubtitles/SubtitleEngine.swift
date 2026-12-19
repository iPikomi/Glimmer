import Foundation
@preconcurrency import AVFoundation
import Observation
import Translation
import FrameCore
import FrameNetwork

/// Subtitles for the video that is playing: extracts the audio around the playhead,
/// transcribes it on device and translates each line into Chinese, a little ahead of playback.
@MainActor @Observable
public final class SubtitleEngine {
    public enum Status: Equatable, Sendable {
        case off
        case preparing
        /// Trying speech models on the audio to find the video's language.
        case detectingLanguage
        case downloadingModel(Double)
        /// The person has to allow downloading the translation languages.
        case needsTranslationDownload
        case working
        case failed(String)
    }

    public private(set) var enabled: Bool
    public private(set) var status: Status = .off
    public private(set) var preferences: SubtitlePreferences
    /// The line to show now.
    public private(set) var line: SubtitleCue?
    /// Width over height of the picture, so lines sit on it rather than on the black bars.
    public private(set) var videoAspect: Double = 16.0 / 9
    /// Set while the translation languages must be downloaded; the player page
    /// attaches `.translationTask` with it so the system can ask.
    public private(set) var translationDownload: TranslationSession.Configuration?
    /// Seconds of video ahead of the playhead that already have subtitles.
    public private(set) var readyAhead: Double = 0
    /// Translation failed for some lines; they show the original text.
    public private(set) var translationIssue = false
    /// Why translation failed, when the service said so.
    public private(set) var translationIssueMessage: String?
    /// The language found for this video when the setting is 自动识别.
    public private(set) var detectedLanguage: SpokenLanguage?

    @ObservationIgnored private weak var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var mediaKey: String?
    @ObservationIgnored private var variant: VideoVariant?
    @ObservationIgnored private var title: String?
    @ObservationIgnored private var translationJob: Task<Void, Never>?
    @ObservationIgnored private var cues: [SubtitleCue] = []
    @ObservationIgnored private var done: Set<String> = []
    @ObservationIgnored private var spans: [AudioSpan] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    /// After a failed translation, try again no sooner than this.
    @ObservationIgnored private var translationRetryAt = Date.distantPast

    static let enabledKey = "subtitles.enabled"
    static let detectedKey = "subtitles.detectedLanguages"
    /// How far ahead of the playhead to keep subtitles ready.
    static let lookahead = 75.0

    public init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        preferences = .load()
    }

    // MARK: Player wiring

    public func bind(_ player: AVPlayer) {
        guard timeObserver == nil else { return }
        // The 字幕 settings page may have changed them while the player was away.
        preferences = .load()
        translationIssue = false
        translationIssueMessage = nil
        translationRetryAt = .distantPast
        reloadLines()
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.updateAspect()
                self?.show(at: time.seconds)
            }
        }
        restart()
    }

    /// The player page went away: stop working until it comes back.
    public func unbind() {
        task?.cancel()
        task = nil
        translationJob?.cancel()
        translationJob = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        line = nil
        if enabled { status = .off }
    }

    /// Called whenever the player opens a stream. A different episode starts over;
    /// another quality of the same episode keeps the lines already made.
    public func setMedia(key: String, variant: VideoVariant, title: String? = nil) {
        let sameMedia = key == mediaKey
        mediaKey = key
        self.variant = variant
        self.title = title
        if !sameMedia {
            detectedLanguage = nil
            reloadLines()
        }
        restart()
    }

    // MARK: Settings

    public func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if !on { line = nil }
        restart()
    }

    public func update(_ newValue: SubtitlePreferences) {
        guard newValue != preferences else { return }
        let languageChanged = newValue.language != preferences.language
        let serviceChanged = newValue.service != preferences.service
        preferences = newValue
        newValue.save()
        if languageChanged { detectedLanguage = nil }
        if languageChanged || serviceChanged { reloadLines() }
        translationIssue = false
        translationIssueMessage = nil
        translationRetryAt = .distantPast
        restart()
    }

    /// The system finished (or the person declined) downloading translation languages.
    public func translationDownloadFinished(_ succeeded: Bool) {
        translationDownload = nil
        if !succeeded {
            // Keep the original text rather than stopping.
            translationIssue = true
        }
    }

    // MARK: Work

    private func restart() {
        task?.cancel()
        task = nil
        translationJob?.cancel()
        translationJob = nil
        translationDownload = nil
        guard enabled, timeObserver != nil, let variant, let mediaKey else {
            status = .off
            return
        }
        status = .preparing
        task = Task { [weak self] in await self?.run(variant: variant, key: mediaKey) }
    }

    private func run(variant: VideoVariant, key: String) async {
        let preferences = preferences
        do {
            guard SpeechRecognizer.isAvailable else { throw SubtitleError.speechUnavailable }
            let source: any AudioSpanSource
            switch variant.format {
            case .hls:
                guard !variant.url.isFileURL else { throw SubtitleError.unsupportedStream("已离线保存的 HLS") }
                source = HLSAudioSource(variant: variant)
            case .mp4:
                source = MP4AudioSource(variant: variant)
            }
            spans = try await source.spans()
            try Task.checkCancellation()
            let directory = FileManager.default.temporaryDirectory.appending(path: "subtitles", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            let language: SpokenLanguage
            if preferences.language == .auto {
                language = try await detectLanguage(source: source, directory: directory, key: key)
            } else {
                language = preferences.language
            }
            let locale = try await SpeechRecognizer.locale(for: language)
            try await install(locale)
            try Task.checkCancellation()
            let translates = preferences.translates && language.needsTranslation
            var remote: OpenAITranslator?
            if translates {
                switch preferences.service {
                case .system:
                    if !translationIssue { try await prepareTranslation(language) }
                case .openAI:
                    let config = OpenAIConfig.load()
                    guard config.isComplete else { throw SubtitleError.apiNotConfigured }
                    remote = OpenAITranslator(config: config)
                }
            }
            status = .working

            var failures = 0
            while !Task.isCancelled {
                let now = playhead
                updateReadyAhead(now)
                // Translation runs beside recognition, so a slow service never holds up the original lines.
                if translates, translationJob == nil, !translationIssue || Date.now >= translationRetryAt {
                    startTranslation(around: now, language: language, remote: remote)
                }
                guard let index = nextSpan(after: now) else {
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                do {
                    let file = try await source.extract(index, into: directory)
                    defer { try? FileManager.default.removeItem(at: file) }
                    let words = try await SpeechRecognizer.words(in: file, locale: locale)
                    try Task.checkCancellation()
                    merge(words, span: spans[index])
                    failures = 0
                } catch let error as SubtitleError {
                    throw error
                } catch {
                    try Task.checkCancellation()
                    failures += 1
                    if failures >= 3 { throw error }
                    try await Task.sleep(for: .seconds(2 * failures))
                }
            }
        } catch is CancellationError {
        } catch let error as SubtitleError {
            if !Task.isCancelled { status = .failed(error.message) }
        } catch {
            if !Task.isCancelled { status = .failed("字幕生成失败：\(SourceError.message(mapNetworkError(error)))") }
        }
    }

    private func install(_ locale: Locale) async throws {
        let before = status
        try await SpeechRecognizer.installModel(locale) { [weak self] fraction in
            guard let self, self.status != .working else { return }
            if fraction > 0, fraction < 1 { self.status = .downloadingModel(fraction) }
        }
        if case .downloadingModel = status { status = before }
    }

    // MARK: Language

    private static func storedDetection(_ key: String) -> SpokenLanguage? {
        let all = UserDefaults.standard.dictionary(forKey: detectedKey) as? [String: String]
        return all?[key].flatMap(SpokenLanguage.init)
    }

    private static func storeDetection(_ language: SpokenLanguage, for key: String) {
        var all = UserDefaults.standard.dictionary(forKey: detectedKey) as? [String: String] ?? [:]
        if all.count > 500 { all.removeAll() }
        all[key] = language.rawValue
        UserDefaults.standard.set(all, forKey: detectedKey)
    }

    /// Finds the video's language. Tries the likeliest language on the audio at the playhead;
    /// when the model isn't sure, tries the others on the same audio and keeps the best.
    /// The lines recognised on the way are kept, so detection costs no extra wait.
    private func detectLanguage(source: any AudioSpanSource, directory: URL, key: String) async throws -> SpokenLanguage {
        if let known = Self.storedDetection(key) {
            adopt(known)
            return known
        }
        status = .detectingLanguage
        let candidates = LanguageDetector.candidates(title: title)
        let first = candidates[0]
        var files: [(index: Int, url: URL)] = []
        defer { for file in files { try? FileManager.default.removeItem(at: file.url) } }
        // Intros are often music: move on until a stretch has enough speech, up to a few spans.
        let start = nextSpan(after: playhead) ?? 0
        for index in start..<max(start, min(start + 4, spans.count)) {
            try Task.checkCancellation()
            let file = try await source.extract(index, into: directory)
            files.append((index, file))
            guard let heard = try await probe(file, as: first, download: true),
                  LanguageDetector.score(heard) != nil else { continue }
            let chosen = try await LanguageDetector.choose(candidates) { language in
                language == first ? heard : try await self.probe(file, as: language, download: true)
            }
            if let chosen { return settle(chosen, span: spans[index], key: key) }
        }
        // A model may also hear nothing in a language it doesn't know (Chinese does with Korean).
        // That looks the same as no speech, so it isn't worth downloading models to find out.
        for file in files {
            let chosen = try await LanguageDetector.choose(Array(candidates.dropFirst())) { language in
                try await self.probe(file.url, as: language, download: false)
            }
            if let chosen { return settle(chosen, span: spans[file.index], key: key) }
        }
        // No clear speech found: go with the likeliest and decide again next time.
        let fallback = candidates[0]
        adopt(fallback)
        return fallback
    }

    /// Recognises a stretch as one language, or returns nil when its model can't be used here.
    private func probe(_ file: URL, as language: SpokenLanguage, download: Bool) async throws -> [TimedWord]? {
        guard let locale = try? await SpeechRecognizer.locale(for: language) else { return nil }
        if !(await SpeechRecognizer.isInstalled(locale)) {
            guard download else { return nil }
            do {
                try await install(locale)
            } catch {
                try Task.checkCancellation()
                return nil
            }
        }
        status = .detectingLanguage
        let words = try await SpeechRecognizer.words(in: file, locale: locale, confidence: true)
        try Task.checkCancellation()
        return words
    }

    private func settle(_ chosen: (language: SpokenLanguage, words: [TimedWord]), span: AudioSpan, key: String) -> SpokenLanguage {
        Self.storeDetection(chosen.language, for: key)
        adopt(chosen.language)
        merge(chosen.words, span: span)
        return chosen.language
    }

    /// Uses a detected language: its lines may already be cached from an earlier visit.
    private func adopt(_ language: SpokenLanguage) {
        guard detectedLanguage != language || cues.isEmpty else { return }
        detectedLanguage = language
        reloadLines()
    }

    private var activeLanguage: SpokenLanguage? {
        preferences.language == .auto ? detectedLanguage : preferences.language
    }

    // MARK: Translation

    private func prepareTranslation(_ language: SpokenLanguage) async throws {
        switch await SubtitleTranslator.readiness(from: language.language) {
        case .ready: return
        case .unsupported: throw SubtitleError.translationUnavailable
        case .needsDownload:
            status = .needsTranslationDownload
            translationDownload = TranslationSession.Configuration(source: language.language, target: SubtitleTranslator.target)
            while translationDownload != nil {
                try await Task.sleep(for: .milliseconds(300))
            }
            status = .preparing
        }
    }

    /// Translates the untranslated lines nearest the playhead in the background.
    private func startTranslation(around now: Double, language: SpokenLanguage, remote: OpenAITranslator?) {
        // Small batches come back quickly; the line on screen goes first.
        let limit = remote?.config.batchSize ?? 40
        let pending = cues.indices.filter {
            cues[$0].translation == nil && cues[$0].end > now - 2 && cues[$0].start < now + Self.lookahead
        }.prefix(limit)
        guard !pending.isEmpty else { return }
        let ids = pending.map { cues[$0].id }
        let texts = pending.map { cues[$0].text }
        let first = pending.first ?? 0
        let context = cues[max(0, first - 3)..<first].map(\.text)
        let title = title
        translationJob = Task { [weak self] in
            do {
                let lines: [String]
                if let remote {
                    lines = try await remote.translate(texts, from: language, context: context, title: title)
                } else {
                    lines = try await SubtitleTranslator.translate(texts, from: language.language)
                }
                guard let self, !Task.isCancelled else { return }
                for (id, text) in zip(ids, lines) {
                    if let index = cues.firstIndex(where: { $0.id == id }) { cues[index].translation = text }
                }
                saveCache()
                show(at: playhead)
                translationIssue = false
                translationIssueMessage = nil
                translationJob = nil
            } catch {
                guard let self, !Task.isCancelled else { return }
                translationIssue = true
                translationIssueMessage = (error as? OpenAIError)?.message ?? Self.describe(error)
                // The on-device service fails the same way again; a remote one may recover.
                translationRetryAt = remote == nil ? .distantFuture : Date.now.addingTimeInterval(15)
                translationJob = nil
            }
        }
    }

    private static func describe(_ error: any Error) -> String? {
        if let url = error as? URLError {
            switch url.code {
            case .timedOut: return "翻译接口响应超时"
            case .notConnectedToInternet, .networkConnectionLost: return "网络连接中断"
            case .cannotFindHost, .cannotConnectToHost: return "连不上翻译接口"
            default: return url.localizedDescription
            }
        }
        return nil
    }

    private var playhead: Double {
        let seconds = player?.currentTime().seconds ?? 0
        return seconds.isFinite ? max(0, seconds) : 0
    }

    /// The first span at or after the playhead, within the look-ahead, that has no lines yet.
    private func nextSpan(after now: Double) -> Int? {
        spans.indices.first { index in
            let span = spans[index]
            return span.end > now && span.start < now + Self.lookahead && !done.contains(span.key)
        }
    }

    private func merge(_ words: [TimedWord], span: AudioSpan) {
        let made = CueBuilder.cues(from: words).map { cue in
            SubtitleCue(start: cue.start + span.start, end: min(cue.end + span.start, span.end + 1), text: cue.text)
        }
        cues.removeAll { $0.start >= span.start && $0.start < span.end }
        cues.append(contentsOf: made)
        cues.sort { $0.start < $1.start }
        done.insert(span.key)
        saveCache()
        show(at: playhead)
        updateReadyAhead(playhead)
    }

    private func updateReadyAhead(_ now: Double) {
        var reach = now
        for span in spans where span.end > reach {
            guard span.start <= reach + 0.5, done.contains(span.key) else { break }
            reach = span.end
        }
        readyAhead = max(0, reach - now)
    }

    private func updateAspect() {
        guard let size = player?.currentItem?.presentationSize, size.width > 0, size.height > 0 else { return }
        let aspect = size.width / size.height
        if abs(aspect - videoAspect) > 0.01 { videoAspect = aspect }
    }

    private func show(at time: Double) {
        guard enabled, time.isFinite else {
            if line != nil { line = nil }
            return
        }
        let next = CueBuilder.cue(at: time, in: cues)
        if next != line { line = next }
    }

    // MARK: Cache

    private struct CacheFile: Codable {
        var done: [String]
        var cues: [SubtitleCue]
        /// Who made the translations; absent in files from before there was a choice.
        var translator: String?
    }

    private var translatorIdentity: String {
        preferences.service == .system ? "system" : OpenAIConfig.load().identity
    }

    private func reloadLines() {
        if preferences.language == .auto, let mediaKey, detectedLanguage == nil {
            detectedLanguage = Self.storedDetection(mediaKey)
        }
        cues = []
        done = []
        line = nil
        loadCache()
    }

    private var cacheURL: URL? {
        guard let mediaKey, let language = activeLanguage else { return nil }
        let name = Data("\(mediaKey)|\(language.rawValue)".utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "Subtitles", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: String(name.prefix(180)) + ".json")
    }

    private func loadCache() {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL),
              let file = try? JSONDecoder().decode(CacheFile.self, from: data) else { return }
        cues = file.cues.sorted { $0.start < $1.start }
        done = Set(file.done)
        // Keep the recognised text, but translate again with the service chosen now.
        if (file.translator ?? "system") != translatorIdentity {
            for index in cues.indices { cues[index].translation = nil }
        }
    }

    private func saveCache() {
        guard let cacheURL else { return }
        let file = CacheFile(done: Array(done), cues: cues, translator: translatorIdentity)
        try? JSONEncoder().encode(file).write(to: cacheURL, options: .atomic)
    }
}
