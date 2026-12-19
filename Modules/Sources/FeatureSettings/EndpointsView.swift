import SwiftUI
import FrameCore
import FrameUI

/// Endpoint list for one source: automatic or pinned, with latency probing.
public struct EndpointsView: View {
    let provider: any EndpointProviding
    let title: String
    @State private var state: EndpointState?
    @State private var error: String?
    @State private var probing = false
    @Environment(\.showToast) private var showToast

    public init(provider: any EndpointProviding, title: String = "线路") {
        self.provider = provider
        self.title = title
    }

    public var body: some View {
        List {
            if let state {
                Section {
                    row(title: "自动选择", subtitle: "失败时自动切换线路", selected: state.isAutomatic) { select(nil) }
                }
                Section("手动指定") {
                    ForEach(state.endpoints) { item in
                        row(title: URL(string: item.id)?.host ?? item.id,
                            subtitle: subtitle(item),
                            selected: state.selected == item.id,
                            current: state.current == item.id,
                            available: item.available != false) { select(item.id) }
                    }
                }
            } else if let error {
                ContentUnavailableView("无法读取线路", systemImage: "network.slash", description: Text(error))
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200).listRowBackground(Color.clear)
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { probe() } label: {
                    if probing { ProgressView() } else { Label("测速", systemImage: "gauge.with.needle") }
                }
                .disabled(probing)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func subtitle(_ item: EndpointStatus) -> String {
        let target = item.destination.flatMap { $0 == item.id ? nil : $0 + " · " } ?? ""
        return target + statusText(item)
    }

    private func statusText(_ item: EndpointStatus) -> String {
        switch item.available {
        case nil: "未测速"
        case false?: item.error ?? "不可用"
        case true?: item.latency.map { "\(Int($0 / .milliseconds(1))) ms" } ?? "可用"
        }
    }

    private func row(title: String, subtitle: String, selected: Bool, current: Bool = false,
                     available: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).foregroundStyle(.primary)
                        if current { Text("使用中").font(.caption2.weight(.semibold)).foregroundStyle(.tint) }
                    }
                    Text(subtitle).font(.caption).foregroundStyle(available ? Color.secondary : Color.red)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold) }
            }
        }
    }

    private func load() async {
        do {
            state = try await provider.endpoints()
            error = nil
        } catch {
            self.error = SourceError.message(error)
        }
    }

    private func select(_ id: String?) {
        Task {
            do { state = try await provider.select(id) }
            catch { showToast("切换失败：\(SourceError.message(error))") }
        }
    }

    private func probe() {
        probing = true
        Task {
            defer { probing = false }
            do { state = try await provider.probe() }
            catch { showToast("测速失败：\(SourceError.message(error))") }
        }
    }
}
