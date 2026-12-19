import Foundation
@preconcurrency import AVFoundation
import FrameCore

/// Reads the audio of an MP4 (remote or downloaded) span by span with `AVAssetReader`,
/// mixed down to 16 kHz mono PCM, which is all the speech model needs.
actor MP4AudioSource: AudioSpanSource {
    private let asset: AVURLAsset
    private var planned: [AudioSpan] = []

    static let sampleRate = 16_000

    init(variant: VideoVariant) {
        var options: [String: Any] = [:]
        if !variant.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = variant.headers }
        asset = AVURLAsset(url: variant.url, options: options)
    }

    func spans() async throws -> [AudioSpan] {
        let duration = try await asset.load(.duration).seconds
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw SubtitleError.noAudio }
        planned = AudioSpanPlanner.spans(duration: duration)
        return planned
    }

    func extract(_ index: Int, into directory: URL) async throws -> URL {
        guard planned.indices.contains(index),
              let track = try await asset.loadTracks(withMediaType: .audio).first else { throw SubtitleError.noAudio }
        let span = planned[index]
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 600),
                                       end: CMTime(seconds: span.end, preferredTimescale: 600))
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw SubtitleError.noAudio }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? SubtitleError.noAudio }

        var pcm = Data()
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = Data(count: length)
            let status = chunk.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            if status == kCMBlockBufferNoErr { pcm.append(chunk) }
        }
        if reader.status == .failed { throw reader.error ?? SubtitleError.noAudio }
        guard !pcm.isEmpty else { throw SubtitleError.noAudio }
        let file = directory.appending(path: "\(UUID().uuidString).wav")
        try WAVFile.data(pcm: pcm, sampleRate: Self.sampleRate).write(to: file)
        return file
    }
}

/// A minimal 16-bit mono WAV container.
enum WAVFile {
    static func data(pcm: Data, sampleRate: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + pcm.count))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))            // PCM
        append(UInt16(1))            // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}
