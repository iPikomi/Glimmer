import Foundation
import FrameCore
import FrameNetwork
import FrameStorage
import Synchronization

/// Where subtitle lines are translated.
public enum TranslationService: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Apple's on-device Translation.
    case system
    /// Any service that speaks the OpenAI Chat Completions API.
    case openAI

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .system: "系统翻译"
        case .openAI: "OpenAI 兼容接口"
        }
    }
}

/// Settings of an OpenAI-compatible endpoint. The key lives in the Keychain, the rest in defaults.
public struct OpenAIConfig: Sendable, Equatable {
    public var baseURL: String
    public var model: String
    public var apiKey: String
    /// Subtitle lines sent per request (1–32). Smaller answers sooner; larger makes fewer requests.
    public var batchSize: Int
    /// Sampling temperature (0–2). 0 keeps the wording steady from line to line.
    public var temperature: Double

    public static let batchRange = 1...32
    public static let temperatureRange = 0.0...2.0

    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-4o-mini"

    static let baseKey = "subtitles.openai.baseURL"
    static let modelKey = "subtitles.openai.model"
    static let batchKey = "subtitles.openai.batchSize"
    static let temperatureKey = "subtitles.openai.temperature"
    static let secretSource = "subtitles"
    static let secretKey = "openai.apiKey"

    public init(baseURL: String = OpenAIConfig.defaultBaseURL, model: String = OpenAIConfig.defaultModel, apiKey: String = "",
                batchSize: Int = 8, temperature: Double = 0) {
        self.batchSize = min(max(batchSize, Self.batchRange.lowerBound), Self.batchRange.upperBound)
        self.temperature = min(max(temperature, Self.temperatureRange.lowerBound), Self.temperatureRange.upperBound)
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
    }

    public static func load(defaults: UserDefaults = .standard, secrets: any SecretStoring = SecretStore()) -> OpenAIConfig {
        OpenAIConfig(baseURL: defaults.string(forKey: baseKey) ?? defaultBaseURL,
                     model: defaults.string(forKey: modelKey) ?? defaultModel,
                     apiKey: (try? secrets.read(secretKey, source: secretSource)) ?? "",
                     batchSize: defaults.object(forKey: batchKey) == nil ? 8 : defaults.integer(forKey: batchKey),
                     temperature: defaults.double(forKey: temperatureKey))
    }

