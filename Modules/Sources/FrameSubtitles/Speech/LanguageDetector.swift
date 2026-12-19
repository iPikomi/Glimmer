import Foundation
import NaturalLanguage

/// Picks the spoken language of a video: a first guess from its title, checked against
/// how confidently each speech model recognises a stretch of its audio.
enum LanguageDetector {
    /// Mean confidence at which a language is taken without trying others, when the text agrees.
    /// A wrong model can still be fairly sure of itself: the Chinese model measured 0.71 on Japanese
    /// and 0.83 on English speech, against 0.98 on Chinese.
    static let confident = 0.85
    /// Fewer recognised words than this says too little about the language.
    static let minimumWords = 4

    /// The detectable languages in the order to try them, the title's language first.
    /// Video titles on Chinese sites are often translated, so a Chinese title only moves
    /// Chinese ahead of English and Korean; Japanese stays first.
    static func candidates(title: String?) -> [SpokenLanguage] {
        var order = SpokenLanguage.detectable
        guard let guess = guess(title: title) else { return order }
        order.removeAll { $0 == guess }
        order.insert(guess, at: guess == .chinese ? 1 : 0)
        return order
    }

    static func guess(title: String?) -> SpokenLanguage? { guess(text: title) }

    static func guess(text title: String?) -> SpokenLanguage? {
        guard let title, !title.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.japanese, .english, .korean, .simplifiedChinese, .traditionalChinese]
        recognizer.processString(title)
        guard let (language, probability) = recognizer.languageHypotheses(withMaximum: 1).first, probability >= 0.6 else {
            return nil
        }
        switch language {
        case .japanese: return .japanese
        case .english: return .english
        case .korean: return .korean
        case .simplifiedChinese, .traditionalChinese: return .chinese
        default: return nil
        }
    }

    /// How well a model recognised a stretch: mean word confidence, or nil with too few words to judge.
    static func score(_ words: [TimedWord]) -> Double? {
        let rated = words.compactMap { word -> Double? in
            guard !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return word.confidence
        }
        guard rated.count >= minimumWords else { return nil }
        return rated.reduce(0, +) / Double(rated.count)
    }

    /// The language the recognised text reads as. Models given another language tend to write
    /// that language's words, which says more than their confidence.
    static func textLanguage(_ words: [TimedWord]) -> SpokenLanguage? { guess(text: words.map(\.text).joined()) }

    /// Compares models on one stretch of audio, starting with the result of the first candidate.
    /// Tries the language its text reads as next, and stops at the first model that is sure.
    /// `recognize` returns nil for a language that can't be tried.
    @MainActor
    static func choose(_ candidates: [SpokenLanguage],
                       recognize: @MainActor (SpokenLanguage) async throws -> [TimedWord]?) async throws -> (SpokenLanguage, [TimedWord])? {
        var remaining = candidates
        var results: [SpokenLanguage: [TimedWord]] = [:]
        var agreeing: [(SpokenLanguage, Double)] = []
        var others: [(SpokenLanguage, Double)] = []
        while !remaining.isEmpty {
            let language = remaining.removeFirst()
            guard let words = try await recognize(language), let score = score(words) else { continue }
            results[language] = words
            let read = textLanguage(words)
            if read == nil || read == language {
                if read == language, score >= confident { return (language, words) }
                agreeing.append((language, score))
            } else {
                others.append((language, score))
            }
            if let read, let position = remaining.firstIndex(of: read) {
                remaining.insert(remaining.remove(at: position), at: 0)
            }
        }
        guard let chosen = best(agreeing) ?? best(others) else { return nil }
        return (chosen, results[chosen] ?? [])
    }

    /// The best-scoring language among those tried; ties keep the earlier (more likely) one.
    static func best(_ scores: [(SpokenLanguage, Double)]) -> SpokenLanguage? {
        scores.reduce(nil as (SpokenLanguage, Double)?) { best, next in
            guard let best else { return next }
            return next.1 > best.1 + 0.02 ? next : best
        }?.0
    }
}
