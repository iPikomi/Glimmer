import AVFoundation
import UIKit
import FrameCore
import FrameStorage

/// AVFoundation owns the media package. Only its sandbox-relative location is stored
/// in the unit folder. The stable session identifier lets us reattach after a relaunch.
@MainActor
final class HLSDownloader: NSObject, @preconcurrency AVAssetDownloadDelegate {
    private let location: DownloadLocation
    private struct Job {
        let task: AVAssetDownloadTask
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var jobs: [UnitRef: Job] = [:]
    private var feeds: [UnitRef: HLSLocalFeed] = [:]
    private var suspended: [UnitRef: AVAssetDownloadTask] = [:]
    /// Feed downloads suspended because the app went to the background.
    private var parked: Set<UnitRef> = []
    /// Cancelling a task that only the system session knows about, after a delete.
    private var cleanups: [UnitRef: Task<Void, Never>] = [:]
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var observers: [any NSObjectProtocol] = []
    private lazy var session: AVAssetDownloadURLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "glimmer.hls.v1")
        config.sessionSendsLaunchEvents = false
        return AVAssetDownloadURLSession(configuration: config, assetDownloadDelegate: self, delegateQueue: .main)
    }()

    init(location: DownloadLocation) {
        self.location = location
        super.init()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.enteredBackground() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.enteringForeground() }
            },
        ]
    }

    func pause(_ unit: UnitRef) {
        parked.remove(unit)
        guard let job = jobs.removeValue(forKey: unit) else { return }
        job.task.suspend()
        suspended[unit] = job.task
        job.continuation.resume(throwing: CancellationError())
    }

    func delete(_ unit: UnitRef) {
        pause(unit)
        suspended.removeValue(forKey: unit)?.cancel()
        feeds.removeValue(forKey: unit)?.stop()
        // After a relaunch a paused task exists only in the system session.
        guard unit.media.kind == .video else { return }
        let previous = cleanups[unit]
        cleanups[unit] = Task {
            await previous?.value
            for task in await session.allTasks where Self.unit(task) == unit { task.cancel() }
        }
    }

    func download(_ variant: VideoVariant, entry: DownloadEntry,
                  progress: @escaping @MainActor (Double, Int) -> Void) async throws -> Int {
        let unit = entry.unit.ref
        var variant = variant
        // Headers given to AVURLAsset may not reach the system downloader, so serve them locally.
        if variant.downloadHosts.isEmpty, !variant.headers.isEmpty, let host = variant.url.host?.lowercased() {
            variant.downloadHosts = [host]
        }
        let key = try JSONEncoder().encode(unit).base64EncodedString()
        await cleanups[unit]?.value
        let tasks = await session.allTasks
        try Task.checkCancellation()
        let existing = suspended.removeValue(forKey: unit) ?? tasks.compactMap { $0 as? AVAssetDownloadTask }
            .first { Self.unit($0) == unit && ($0.state == .running || $0.state == .suspended) }
        let task: AVAssetDownloadTask
        // A loopback URL belongs to the process that started the download.
        if !variant.downloadHosts.isEmpty, feeds[unit] == nil { existing?.cancel() }
        if let existing, variant.downloadHosts.isEmpty || feeds[unit] != nil {
            try await feeds[unit]?.resumeListening()
            task = existing
        } else {
            // A cancelled or failed attempt leaves a partial package that nothing else would remove.
            location.removeHLS(unit)
            let asset: AVURLAsset
            if variant.downloadHosts.isEmpty {
                asset = AVURLAsset(url: variant.url, options: ["AVURLAssetHTTPHeaderFieldsKey": variant.headers])
            } else {
                let feed = try HLSLocalFeed(variant: variant, keys: OfflineHLSKeys(unit: unit))
                do {
                    let url = try await feed.start()
                    try Task.checkCancellation()
                    feeds[unit] = feed
                    asset = AVURLAsset(url: url)
                } catch {
                    feed.stop()
                    throw error
                }
            }
            let config = AVAssetDownloadConfiguration(asset: asset, title: entry.media.title)
            task = session.makeAssetDownloadTask(downloadConfiguration: config)
            task.taskDescription = key
        }
        let reporting = Task {
            while !Task.isCancelled {
                let fraction = task.progress.fractionCompleted
                let system = fraction.isFinite ? min(1, max(0, fraction)) : 0
                let feed = self.feeds[unit]
                progress(max(system, feed?.segmentFraction ?? 0),
                         max(feed?.receivedBytes ?? 0, Int(task.countOfBytesReceived)))
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { reporting.cancel() }
        try await withCheckedThrowingContinuation { continuation in
            jobs[unit] = Job(task: task, continuation: continuation)
            if task.state == .suspended { task.resume() }
        }
        try Task.checkCancellation()
        guard let size = offlineSize(unit) else { throw SourceError.site("下载的影片不完整，请重试") }
        return size
    }

    func offlineSize(_ unit: UnitRef) -> Int? {
        guard let url = location.hlsURL(unit), AVURLAsset(url: url).assetCache?.isPlayableOffline == true else { return nil }
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        var size = 0
        while let file = files?.nextObject() as? URL {
            size += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return size > 0 ? size : nil
    }

    private static func unit(_ task: URLSessionTask) -> UnitRef? {
        guard let text = task.taskDescription, let data = Data(base64Encoded: text) else { return nil }
        return try? JSONDecoder().decode(UnitRef.self, from: data)
    }

    func urlSession(_ session: URLSession, assetDownloadTask task: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let unit = Self.unit(task), task.state != .canceling else { return }
        do {
            try self.location.storeHLS(location, for: unit)
        } catch {
            task.cancel()
            complete(task, error: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        complete(task, error: error)
    }

    private func complete(_ task: URLSessionTask, error: (any Error)?) {
        guard let unit = Self.unit(task) else { return }
        if suspended[unit] === task {
            suspended[unit] = nil
            feeds.removeValue(forKey: unit)?.stop()
        }
        guard let job = jobs[unit], job.task === task else { return }
        jobs[unit] = nil
        parked.remove(unit)
        let feed = feeds.removeValue(forKey: unit)
        feed?.stop()
        if !jobs.keys.contains(where: { feeds[$0] != nil }) { endBackgroundTask() }
        if let error { job.continuation.resume(throwing: feed?.failure ?? error) }
        else { job.continuation.resume() }
    }

    // MARK: Background

    /// The local feed lives in this process, so the system downloader cannot reach it once
    /// the app is suspended. Keep going for the time iOS grants, then suspend those tasks.
    private func enteredBackground() {
        guard backgroundTask == .invalid, jobs.keys.contains(where: { feeds[$0] != nil }) else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "glimmer.hls.feed") { [weak self] in
            MainActor.assumeIsolated { self?.parkFeedJobs() }
        }
    }

    private func parkFeedJobs() {
        for (unit, job) in jobs where feeds[unit] != nil && job.task.state == .running {
            job.task.suspend()
            parked.insert(unit)
        }
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func enteringForeground() {
        endBackgroundTask()
        let units = parked
        parked = []
        for unit in units {
            guard let job = jobs[unit], let feed = feeds[unit] else { continue }
            Task {
                do {
                    try await feed.resumeListening()
                    guard jobs[unit]?.task === job.task else { return }
                    job.task.resume()
                } catch {
                    guard jobs[unit]?.task === job.task else { return }
                    feed.failure = .site("本地下载服务中断，请重试")
                    job.task.cancel()
                }
            }
        }
    }
}
