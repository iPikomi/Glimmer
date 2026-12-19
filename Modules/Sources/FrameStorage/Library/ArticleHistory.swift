import FrameCore

extension LibraryStore {
    public func articleProgress(_ ref: MediaRef) -> ArticleProgress {
        if case let .article(progress) = history(ref)?.position { return progress }
        return ArticleProgress()
    }

    /// Always merge with the most recent position. Player callbacks and scrolling
    /// arrive independently, including when the full-screen player is dismissed.
    public func recordReading(_ media: MediaSummary, blockID: String?, fraction: Double,
                              viewport: ArticleProgress.Viewport? = nil) {
        guard media.ref.kind == .article, fraction.isFinite else { return }
        var progress = articleProgress(media.ref)
        progress.viewport = viewport
        progress.blockID = blockID
        progress.fraction = min(1, max(0, fraction))
        saveArticle(media, progress)
    }

    func recordClip(_ media: MediaSummary, unit: UnitRef, seconds: Double, duration: Double) {
        guard seconds.isFinite, duration.isFinite, unit.media == media.ref else { return }
        var progress = articleProgress(media.ref)
        progress.clips[unit.id] = .init(seconds: seconds, duration: duration)
        saveArticle(media, progress)
    }

    private func saveArticle(_ media: MediaSummary, _ progress: ArticleProgress) {
        let body = MediaUnit(ref: UnitRef(media: media.ref, id: "body"), title: "正文", index: 0)
        record(media, unit: body, index: 0, position: .article(progress))
    }
}
