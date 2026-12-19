import SwiftUI
import Translation
import FrameUI
import FrameSubtitles

/// The subtitle line drawn over the video, inline and in full screen.
struct SubtitleOverlay: View {
    let engine: SubtitleEngine
    /// Raises the line above the player's controls while they show.
    var bottomInset: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            // The picture is fitted and centred, so full screen in portrait has tall black bars.
            let pictureHeight = min(proxy.size.height, proxy.size.width / engine.videoAspect)
            let bar = (proxy.size.height - pictureHeight) / 2
            let size = max(10, proxy.size.width * engine.preferences.size.widthRatio)
            VStack(spacing: 2) {
                Spacer(minLength: 0)
                if engine.enabled, let line = engine.line {
                    lines(line, size: size)
                        .padding(.horizontal, size * 0.5)
                        .padding(.vertical, size * 0.2)
                        .background(.black.opacity(0.45), in: .rect(cornerRadius: size * 0.3, style: .continuous))
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, proxy.size.width * 0.06)
            .padding(.bottom, max(bar + pictureHeight * 0.07, bottomInset))
            .animation(.easeOut(duration: 0.15), value: engine.line)
            .animation(.easeOut(duration: 0.2), value: bottomInset)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func lines(_ line: SubtitleCue, size: CGFloat) -> some View {
        let translation = line.translation.flatMap { $0.isEmpty ? nil : $0 }
        VStack(spacing: size * 0.15) {
            switch engine.preferences.display {
            case .bilingual:
                Text(line.text)
                    .font(.system(size: translation == nil ? size : size * 0.78, weight: .medium))
                    .foregroundStyle(.white.opacity(translation == nil ? 1 : 0.85))
                if let translation {
                    Text(translation).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
                }
            case .translation:
                Text(translation ?? line.text).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
            case .original:
                Text(line.text).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .multilineTextAlignment(.center)
        .lineLimit(3)
        .shadow(color: .black.opacity(0.8), radius: 1.5, y: 1)
    }
}

/// The subtitle switch and options, in the player's controls.
struct SubtitleMenu<Label: View>: View {
    let engine: SubtitleEngine
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            Toggle("显示字幕", systemImage: "captions.bubble", isOn: Binding {
                engine.enabled
            } set: { engine.setEnabled($0) })
            if engine.enabled, let status = engine.statusText {
                Text(status)
            }
            if case .failed = engine.status {
                Button("重试", systemImage: "arrow.clockwise") {
                    engine.setEnabled(false)
                    engine.setEnabled(true)
                }
            }
            Section {
                Picker("视频语言", systemImage: "waveform", selection: binding(\.language)) {
                    ForEach(SpokenLanguage.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                Picker("显示", systemImage: "text.below.photo", selection: binding(\.display)) {
                    ForEach(SubtitleDisplay.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                Picker("字号", systemImage: "textformat.size", selection: binding(\.size)) {
                    ForEach(SubtitleSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            label()
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityLabel("字幕")
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<SubtitlePreferences, Value>) -> Binding<Value> {
        Binding {
            engine.preferences[keyPath: keyPath]
        } set: { value in
            var preferences = engine.preferences
            preferences[keyPath: keyPath] = value
            engine.update(preferences)
        }
    }
}

extension SubtitleEngine {
    var isFailure: Bool {
        if case .failed = status { return true }
        return false
    }

    /// The state of subtitle generation, or nil when there is nothing to say.
    var statusText: String? {
        switch status {
        case .off: return nil
        case .preparing: return "正在准备字幕…"
        case .detectingLanguage: return "正在识别视频语言…"
        case let .downloadingModel(fraction): return "正在下载语音模型 \(Int(fraction * 100))%"
        case .needsTranslationDownload: return "请允许下载中文翻译语言包"
        case let .failed(message): return message
        case .working:
            var text = readyAhead >= 1 ? "字幕已生成后面 \(Int(readyAhead)) 秒" : "正在生成字幕…"
            if preferences.language == .auto, let detected = detectedLanguage { text = "\(detected.label) · " + text }
            if translationIssue {
                text += "，翻译暂不可用，先显示原文"
                if let reason = translationIssueMessage { text += "（\(reason)）" }
            }
            return text
        }
    }

    /// Worth showing over the picture: subtitles are not ready yet or something needs attention.
    var needsAttention: Bool {
        switch status {
        case .off: return false
        case .working: return readyAhead < 1 || translationIssue
        default: return true
        }
    }
}

extension View {
    /// Downloads the Chinese translation pack when subtitles ask for it.
    /// Only the player that is on screen passes the engine, so the system prompt has a place to show.
    func subtitleTranslationDownload(_ engine: SubtitleEngine?) -> some View {
        translationTask(engine?.translationDownload) { @Sendable [engine] session in
            // Stays off the main actor: the session isn't Sendable.
            do {
                try await session.prepareTranslation()
                await engine?.translationDownloadFinished(true)
            } catch {
                await engine?.translationDownloadFinished(false)
            }
        }
    }
}
