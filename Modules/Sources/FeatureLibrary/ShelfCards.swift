import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FrameDownloads

extension FavoriteEntry: ShelfItem {}
extension HistoryEntry: ShelfItem {}

/// What a card shows over its cover, besides the cover itself.
enum ShelfCoverOverlay {
    case none
    /// Reading or watching progress, as a strip along the bottom edge.
    case progress(Double)
    /// Finished units of a download, as a corner label.
    case count(String)
    /// A download still running, as a ring in the middle.
    case downloading(Double)
    /// Nothing finished and nothing running: paused or failed, as a corner label.
    case stalled(String)
}

/// The one card used by every shelf collection: cover, title, a source tag and one status line.
/// Only the overlay and the status text differ between favorites, history and downloads.
struct ShelfCard: View {
    @Environment(\.accent) var accent
    @Environment(\.sources) var sources
    let media: MediaSummary
    var shape: CoverShape? = nil
    var overlay: ShelfCoverOverlay = .none
    var status: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CoverImage(media, shape: shape)
                .overlay(alignment: .bottom) {
                    if case let .progress(value) = overlay { ProgressStrip(value: value, color: accent) }
                }
                .overlay(alignment: .topTrailing) {
                    switch overlay {
                    case let .count(text), let .stalled(text): CoverLabel(text).padding(5)
                    default: EmptyView()
                    }
                }
                .overlay {
                    if case let .downloading(value) = overlay { DownloadRing(value: value) }
                }
                .overlay(alignment: .topLeading) {
                    SourceTag(name: sources.shelfName(media.ref.source)).padding(5)
                }
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
            Text(media.title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(.primary)
            // Two lines, so narrow comic cards still show the page and when it was read.
            Text(status.isEmpty ? " " : status)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .contentShape(.rect)
    }
}

struct SourceTag: View {
    let name: String
    var body: some View {
        Text(name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 5))
            .fixedSize()
    }
}

struct ProgressStrip: View {
    let value: Double
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.35))
                Rectangle().fill(color).frame(width: proxy.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityLabel(Text(verbatim: "进度 \(Int(value * 100))%"))
    }
}

struct DownloadRing: View {
    let value: Double
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.55))
            Circle().inset(by: 4).stroke(.white.opacity(0.3), lineWidth: 3)
            Circle().inset(by: 4).trim(from: 0, to: min(max(value, 0.02), 1))
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 38, height: 38)
        .accessibilityLabel(Text(verbatim: "下载中 \(Int(value * 100))%"))
    }
}

extension SourceRegistry {
    /// Keep the same source order everywhere and retain snapshots from disabled sources.
    func shelfOrder(_ ids: Set<SourceID>) -> [SourceDescriptor] {
        let known = descriptors.filter { ids.contains($0.id) }
        let other = ids.subtracting(known.map(\.id)).sorted { $0.rawValue < $1.rawValue }
        return known + other.map { SourceDescriptor(id: $0, name: $0.rawValue, symbol: "square.stack", kinds: []) }
    }

    /// 女优, 博主…: the sources' own word for the saved creators when they agree, otherwise a
    /// neutral one. With nothing saved yet, the word every source with creators shares.
    func creatorLabel(_ creators: [SavedCreator]) -> String {
        let ids = creators.isEmpty ? descriptors.map(\.id) : creators.map(\.source)
        let labels = Set(ids.compactMap { (source($0) as? any CreatorListing)?.creatorLabel })
        return labels.count == 1 ? labels.first! : "创作者"
    }

    func shelfName(_ id: SourceID) -> String {
        descriptors.first { $0.id == id }?.name ?? id.rawValue
    }
}

// MARK: Status text

func historyStatus(_ item: HistoryEntry) -> String {
    switch item.position {
    case .article: "已读 \(Int(item.position.fraction * 100))%"
    case let .page(index, count): "\(item.unitTitle) · \(index + 1)/\(count) 页"
    case let .time(seconds, _): "\(item.unitTitle) · \(Int(seconds) / 60) 分钟"
    }
}

/// A work's downloads, so the shelf shows one card per work instead of one per unit.
struct DownloadGroup: ShelfItem {
    var media: MediaSummary
    var entries: [DownloadEntry]

    var finished: [DownloadEntry] { entries.filter { $0.state == .completed } }
    var active: [DownloadEntry] { entries.filter { $0.state != .completed } }

    /// Groups in order of their newest download, newest first.
    static func group(_ entries: [DownloadEntry]) -> [DownloadGroup] {
        var order: [MediaRef] = []
        var groups: [MediaRef: DownloadGroup] = [:]
        var newest: [MediaRef: Date] = [:]
        for entry in entries {
            let ref = entry.media.ref
            if groups[ref] == nil {
                order.append(ref)
                groups[ref] = DownloadGroup(media: entry.media, entries: [])
            }
            groups[ref]?.entries.append(entry)
            newest[ref] = max(newest[ref] ?? .distantPast, entry.createdAt)
        }
        return order
            .sorted { (newest[$0] ?? .distantPast) > (newest[$1] ?? .distantPast) }
            .compactMap { groups[$0] }
            .map { group in
                var group = group
                group.entries.sort { $0.unit.index < $1.unit.index }
                return group
            }
    }
}

extension DownloadEntry {
    /// Queued or running; paused and failed units are not downloading.
    var isDownloading: Bool { state == .queued || state == .running }
    var isStalled: Bool { state == .paused || state == .failed }
}

extension DownloadManager {
    func bytes(_ group: DownloadGroup) -> Int {
        group.entries.reduce(0) { $0 + progress($1).bytes }
    }

    /// Average progress of the units queued or running, or nil when none are.
    func activeFraction(_ entries: [DownloadEntry]) -> Double? {
        let active = entries.filter(\.isDownloading)
        guard !active.isEmpty else { return nil }
        return active.reduce(0) { $0 + progress($1).fraction } / Double(active.count)
    }

    func overlay(_ group: DownloadGroup) -> ShelfCoverOverlay {
        guard group.finished.isEmpty else { return .count("\(group.finished.count) \(group.media.ref.kind.unitWord)") }
        if let fraction = activeFraction(group.entries) { return .downloading(fraction) }
        return .stalled(group.entries.contains { $0.state == .failed } ? "失败" : "已暂停")
    }

    func status(_ group: DownloadGroup) -> String {
        let size = formatBytes(bytes(group))
        if let fraction = activeFraction(group.entries) { return "下载中 \(Int(fraction * 100))% · \(size)" }
        if group.entries.contains(where: { $0.state == .failed }) { return "有下载失败 · \(size)" }
        if group.entries.contains(where: { $0.state == .paused }) { return "已暂停 · \(size)" }
        return size
    }
}
