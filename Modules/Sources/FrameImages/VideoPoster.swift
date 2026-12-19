import AVFoundation
import CoreImage
import FrameCore
import UIKit

/// HLS media playlists need not include an I-frame playlist. Decode a single
/// stationary frame on an isolated, paused item without starting playback.
enum VideoPoster {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    @MainActor
    static func frame(_ variant: VideoVariant) async throws -> UIImage {
        let options = variant.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": variant.headers]
        let item = AVPlayerItem(asset: AVURLAsset(url: variant.url, options: options))
        item.preferredForwardBufferDuration = 1
        item.preferredMaximumResolution = CGSize(width: 960, height: 960)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        let player = AVPlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.replaceCurrentItem(with: item)
        defer {
            item.cancelPendingSeeks()
            player.replaceCurrentItem(with: nil)
            item.remove(output)
        }

        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        var sought = false
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if item.status == .failed { throw item.error ?? SourceError.notFound }
            if item.status == .readyToPlay {
                if !sought {
                    // Skip a possible black opening frame, staying in the first segment.
                    let seconds = min(1, item.duration.seconds * 0.2)
                    let target = CMTime(seconds: seconds.isFinite && seconds > 0 ? seconds : 0, preferredTimescale: 600)
                    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: CMTime(value: 1, timescale: 4)) { _ in }
                    sought = true
                } else if let buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) {
                    let source = CIImage(cvPixelBuffer: buffer)
                    let scale = min(1, 960 / max(source.extent.width, source.extent.height))
                    let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    guard let cg = context.createCGImage(image, from: image.extent) else { throw SourceError.notFound }
                    return UIImage(cgImage: cg)
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw SourceError.timeout
    }
}
