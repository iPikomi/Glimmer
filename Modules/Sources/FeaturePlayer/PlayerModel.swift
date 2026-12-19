import Foundation
import AVFoundation
import Observation
import FrameCore
import FrameUI
import FrameSubtitles
import FrameDownloads

/// Plays the episodes of one work: picks a quality, resumes from the saved time,
/// saves progress every few seconds and moves on to the next episode at the end.
@MainActor @Observable
final class PlayerModel {
    let launch: ReaderLaunch
    @ObservationIgnored let loadStreams: @MainActor (UnitRef) async throws -> VideoStreams
    @ObservationIgnored let onProgress: @MainActor (ReaderLaunch, PlaybackPosition) -> Void

    let player = AVPlayer()
    /// Subtitles for whatever is playing.
    let subtitles = SubtitleEngine()
    private(set) var playRequested: Bool
    private let autoplay: Bool
    private(set) var index: Int
    private(set) var variants: [VideoVariant] = []
    private(set) var variant: VideoVariant?
    private(set) var loading = false
    private(set) var error: SourceError?
    /// Seconds playback resumed from, shown briefly.
    private(set) var resumedFrom: Double?
    /// The item is set but no frame has played yet (opening the file, first seek).
    private(set) var opening = false
    /// Playback stopped to wait for data.
    private(set) var buffering = false
    /// Seconds buffered ahead of the playhead, shown while waiting.
    private(set) var bufferedAhead: Double = 0
    /// Playhead, length and buffered end in seconds, for the progress bar.
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var loadedUntil: Double = 0
    /// Playing or waiting to play; false once paused.
    private(set) var isPlaying = false
    /// The chosen speed. A long press doubles it for a moment without changing this.
    private(set) var rate: Float = 1
    /// Full screen or picture in picture: leaving the page must not stop playback then.
    @ObservationIgnored var presentationDetached = false

    @ObservationIgnored private var pendingSeconds: Double = 0
    @ObservationIgnored private var resumeOnReturn = false
    @ObservationIgnored private var canStepDown = true
    @ObservationIgnored private var refreshedClip = false
    @ObservationIgnored private var waitTask: Task<Void, Never>?
    @ObservationIgnored private var failureObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var lastSaved: Double = 0
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?

