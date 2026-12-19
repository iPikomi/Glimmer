import AVFoundation
import FrameCore
import FrameUI
import Testing
@testable import FeaturePlayer

@MainActor
struct PlayerModelTests {
    private func launch(seconds: Double = 0) -> ReaderLaunch {
        let ref = MediaRef(source: "sample", kind: .video, id: "demo")
        let units = (0..<2).map { MediaUnit(ref: UnitRef(media: ref, id: String($0)), title: String($0), index: $0) }
        return ReaderLaunch(media: MediaSummary(ref: ref, title: "Demo"), units: units, index: 0,
                            position: .time(seconds: seconds, duration: 20))
    }

    @Test func fallbackUsesNextFreshRemoteMP4Only() {
        let url = URL(string: "https://example.org/video")!
        let high = VideoVariant(label: "1080p", url: url, format: .mp4)
        let medium = VideoVariant(label: "720p", url: url, format: .mp4)
        let low = VideoVariant(label: "360p", url: url, format: .mp4)
        let expired = VideoVariant(label: "900p", url: url, format: .mp4, expiresAt: .distantPast)
        let hls = VideoVariant(label: "960p", url: url, format: .hls)
        let local = VideoVariant(label: "800p", url: URL(filePath: "/video.mp4"), format: .mp4)
        let variants = [low, high, hls, expired, local, medium]
        #expect(PlayerModel.lowerQuality(than: high, in: variants) == medium)
        for choice in [low, local, hls] {
            #expect(PlayerModel.lowerQuality(than: choice, in: variants) == nil)
        }
    }

    @Test func cancelledLoadCannotOverrideNewEpisode() async throws {
        var first: CheckedContinuation<VideoStreams, any Error>?
        let model = PlayerModel(launch: launch(seconds: 6), loadStreams: { unit in
            if unit.id == "0" {
                return try await withCheckedThrowingContinuation { first = $0 }
            }
            throw SourceError.offline
        }, onProgress: { _, _ in Issue.record("No episode started") })
        model.load()
        let deadline = ContinuousClock.now + .seconds(5)
        while first == nil, ContinuousClock.now < deadline { await Task.yield() }
        let request = try #require(first)
        model.select(1)
        request.resume(throwing: SourceError.timeout)
        while model.loading, ContinuousClock.now < deadline { await Task.yield() }
        #expect(model.index == 1)
        #expect(model.error == .offline)
        #expect(model.resumedFrom == nil)
        #expect(model.player.currentItem == nil)
        model.stop()
    }

    @Test func inlinePreparesButDoesNotPlayOrLogUntilTapped() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try silentTrack(at: url)
        var saved = [Int]()
        let model = PlayerModel(launch: launch(seconds: 6), autoplay: false, loadStreams: { _ in
            VideoStreams(variants: [VideoVariant(label: "本地", url: url, format: .mp4)])
        }, onProgress: { launch, _ in saved.append(launch.index) })
        model.start()
        defer { model.stop() }
        let deadline = ContinuousClock.now + .seconds(8)
        while model.player.currentItem?.status != .readyToPlay, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let item = try #require(model.player.currentItem)
        #expect(model.player.timeControlStatus == .paused)
        #expect(model.player.currentTime().seconds == 0)
        model.pageDisappeared()
        #expect(saved.isEmpty)
        model.start()
        model.requestPlay()
        while model.opening, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.player.currentItem === item)
        #expect(model.player.timeControlStatus == .playing)
        #expect(model.player.currentTime().seconds >= 5)
        model.pageDisappeared()
        #expect(saved.last == 0)
        model.start()
        #expect(!model.playRequested)
        #expect(model.player.timeControlStatus == .paused)
    }

    /// A silent local track drives the real player and its time observers without a network.
    @Test func resumeAndReturnReusePlaybackItem() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try silentTrack(at: url)
        var requests = 0
        var saved: [Int] = []
        let model = PlayerModel(launch: launch(seconds: 6), loadStreams: { _ in
            requests += 1
            return VideoStreams(variants: [VideoVariant(label: "本地", url: url, format: .mp4)])
        }, onProgress: { launch, _ in saved.append(launch.index) })
        model.start()
        defer { model.stop() }
        let deadline = ContinuousClock.now + .seconds(8)
        while model.player.timeControlStatus != .playing || model.opening {
            if model.error != nil || ContinuousClock.now >= deadline { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(model.player.timeControlStatus == .playing)
        #expect(model.player.currentTime().seconds >= 5)
        let item = try #require(model.player.currentItem)
        model.pageDisappeared()
        #expect(model.player.rate == 0)
        #expect(saved.last == 0)
        model.start()
        #expect(model.player.currentItem === item)
        #expect(requests == 1)
        model.player.pause()
        model.pageDisappeared()
        model.start()
        #expect(model.player.timeControlStatus == .paused)
        model.select(1)
        #expect(model.player.currentItem == nil)
        #expect(!saved.contains(1))
    }

    private func silentTrack(at url: URL) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160000))
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData?[0].update(repeating: 0, count: Int(buffer.frameLength))
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }
}
