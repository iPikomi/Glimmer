import Foundation

/// One subtitle line, in seconds of the video's own timeline.
public struct SubtitleCue: Codable, Hashable, Sendable, Identifiable {
    public var start: Double
    public var end: Double
    public var text: String
    public var translation: String?

    public var id: String { "\(Int(start * 1000))-\(Int(end * 1000))" }

    public init(start: Double, end: Double, text: String, translation: String? = nil) {
        self.start = start
        self.end = end
        self.text = text
        self.translation = translation
    }
}

/// Recognised words with their times, as the speech model reports them.
public struct TimedWord: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double
    /// The model's confidence from 0 to 1, when asked for.
    public var confidence: Double?

    public init(text: String, start: Double, end: Double, confidence: Double? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.confidence = confidence
    }
}

/// Groups recognised words into lines that fit on screen and read naturally:
/// a line ends at sentence punctuation, a pause, or when it gets too long.
public enum CueBuilder {
    static let sentenceEnds: Set<Character> = ["。", "！", "？", "!", "?", ".", "…", "♪"]
    static let softEnds: Set<Character> = ["、", "，", ",", "；", ";"]

    public static func cues(from words: [TimedWord], maxDuration: Double = 6, maxLength: Int? = nil,
                            pause: Double = 0.9) -> [SubtitleCue] {
        var result: [SubtitleCue] = []
        var line: [TimedWord] = []

        func joined(_ words: some Sequence<TimedWord>) -> String {
            words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func emit(_ count: Int) {
            let words = line.prefix(count)
            // The model puts spaces before full-width punctuation.
            let text = joined(words).replacing(/\s+([、，。！？；…])/) { String($0.output.1) }
            if let first = words.first, let last = words.last, !text.isEmpty {
                result.append(SubtitleCue(start: first.start, end: max(last.end, first.start + 0.6), text: text))
            }
            line.removeFirst(count)
        }
        func endsSoftly(_ word: TimedWord) -> Bool {
            word.text.trimmingCharacters(in: .whitespaces).last.map(softEnds.contains) ?? false
        }

        for word in words where !word.text.isEmpty {
            if let previous = line.last, word.start - previous.end > pause { emit(line.count) }
            line.append(word)
            let text = joined(line)
            let limit = maxLength ?? (isWide(text) ? 26 : 72)
            if let last = text.last, sentenceEnds.contains(last) {
                emit(line.count)
            } else if text.count >= limit || word.end - line[0].start >= maxDuration {
                // Too long: break after the last comma rather than inside a phrase, when there is one.
                emit(line.lastIndex(where: endsSoftly).map { $0 + 1 } ?? line.count)
            } else if endsSoftly(word), text.count >= limit * 2 / 3 {
                emit(line.count)
            }
        }
        emit(line.count)
        return result
    }

    /// Chinese, Japanese and Korean lines hold fewer characters than Latin ones.
    static func isWide(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }
    }

    /// The cue showing at a time, from cues sorted by start.
    public static func cue(at time: Double, in cues: [SubtitleCue]) -> SubtitleCue? {
        var low = 0
        var high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let candidate = cues[low - 1]
        // Hold a line a little past its last word so it can be read.
        let next = low < cues.count ? cues[low].start : .infinity
        return time <= min(candidate.end + 0.8, next) ? candidate : nil
    }
}
