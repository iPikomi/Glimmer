import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FrameDownloads

/// One downloaded work: its cover and title, then its units. Finished units open straight in the
/// reader or player, offline.
struct DownloadedWorkView: View {
    @Environment(LibraryStore.self) var library
    @Environment(DownloadManager.self) var downloads
    @Environment(\.present) var present
    @Environment(\.sources) var sources
    @Environment(\.dismiss) var dismiss
    let media: MediaSummary
    @State var confirmingDelete = false

    var body: some View {
        let group = DownloadGroup(media: media, entries: library.downloads(of: media.ref))
        List {
            Section {
                NavigationLink(value: Route.detail(media)) { header(group) }
            }
            Section {
                ForEach(group.entries) { entry in
                    DownloadRow(entry: entry, progress: downloads.progress(entry)) { open(entry, in: group) }
                        .swipeActions {
                            Button("删除", systemImage: "trash", role: .destructive) { downloads.delete(entry.unit.ref) }
                        }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(media.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("删除全部下载", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    .disabled(group.entries.isEmpty)
            }
        }
        .confirmationDialog("删除这部作品的全部下载？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                downloads.delete(media: media.ref)
                dismiss()
            }
        }
        .overlay {
            if group.entries.isEmpty {
                ContentUnavailableView("下载已删除", systemImage: "arrow.down.circle")
            }
        }
    }

    private func header(_ group: DownloadGroup) -> some View {
        HStack(spacing: 12) {
            CoverImage(media, maxPixel: 320, radius: 8)
                .frame(width: media.coverShape == .portrait ? 60 : 108)
            VStack(alignment: .leading, spacing: 5) {
                Text(media.title).font(.headline).lineLimit(2)
                HStack(spacing: 4) {
                    SourceTag(name: sources.shelfName(media.ref.source))
                    Text("已下载 \(group.finished.count)/\(group.entries.count) \(media.ref.kind.unitWord) · \(formatBytes(downloads.bytes(group)))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Reader over the finished units of the work, so next/previous stay offline.
    private func open(_ entry: DownloadEntry, in group: DownloadGroup) {
        let finished = group.finished.map(\.unit)
        guard let index = finished.firstIndex(of: entry.unit) else { return }
        let position = library.history(media.ref).flatMap { $0.unitId == entry.unit.ref.id ? $0.position : nil }
        let launch = ReaderLaunch(media: media, units: finished, index: index, position: position)
        present(media.ref.kind == .video ? .player(launch) : .reader(launch))
    }
}

struct DownloadRow: View {
    @Environment(\.accent) var accent
    let entry: DownloadEntry
    let progress: DownloadManager.Progress
    let open: () -> Void
    @Environment(DownloadManager.self) var downloads

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.unit.title).foregroundStyle(.primary)
                    Text(status).font(.caption).foregroundStyle(entry.state == .failed ? .red : .secondary).lineLimit(2)
                    if entry.state != .completed {
                        ProgressView(value: progress.fraction).tint(accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(entry.state != .completed)
            control
        }
    }

    @ViewBuilder private var control: some View {
        switch entry.state {
        case .queued, .running:
            Button { downloads.pause(entry.unit.ref) } label: { Image(systemName: "pause.circle") }
                .buttonStyle(.borderless).font(.title2)
        case .paused, .failed:
            Button { downloads.resume(entry.unit.ref) } label: { Image(systemName: "arrow.clockwise.circle") }
                .buttonStyle(.borderless).font(.title2)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
        }
    }

    private var status: String {
        if entry.media.ref.kind == .video { return videoStatus }
        let pages = progress.total > 0 ? "\(progress.completed)/\(progress.total) 页" : ""
        switch entry.state {
        case .queued: return "等待中 \(pages)"
        case .running: return "下载中 \(pages) · \(formatBytes(progress.bytes))"
        case .paused: return "已暂停 \(pages)"
        case .failed: return "失败：\(entry.error ?? "未知错误")"
        case .completed: return "\(progress.total) 页 · \(formatBytes(progress.bytes))"
        }
    }

    /// HLS reports buffered duration as a fraction, while MP4 reports bytes.
    private var videoStatus: String {
        let size = progress.total > 0
            ? "\(Int(progress.fraction * 100))% · \(formatBytes(progress.bytes))"
            : formatBytes(progress.bytes)
        switch entry.state {
        case .queued: return "等待中"
        case .running: return "下载中 \(size)"
        case .paused: return "已暂停 \(size)"
        case .failed: return "失败：\(entry.error ?? "未知错误")"
        case .completed: return "视频 · \(formatBytes(progress.bytes))"
        }
    }
}
