import SwiftUI
import FrameUI
import FrameSubtitles

// MARK: - 字幕

/// Subtitle preferences and the optional OpenAI-compatible translation endpoint.
struct SubtitleSettingsView: View {
    @Environment(\.accent) private var accent
    @State private var preferences = SubtitlePreferences.load()
    @State private var config = OpenAIConfig.load()
    @State private var testing = false
    @State private var testResult: (ok: Bool, text: String)?
    @State private var saveError: String?

    var body: some View {
        PreferencePage("字幕") {
            PreferenceCard("识别", footer: "在播放页点「字幕」开启，本机识别，音频不上传。") {
                VStack(spacing: 0) {
                    pickerRow("视频语言", selection: $preferences.language, options: SpokenLanguage.allCases, label: \.label)
                    Divider().padding(.leading, 16)
                    pickerRow("显示方式", selection: $preferences.display, options: SubtitleDisplay.allCases, label: \.label)
                    Divider().padding(.leading, 16)
                    pickerRow("字号", selection: $preferences.size, options: SubtitleSize.allCases, label: \.label)
                }
            }

            PreferenceCard("翻译", footer: serviceFooter) {
                VStack(spacing: 0) {
                    pickerRow("翻译服务", selection: $preferences.service, options: TranslationService.allCases, label: \.label)
                    if preferences.service == .openAI {
                        Divider().padding(.leading, 16)
                        field("接口地址") {
                            TextField(OpenAIConfig.defaultBaseURL, text: $config.baseURL)
                                .keyboardType(.URL)
                        }
                        Divider().padding(.leading, 16)
                        field("API Key") {
                            SecureField("sk-…", text: $config.apiKey)
                        }
                        Divider().padding(.leading, 16)
                        field("模型") {
                            TextField(OpenAIConfig.defaultModel, text: $config.model)
                        }
                        Divider().padding(.leading, 16)
                        stepperRow("字幕每批数量", detail: "每次请求的行数，1–32。",
                                   value: "\(config.batchSize)") {
                            Stepper("字幕每批数量", value: $config.batchSize, in: OpenAIConfig.batchRange)
                        }
                        Divider().padding(.leading, 16)
                        stepperRow("Temperature", detail: "越小译文越稳定。",
                                   value: config.temperature.formatted(.number.precision(.fractionLength(1)))) {
                            Stepper("Temperature", value: $config.temperature, in: OpenAIConfig.temperatureRange, step: 0.1)
                        }
                        Divider().padding(.leading, 16)
                        Button {
                            test()
                        } label: {
                            Text(testing ? "正在测试…" : "测试连接")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .disabled(testing || !config.isComplete)
                    }
                }
            }

            if preferences.service == .openAI, let testResult {
                Label(testResult.text, systemImage: testResult.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(testResult.ok ? Color.green : Color.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            }
            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(.red)
            }
        }
        .onChange(of: preferences) { _, value in value.save() }
        .onChange(of: config) { _, _ in
            testResult = nil
            persistConfig()
        }
    }

    private var serviceFooter: String {
        switch preferences.service {
        case .system:
            "本机翻译，首次使用需下载语言包。"
        case .openAI:
            "兼容 OpenAI 的接口，地址填到 /v1。只发送字幕文字。"
        }
    }

    private func pickerRow<Value: Hashable & Identifiable>(_ title: String, selection: Binding<Value>, options: [Value],
                                                           label: KeyPath<Value, String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(options) { Text($0[keyPath: label]).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(accent)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
    }

    private func stepperRow<Control: View>(_ title: String, detail: String, value: String,
                                           @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(value).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 28, alignment: .trailing)
            control().labelsHidden().fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 72, alignment: .leading)
            content()
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func persistConfig() {
        do {
            try config.save()
            saveError = nil
        } catch {
            saveError = "保存 API Key 失败：\(error.localizedDescription)"
        }
    }

    private func test() {
        testing = true
        testResult = nil
        let translator = OpenAITranslator(config: config)
        Task {
            do {
                let lines = try await translator.translate(["こんにちは、今日はいい天気ですね。"], from: .japanese)
                testResult = (true, "连接成功：\(lines.first ?? "")")
            } catch let error as OpenAIError {
                testResult = (false, error.message)
            } catch {
                testResult = (false, "连接失败：\(error.localizedDescription)")
            }
            testing = false
        }
    }
}
