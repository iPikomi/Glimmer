import SwiftUI
import FrameCore
import FrameUI
import FrameStorage

/// 线路: each source has its own set of lines, picked and probed separately.
struct LinesView: View {
    @Environment(\.sources) private var sources

    var body: some View {
        List {
            Section {
                ForEach(sources.sources.filter { $0 is any EndpointProviding }, id: \.descriptor.id) { source in
                    if let provider = source as? any EndpointProviding {
                        NavigationLink(value: Route.endpoints(source.descriptor.id)) {
                            LineRow(descriptor: source.descriptor, provider: provider)
                        }
                    }
                }
            } footer: {
                Text("各来源单独设置，默认自动选择。")
            }
        }
        .navigationTitle("线路")
    }
}

private struct LineRow: View {
    let descriptor: SourceDescriptor
    let provider: any EndpointProviding
    @State private var summary = "读取中…"

    var body: some View {
        HStack(spacing: 14) {
            SourceIconTile(symbol: descriptor.symbol, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(descriptor.name).font(.headline)
                Text(summary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .task {
            guard let state = try? await provider.endpoints() else {
                summary = "暂时无法读取线路"
                return
            }
            let host = state.current.flatMap { URL(string: $0)?.host ?? $0 }
            summary = (state.isAutomatic ? "自动" : "手动") + (host.map { " · \($0)" } ?? "")
        }
    }
}
