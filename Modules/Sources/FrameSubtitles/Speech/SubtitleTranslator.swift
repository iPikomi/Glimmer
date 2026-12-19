import Foundation
import Translation

/// Translates subtitle lines into Simplified Chinese with Apple's on-device Translation.
enum SubtitleTranslator {
    static let target = Locale.Language(identifier: "zh-Hans")

    enum Readiness { case ready, needsDownload, unsupported }

    static func readiness(from source: Locale.Language) async -> Readiness {
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: .ready
        case .supported: .needsDownload
        default: .unsupported
        }
    }

    /// Translates lines in one batch. Returns translations in the same order.
    /// `TranslationSession` isn't Sendable, so each batch makes its own and never shares it.
    nonisolated static func translate(_ lines: [String], from language: Locale.Language) async throws -> [String] {
        guard !lines.isEmpty else { return [] }
        let session = TranslationSession(installedSource: language, target: target)
        let requests = lines.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) }
        let responses = try await session.translations(from: requests)
        var result = lines.map { _ in "" }
        for response in responses {
            if let id = response.clientIdentifier, let index = Int(id), result.indices.contains(index) {
                result[index] = response.targetText
            }
        }
        return result
    }
}
