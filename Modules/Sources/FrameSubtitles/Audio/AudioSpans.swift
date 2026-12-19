import Foundation
import FrameCore

/// A stretch of a video whose audio is extracted and transcribed in one go.
public struct AudioSpan: Sendable, Equatable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    /// A stable name for caching, independent of the variant's URL.
    var key: String { String(format: "%.1f-%.1f", start, end) }
}

/// Produces the audio of a video span by span as a file the speech model can read.
protocol AudioSpanSource: Sendable {
    /// Splits the video into spans. Called once before extraction.
    func spans() async throws -> [AudioSpan]
    /// Writes the audio of one span to a file in `directory`; times in the file start at zero.
    func extract(_ index: Int, into directory: URL) async throws -> URL
}

enum AudioSpanPlanner {
    /// Target length of one span: long enough to keep most sentences whole,
    /// short enough that the first line appears within seconds.
    static let target = 20.0

    static func spans(duration: Double) -> [AudioSpan] {
        guard duration.isFinite, duration > 0 else { return [] }
        return stride(from: 0, to: duration, by: target).map { AudioSpan(start: $0, end: min(duration, $0 + target)) }
    }

    /// Groups consecutive segments into spans of about the target length.
    static func groups(_ segments: [HLSPlaylist.Segment]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var first = 0
        for index in segments.indices where segments[index].end - segments[first].start >= target {
            result.append(first..<(index + 1))
            first = index + 1
        }
        if first < segments.count {
            // Fold a short tail into the previous span.
            if let last = result.last, segments[segments.count - 1].end - segments[first].start < target / 3 {
                result[result.count - 1] = last.lowerBound..<segments.count
            } else {
                result.append(first..<segments.count)
            }
        }
        return result
    }
}

public enum SubtitleError: Error, Sendable, Equatable {
    case unsupportedStream(String)
    case unsupportedLanguage(String)
    case speechUnavailable
    case translationUnavailable
    case noAudio
    case apiNotConfigured

    public var message: String {
        switch self {
        case let .unsupportedStream(detail): "这个视频暂不支持字幕（\(detail)）"
        case let .unsupportedLanguage(name): "这台设备不支持识别\(name)"
        case .speechUnavailable: "这台设备不支持本机语音识别"
        case .translationUnavailable: "这台设备不支持翻译成中文"
        case .noAudio: "没有找到视频的音轨"
        case .apiNotConfigured: "请先在「我的 → 字幕」里填写翻译接口"
        }
    }
}
