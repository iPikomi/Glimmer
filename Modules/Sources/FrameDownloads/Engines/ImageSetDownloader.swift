import Foundation
import FrameCore
import FrameImages

/// Downloads a comic unit's pages, a few at a time, storing each page as displayed
/// (after any transform such as descrambling). Pages already on disk are skipped,
/// so a paused or failed download resumes where it stopped.
struct ImageSetDownloader: Sendable {
    let pipeline: ImagePipeline
    let concurrency: Int

    init(pipeline: ImagePipeline, concurrency: Int = 4) {
        self.pipeline = pipeline
        self.concurrency = concurrency
    }

    /// - Parameter progress: called on each finished page with (pages done, bytes written).
    func download(_ pages: [ImageRequest], into directory: URL,
                  progress: @escaping @Sendable (Int, Int) async -> Void) async throws {
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        var done = pages.indices.filter { existing.contains(DownloadLocation.pageName($0)) }.count
        var bytes = Self.size(of: directory)
        await progress(done, bytes)
        let missing = pages.indices.filter { !existing.contains(DownloadLocation.pageName($0)) }
        let pipeline = self.pipeline

        try await withThrowingTaskGroup(of: Int.self) { group in
            var iterator = missing.makeIterator()
            func addNext() {
                guard let index = iterator.next() else { return }
                let request = pages[index]
                group.addTask {
                    try Task.checkCancellation()
                    let data = try await Self.fetch(request, pipeline: pipeline)
                    let target = directory.appending(path: DownloadLocation.pageName(index))
                    let temporary = directory.appending(path: ".\(DownloadLocation.pageName(index)).part")
                    try data.write(to: temporary, options: .atomic)
                    _ = try? FileManager.default.removeItem(at: target)
                    try FileManager.default.moveItem(at: temporary, to: target)
                    return data.count
                }
            }
            for _ in 0..<concurrency { addNext() }
            while let written = try await group.next() {
                done += 1
                bytes += written
                await progress(done, bytes)
                addNext()
            }
        }
    }

    /// One retry for transient failures, then give up on this page (and the unit).
    static func fetch(_ request: ImageRequest, pipeline: ImagePipeline) async throws -> Data {
        do {
            return try await pipeline.renderedData(request, cache: false)
        } catch let error as SourceError where error.isTransient {
            try await Task.sleep(for: .seconds(1))
            return try await pipeline.renderedData(request, cache: false)
        }
    }

    static func size(of directory: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}