    public func save(defaults: UserDefaults = .standard, secrets: any SecretStoring = SecretStore()) throws {
        defaults.set(baseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.baseKey)
        defaults.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.modelKey)
        defaults.set(batchSize, forKey: Self.batchKey)
        defaults.set(temperature, forKey: Self.temperatureKey)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            try secrets.delete(Self.secretKey, source: Self.secretSource)
        } else {
            try secrets.write(key, for: Self.secretKey, source: Self.secretSource)
        }
    }

    /// `…/chat/completions` under the base URL; a full completions URL is accepted as is.
    public var endpoint: URL? {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        // A bare host means the usual `/v1` base.
        if let parts = URLComponents(string: text), parts.host != nil, parts.path.isEmpty { text += "/v1" }
        if !text.hasSuffix("/chat/completions") { text += "/chat/completions" }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    /// Who made a translation, so changing the endpoint or model translates again.
    var identity: String { "openai|\(endpoint?.absoluteString ?? "")|\(model)" }

    public var isComplete: Bool { endpoint != nil && !model.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Translates subtitle lines through an OpenAI-compatible Chat Completions endpoint.
public struct OpenAITranslator: Sendable {
    public let config: OpenAIConfig
    private let client: HTTPClient

    /// What the live test measures. Carries no request headers.
    enum Trace: Sendable { case response(status: Int, streamed: Bool), firstText }
    var trace: (@Sendable (Trace) -> Void)?

    /// Endpoints that refused a `temperature` field (some reasoning models only allow the default).
    private static let refusesTemperature = Mutex<Set<String>>([])

    public init(config: OpenAIConfig) {
        self.config = config
        let configuration = HTTPClient.defaultConfiguration()
        // Streaming keeps bytes flowing, so this only trips when the service goes silent.
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 180
        configuration.urlCache = nil
        client = HTTPClient(configuration: configuration)
    }

    /// Translates lines in order. Earlier lines may be given as context for better wording.
    /// A reply with the wrong number of lines is retried in halves, so one odd line can't sink a batch.
    public func translate(_ lines: [String], from language: SpokenLanguage, context: [String] = [],
                          title: String? = nil) async throws -> [String] {
        guard !lines.isEmpty else { return [] }
        do {
            return try await request(lines, from: language, context: context, title: title)
        } catch OpenAIError.badResponse where lines.count > 1 {
            let middle = lines.count / 2
            let head = Array(lines[..<middle])
            let tail = Array(lines[middle...])
            let first = try await translate(head, from: language, context: context, title: title)
            let second = try await translate(tail, from: language, context: Array((context + head).suffix(3)), title: title)
            return first + second
        } catch let error as URLError where error.code == .timedOut && lines.count > 3 {
            // A slow answer: ask for less at a time.
            let middle = lines.count / 2
            let first = try await translate(Array(lines[..<middle]), from: language, context: context, title: title)
            let second = try await translate(Array(lines[middle...]), from: language,
                                             context: Array((context + lines[..<middle]).suffix(3)), title: title)
            return first + second
        }
    }

    private func request(_ lines: [String], from language: SpokenLanguage, context: [String],
                         title: String?) async throws -> [String] {
        guard let endpoint = config.endpoint else { throw OpenAIError.badConfig }
        let identity = config.identity
        let sendTemperature = !Self.refusesTemperature.withLock { $0.contains(identity) }
        do {
            return try await send(lines, to: endpoint, language: language, context: context, title: title,
                                  temperature: sendTemperature)
        } catch let OpenAIError.http(status, detail) where sendTemperature && status == 400
                    && (detail ?? "").lowercased().contains("temperature") {
            _ = Self.refusesTemperature.withLock { $0.insert(identity) }
            return try await send(lines, to: endpoint, language: language, context: context, title: title, temperature: false)
        }
    }

    /// The chat messages for one batch, in the shape of Immersive Translate's subtitle requests.
    static func messages(_ lines: [String], from language: SpokenLanguage, context: [String], title: String?) -> [[String: String]] {
        let input = String(decoding: (try? JSONEncoder().encode(lines)) ?? Data("[]".utf8), as: UTF8.self)
        var user = ""
        if !context.isEmpty {
            user += "Previous subtitle lines (context only, do not translate):\n" + context.joined(separator: "\n") + "\n\n"
        }
        user += "Translate the \(lines.count) items of this JSON array:\n" + input
        return [
            ["role": "system", "content": prompt(language, title: title)],
            ["role": "user", "content": user],
        ]
    }

    private func send(_ lines: [String], to endpoint: URL, language: SpokenLanguage, context: [String], title: String?,
                      temperature: Bool) async throws -> [String] {
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "stream": true,
            "messages": Self.messages(lines, from: language, context: context, title: title),
        ]
        if temperature { body["temperature"] = config.temperature }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await client.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        trace?(.response(status: http.statusCode, streamed: type.contains("event-stream")))
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > 65_536 { break }
            }
            throw OpenAIError.http(http.statusCode, Self.errorMessage(data))
        }
        if type.contains("event-stream") {
            var content = ""
            for try await line in bytes.lines {
                if let failure = Self.streamError(line) { throw failure }
                guard let delta = Self.streamDelta(line) else { continue }
                if delta == Self.streamEnd { break }
                if content.isEmpty, !delta.isEmpty { trace?(.firstText) }
                content += delta
            }
            return try Self.lines(from: content, count: lines.count)
        }
        // The service ignored `stream`: read the whole reply.
        var data = Data()
        for try await byte in bytes { data.append(byte) }
        return try Self.parse(data, count: lines.count)
    }

    static let streamEnd = "\u{0}[DONE]"

    /// The answer text in one server-sent event line; reasoning text is skipped.
    static func streamDelta(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return streamEnd }
        guard let root = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any] else { return nil }
        return delta["content"] as? String
    }

    /// A failure reported inside the stream, after the 200 status was already sent.
    static func streamError(_ line: String) -> OpenAIError? {
        guard line.hasPrefix("data:"), line.contains("\"error\"") else { return nil }
        let data = Data(line.dropFirst(5).utf8)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = root["error"], !(error is NSNull) else { return nil }
        let status = (error as? [String: Any])?["code"] as? Int
        return .http(status ?? 200, errorMessage(data) ?? error as? String)
    }

    static let target = "Simplified Chinese (简体中文)"

    /// Immersive Translate's translator prompt with `{{to}}` filled in, the video title as
    /// `title_prompt`, a subtitle style guide, and the JSON response format this app reads.
    static func prompt(_ language: SpokenLanguage, title: String? = nil) -> String {
        var text = """
        You are a professional \(target) native translator. Translate each source item accurately and fluently into \(target).

        ## Translation Requirements
        - Treat each source item as a complete translation unit, including a single word, short phrase, heading, label, or site name. Do not ask for more context, a full article, or additional text.
        - Return only the translated content for each item, following the required response format. Do not add explanations, apologies, greetings, or commentary. If an item should remain untranslated, return it unchanged.
        - Preserve its meaning, tone, paragraph structure, and meaningful formatting.
        - Keep code, placeholders, and content that must not be translated unchanged.
        - Use supplied document context and terminology consistently.

        """
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            text += "\nThe items are subtitles of a video titled: \(title)\n"
        }
        text += """

        ## Style Guide
        - The items are speech-recognised video subtitles\(language == .auto ? "" : " in \(language.englishName)"), in playback order. A sentence may be split across items; translate each item so the lines read naturally one after another, without moving words between items.
        - Use natural, colloquial spoken Chinese suited to on-screen subtitles. Keep names and recurring terms consistent.

        ## Response Format
        Reply with only a JSON array of strings with exactly as many items as the input, item i being the translation of input item i. No code fences, no other text.
        """
        return text
    }

    /// Reads the assistant's JSON array, tolerating code fences or a wrapping object.
    static func parse(_ data: Data, count: Int) throws -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { throw OpenAIError.badResponse }
        return try lines(from: content, count: count)
    }

    /// Reads the translated lines out of the assistant's answer text.
    static func lines(from answer: String, count: Int) throws -> [String] {
        var content = answer
        // Reasoning models may put their thoughts first.
        if let end = content.range(of: "</think>", options: .backwards) { content = String(content[end.upperBound...]) }
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = text.firstIndex(of: "["), let close = text.lastIndex(of: "]"), open < close {
            text = String(text[open...close])
        }
        if let array = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any] {
            let strings = array.map { "\($0)" }
            if strings.count == count { return strings }
        }
        // Some models answer one line per row instead.
        let rows = content.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
        if rows.count == count { return rows }
        throw OpenAIError.badResponse
    }

    static func errorMessage(_ body: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        if let error = root["error"] as? [String: Any], let message = error["message"] as? String { return message }
        return root["message"] as? String
    }
}

public enum OpenAIError: Error, Sendable, Equatable {
    case badConfig
    case badResponse
    case http(Int, String?)

    public var message: String {
        switch self {
        case .badConfig: "接口地址或模型没有填写正确"
        case .badResponse: "接口返回的内容无法识别"
        case let .http(status, detail):
            switch status {
            case 401, 403: "API Key 无效或没有权限" + (detail.map { "：\($0)" } ?? "")
            case 404: "接口地址或模型不存在" + (detail.map { "：\($0)" } ?? "")
            case 429: "请求太频繁或额度不足" + (detail.map { "：\($0)" } ?? "")
            case 200: "接口中途出错" + (detail.map { "：\($0)" } ?? "")
            default: "接口返回错误 \(status)" + (detail.map { "：\($0)" } ?? "")
            }
        }
    }
}

extension SpokenLanguage {
    var englishName: String {
        switch self {
        case .auto: "the original language"
        case .japanese: "Japanese"
        case .english: "English"
        case .korean: "Korean"
        case .chinese: "Chinese"
        }
    }
}
