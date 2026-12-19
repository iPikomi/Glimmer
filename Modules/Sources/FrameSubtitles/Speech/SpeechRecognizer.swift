import Foundation
@preconcurrency import AVFoundation
import Speech

/// On-device speech recognition with the iOS 26 `SpeechAnalyzer`. Audio never leaves the phone.
enum SpeechRecognizer {
    static var isAvailable: Bool { SpeechTranscriber.isAvailable }

    /// The model's locale for a spoken language, or an error when this device can't transcribe it.
    static func locale(for language: SpokenLanguage) async throws -> Locale {
        guard SpeechTranscriber.isAvailable else { throw SubtitleError.speechUnavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
            throw SubtitleError.unsupportedLanguage(language.label)
        }
        return locale
    }

    static func isInstalled(_ locale: Locale) async -> Bool {
        await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    static func makeTranscriber(_ locale: Locale, confidence: Bool = false) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                          attributeOptions: confidence ? [.audioTimeRange, .transcriptionConfidence] : [.audioTimeRange])
    }

    /// Downloads the language model the first time. Reports progress from 0 to 1.
    static func installModel(_ locale: Locale, progress: @escaping @MainActor (Double) -> Void) async throws {
        let transcriber = makeTranscriber(locale)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        let observer = Task { @MainActor in
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { observer.cancel() }
        try await request.downloadAndInstall()
    }

    /// Transcribes one audio file into timed words, with times from the start of the file.
    static func words(in file: URL, locale: Locale, confidence: Bool = false) async throws -> [TimedWord] {
        let audio = try AVAudioFile(forReading: file)
        let transcriber = makeTranscriber(locale, confidence: confidence)
        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: .init(priority: .userInitiated, modelRetention: .lingering))
        let collector = Task {
            var words: [TimedWord] = []
            for try await result in transcriber.results where result.isFinal {
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let text = String(result.text[run.range].characters)
                    words.append(TimedWord(text: text, start: range.start.seconds, end: range.end.seconds,
                                           confidence: confidence ? run.transcriptionConfidence : nil))
                }
            }
            return words
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return try await collector.value.sorted { $0.start < $1.start }
    }
}
