import SwiftUI
import FrameCore
import FrameUI
import FrameStorage
import FrameDownloads

/// Pick units of a work to download. Units already downloaded or queued are marked.
struct DownloadSheet: View {
    @Environment(\.accent) private var accent
    let media: MediaSummary
    let units: [MediaUnit]
    @Environment(DownloadManager.self) private var downloads
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showToast) private var showToast
    @State private var selection: Set<UnitRef> = []

    var body: some View {
        let existing = Dictionary(library.downloads(of: media.ref).map { ($0.unit.ref, $0.state) }, uniquingKeysWith: { a, _ in a })
        let available = units.filter { selectable(existing[$0.ref]) }
        NavigationStack {
            List(units) { unit in
                let state = existing[unit.ref]
                Button {
                    guard selectable(state) else { return }
                    if selection.contains(unit.ref) { selection.remove(unit.ref) } else { selection.insert(unit.ref) }
                } label: {
                    HStack {
                        Text(unit.title).foregroundStyle(selectable(state) ? .primary : .secondary)
                        Spacer()
                        if let state {
                            Text(status(state)).font(.caption).foregroundStyle(state == .failed ? .red : .secondary)
                        }
                        if selectable(state) {
                            Image(systemName: selection.contains(unit.ref) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selection.contains(unit.ref) ? accent : .secondary)
                        }
                    }
                }
                .disabled(!selectable(state))
            }
            .navigationTitle("下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selection.count == available.count && !available.isEmpty ? "全不选" : "全选") {
                        selection = selection.count == available.count ? [] : Set(available.map(\.ref))
                    }
                    .disabled(available.isEmpty)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button {
                        let chosen = units.filter { selection.contains($0.ref) }
                        downloads.enqueue(media, units: chosen)
                        showToast("已加入下载：\(chosen.count) \(media.ref.kind == .video ? "集" : "话")")
                        dismiss()
                    } label: {
                        if selection.count == 1, let unit = selection.first, let state = existing[unit] {
                            Text(state == .failed ? "重试下载" : "继续下载")
                        } else {
                            Text(selection.isEmpty ? "选择要下载的\(media.ref.kind == .video ? "剧集" : "章节")" : "下载 \(selection.count) 项")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.glassProminent)
                    .disabled(selection.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            // One-shot works: preselect the only unit.
            if available.count == 1 { selection = [available[0].ref] }
        }
    }

    private func selectable(_ state: DownloadState?) -> Bool {
        state == nil || state == .paused || state == .failed
    }

    private func status(_ state: DownloadState) -> String {
        switch state {
        case .completed: "已下载"
        case .running: "下载中"
        case .queued: "已在队列"
        case .failed: "下载失败"
        case .paused: "已暂停"
        }
    }
}