    static let qualityKey = "player.quality"
    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2, 3]

    init(launch: ReaderLaunch, autoplay: Bool = true,
         loadStreams: @escaping @MainActor (UnitRef) async throws -> VideoStreams,
         onProgress: @escaping @MainActor (ReaderLaunch, PlaybackPosition) -> Void) {
        self.launch = launch
        self.autoplay = autoplay
        playRequested = autoplay
        self.loadStreams = loadStreams
        self.onProgress = onProgress
        index = min(max(0, launch.index), max(0, launch.units.count - 1))
        if case let .time(seconds, duration) = launch.position, seconds.isFinite,
           seconds >= 3, duration <= 0 || seconds <= duration - 3 {
            pendingSeconds = seconds
            resumedFrom = seconds
        }
    }

    var unit: MediaUnit? { launch.units.indices.contains(index) ? launch.units[index] : nil }
    var hasNext: Bool { index + 1 < launch.units.count }

    // MARK: Lifecycle

    func start() {
        guard timeObserver == nil else { return }
        subtitles.bind(player)
        player.automaticallyWaitsToMinimizeStalling = true
        player.defaultRate = rate
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateStatus() }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                                 object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.failed(item) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil,
                                                             queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.didFinish(item) }
        }
        // Coming back from a page that covered this one: keep the item that is playing.
        if let item = player.currentItem, item.status != .failed, error == nil {
            observeFailure(item)
            if resumeOnReturn && playRequested { player.play() }
        } else {
            load()
        }
        resumeOnReturn = false
    }

    /// The page went away. Full screen and picture in picture cover or leave the page while
    /// still playing, so they keep going.
    func pageDisappeared() {
        if presentationDetached {
            save()
        } else {
            stop()
        }
    }

    func stop() {
        save()
        resumeOnReturn = player.timeControlStatus != .paused
        loadTask?.cancel()
        stopWaiting()
        player.pause()
        if !autoplay {
            if !opening && playRequested && error == nil {
                let time = player.currentTime().seconds
                if time.isFinite, time > 0 {
                    pendingSeconds = time
                    // The cover shows where playback will continue.
                    resumedFrom = time >= 3 ? time : nil
                }
            }
            playRequested = false
            resumeOnReturn = false
        }
        if opening { discardItem() }
        subtitles.unbind()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        statusObservation?.invalidate()
        itemObservation?.invalidate()
        timeObserver = nil
        endObserver = nil
        statusObservation = nil
        itemObservation = nil
    }

    // MARK: Actions

    func requestPlay() {
        guard !playRequested, timeObserver != nil else { return }
        playRequested = true
        if loading { return }
        guard let item = player.currentItem, item.status != .failed, error == nil,
              (variant?.expiresAt ?? .distantFuture).timeIntervalSinceNow > 15 else {
            load()
            return
        }
        beginPlayback(item)
    }

    func load() {
        guard let unit else { return }
        loadTask?.cancel()
        stopWaiting()
        discardItem()
        variants = []
        variant = nil
        loading = true
        opening = false
        error = nil
        loadTask = Task {
            do {
                let streams = try await loadStreams(unit.ref)
                try Task.checkCancellation()
                variants = streams.variants
                guard let chosen = preferredVariant(streams) else { throw SourceError.parsing("没有可播放的视频") }
                loading = false
                prepare(chosen)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = SourceError.from(error) as? SourceError ?? .parsing(SourceError.message(error))
                loading = false
            }
        }
    }

    func select(_ newIndex: Int) {
        guard newIndex != index, launch.units.indices.contains(newIndex) else { return }
        save()
        index = newIndex
        pendingSeconds = 0
        canStepDown = true
        lastSaved = 0
        resumedFrom = nil
        load()
    }

    func switchTo(_ newVariant: VideoVariant) {
        guard variants.contains(newVariant) else { return }
        UserDefaults.standard.set(newVariant.label, forKey: Self.qualityKey)
        canStepDown = false
        guard newVariant != variant || error != nil else { return }
        changeQuality(to: newVariant)
    }

    func dismissResumeNote() { resumedFrom = nil }

    /// Plays or pauses; starts the episode when nothing was requested yet and retries after an error.
    func togglePlay() {
        guard playRequested else { return requestPlay() }
        if error != nil { return load() }
        if player.timeControlStatus == .paused {
            if duration > 0, position >= duration - 0.5 { seek(to: 0) }
            player.play()
        } else {
            player.pause()
        }
    }

    func seek(to seconds: Double) {
        guard playRequested, let item = player.currentItem, error == nil, seconds.isFinite else { return }
        let end = duration > 0 ? duration - 0.5 : seconds
        let target = min(max(0, seconds), max(0, end))
        resumedFrom = nil
        position = target
        if opening { pendingSeconds = target }
        let tolerance = CMTime(seconds: 0.3, preferredTimescale: 600)
        item.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance,
                  toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in self?.updateProgress() }
        }
    }

    func skip(by seconds: Double) { seek(to: position + seconds) }

    func setRate(_ value: Float) {
        rate = value
        player.defaultRate = value
        if player.timeControlStatus != .paused { player.rate = value }
    }

    /// Long press: play twice as fast while held (three times when already at 2×).
    /// Returns the speed used, or nil when nothing is playing.
    @discardableResult
    func boost(_ on: Bool) -> Float? {
        guard player.timeControlStatus != .paused else { return nil }
        let fast: Float = rate >= 2 ? 3 : 2
        player.rate = on ? fast : rate
        return on ? fast : rate
    }

    // MARK: Internals

    private func discardItem() {
        itemObservation?.invalidate()
        guard let old = player.currentItem else { return }
        player.pause()
        old.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        old.asset.cancelLoading()
    }

    private func changeQuality(to choice: VideoVariant) {
        let time = player.currentTime().seconds
        if !opening, time.isFinite, time > 0 { pendingSeconds = time }
        if let expiry = choice.expiresAt, expiry.timeIntervalSinceNow < 15 {
            load()
            return
        }
        loadTask?.cancel()
        stopWaiting()
        discardItem()
        prepare(choice)
    }

    // AVAssetResourceLoader holds a weak delegate.
    @ObservationIgnored private var offlineKeys: OfflineHLSKeys?

    private func prepare(_ chosen: VideoVariant) {
        variant = chosen
        error = nil
        if let unit { subtitles.setMedia(key: unit.ref.description, variant: chosen, title: launch.media.title) }
        var options: [String: Any] = [:]
        if !chosen.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = chosen.headers }
        let asset = AVURLAsset(url: chosen.url, options: options)
        offlineKeys = nil
        if chosen.format == .hls, chosen.url.isFileURL, let unit {
            offlineKeys = OfflineHLSKeys(unit: unit.ref)
            offlineKeys?.attach(to: asset)
        }
        let item = AVPlayerItem(asset: asset)
        if !playRequested { item.preferredForwardBufferDuration = 3 }
        opening = playRequested
        buffering = false
        bufferedAhead = 0
        position = pendingSeconds
        duration = 0
        loadedUntil = 0
        observeFailure(item)
        player.replaceCurrentItem(with: item)
        if playRequested { beginPlayback(item) }
    }

    private func beginPlayback(_ item: AVPlayerItem) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        opening = true
        item.preferredForwardBufferDuration = 0
        let seconds = pendingSeconds
        if seconds > 0 {
            // A little tolerance lets the player start at the nearest keyframe instead of decoding up to the exact time.
            let tolerance = CMTime(seconds: 1, preferredTimescale: 600)
            // Queue the seek on this item. Waiting for it before calling play would
            // leave a slow resume outside the player's waiting-state observation.
            item.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                      toleranceBefore: tolerance, toleranceAfter: tolerance, completionHandler: nil)
        }
        player.play()
    }

    private func observeFailure(_ item: AVPlayerItem) {
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.failed(item) }
        }
    }

    private func failed(_ item: AVPlayerItem?) {
        guard let item, item === player.currentItem, timeObserver != nil, error == nil else { return }
        if playRequested && !opening {
            let time = player.currentTime().seconds
            pendingSeconds = time.isFinite && time > 0 ? time : lastSaved
        }
        stopWaiting()
        opening = false
        if launch.media.ref.kind == .article, !refreshedClip,
           let status = item.errorLog()?.events.last?.errorStatusCode, [403, 410].contains(status) {
            // The source hands off a temporary clip URL only once. Resolve
            // the same unit again, preserving the position on expiration.
            refreshedClip = true
            load()
            return
        }
        error = .site(item.error.map { "视频无法播放：\($0.localizedDescription)" } ?? "视频播放中断，请重试")
    }

    private func updateStatus() {
        let playing = player.timeControlStatus != .paused
        if isPlaying != playing { isPlaying = playing }
        guard timeObserver != nil, let item = player.currentItem, error == nil else { return }
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            buffering = !opening && player.reasonForWaitingToPlay != .noItemToPlay
            monitorWait()
            return
        }
        stopWaiting()
        if player.timeControlStatus == .playing {
            if opening, variant?.format == .mp4, variant?.url.isFileURL == false {
                item.preferredForwardBufferDuration = 60
            }
            opening = false
            pendingSeconds = 0
        }
    }

    private func stopWaiting() {
        waitTask?.cancel()
        waitTask = nil
        buffering = false
    }

    /// A periodic media-time observer also stops when playback stalls. Measure
    /// continuous waiting in wall time, and never switch a paused or local item.
    private func monitorWait() {
        guard waitTask == nil else { return }
        waitTask = Task { [weak self] in
            let start = ContinuousClock.now
            while !Task.isCancelled {
                guard let self, player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                updateBuffered()
                if canStepDown, start.duration(to: .now) >= .seconds(8), bufferedAhead < 2,
                   let variant, let lower = Self.lowerQuality(than: variant, in: variants) {
                    canStepDown = false
                    changeQuality(to: lower)
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    static func lowerQuality(than current: VideoVariant, in variants: [VideoVariant]) -> VideoVariant? {
        func height(_ variant: VideoVariant) -> Int? {
            guard variant.format == .mp4, !variant.url.isFileURL, variant.label.hasSuffix("p"),
                  (variant.expiresAt ?? .distantFuture).timeIntervalSinceNow > 15 else { return nil }
            return Int(variant.label.dropLast())
        }
        guard let limit = height(current) else { return nil }
        return variants.compactMap { variant -> (Int, VideoVariant)? in
            guard let value = height(variant), value < limit else { return nil }
            return (value, variant)
        }.max(by: { $0.0 < $1.0 })?.1
    }

    private func updateBuffered() {
        guard let item = player.currentItem else { return bufferedAhead = 0 }
        let now = player.currentTime().seconds
        let ahead = item.loadedTimeRanges.map(\.timeRangeValue)
            .first { $0.start.seconds <= now + 0.5 && $0.end.seconds >= now }
            .map { $0.end.seconds - now } ?? 0
        bufferedAhead = ahead.isFinite ? max(0, ahead) : 0
    }

    /// The quality picked last time when offered, otherwise the source's default.
    private func preferredVariant(_ streams: VideoStreams) -> VideoVariant? {
        if let label = UserDefaults.standard.string(forKey: Self.qualityKey),
           let remembered = streams.variants.first(where: { $0.label == label }) {
            return remembered
        }
        return streams.preferred
    }

    private func updateProgress() {
        let now = player.currentTime().seconds
        guard now.isFinite else { return }
        let item = player.currentItem
        let total = item?.duration.seconds ?? 0
        let length = total.isFinite && total > 0 ? total : 0
        let loaded = item?.loadedTimeRanges.map(\.timeRangeValue)
            .first { $0.start.seconds <= now + 0.5 && $0.end.seconds >= now }
            .map(\.end.seconds) ?? now
        if position != max(0, now) { position = max(0, now) }
        if duration != length { duration = length }
        if loadedUntil != loaded, loaded.isFinite { loadedUntil = loaded }
    }

    private func tick() {
        if !opening { updateProgress() }
        guard playRequested, !opening, !loading, error == nil else { return }
        let now = player.currentTime().seconds
        guard now.isFinite else { return }
        if abs(now - lastSaved) >= 10 { save() }
        if let resumedFrom, now > resumedFrom + 5 { self.resumedFrom = nil }
    }

    private func save() {
        guard playRequested, !opening, !loading, error == nil, let item = player.currentItem, unit != nil else { return }
        let duration = item.duration.seconds
        let now = player.currentTime().seconds
        guard duration.isFinite, duration > 0, now.isFinite else { return }
        lastSaved = now
        var current = launch
        current.index = index
        onProgress(current, .time(seconds: now, duration: duration))
    }

    private func didFinish(_ item: AVPlayerItem?) {
        guard playRequested, let item, item === player.currentItem else { return }
        if hasNext { select(index + 1) } else { save() }
    }
}
