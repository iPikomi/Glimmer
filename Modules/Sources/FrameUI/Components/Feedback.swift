import SwiftUI
import FrameCore

public struct Toast: View {
    let message: String
    public init(message: String) { self.message = message }

    public var body: some View {
        Text(message)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 20).padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

public struct ErrorState: View {
    let message: String
    let retry: () async -> Void

    public init(message: String, retry: @escaping () async -> Void) {
        self.message = message
        self.retry = retry
    }

    public var body: some View {
        ContentUnavailableView {
            Label("加载失败", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("重试") { Task { await retry() } }.buttonStyle(.borderedProminent)
        }
        .frame(minHeight: 280)
    }
}

/// A settings row whose whole width toggles the value. The switch itself is only a
/// display, so a quick tap anywhere on the row works (the bare system Toggle ignores
/// very short taps in recent simulators).
public struct ToggleRow<Label: View>: View {
    @Binding var isOn: Bool
    let label: Label

    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        _isOn = isOn
        self.label = label()
    }

    public var body: some View {
        Button {
            withAnimation(.snappy) { isOn.toggle() }
        } label: {
            HStack {
                label.foregroundStyle(.primary)
                Spacer()
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension ToggleRow where Label == Text {
    public init(_ title: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Text(title) }
    }
}

// MARK: - Formatting

public func formatCount(_ value: Int) -> String {
    if value >= 10_000 { return String(format: "%.1f万", Double(value) / 10_000) }
    return "\(value)"
}

public func formatBytes(_ value: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
}

public func relativeTime(_ date: Date) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.unitsStyle = .short
    return formatter.localizedString(for: date, relativeTo: .now)
}

/// Accepts seconds or milliseconds since 1970.
public func relativeTime(_ timestamp: Int) -> String {
    let seconds = timestamp > 10_000_000_000 ? Double(timestamp) / 1000 : Double(timestamp)
    return relativeTime(Date(timeIntervalSince1970: seconds))
}
