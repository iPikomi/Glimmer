import Foundation

public enum ConfigValue: Hashable, Sendable, Codable {
    case string(String)
    case list([String])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let list = try? container.decode([String].self) {
            self = .list(list)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let number = try? container.decode(Int64.self) {
            self = .string(String(number))
        } else if let number = try? container.decode(Double.self) {
            self = .string(String(number))
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a string or a list of strings")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .list(let value): try container.encode(value)
        }
    }

    public var isEmpty: Bool {
        switch self {
        case .string(let value): value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .list(let value): value.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }
}

/// Configuration values for one source, as imported by the user.
public struct SourceConfig: Hashable, Sendable, Codable {
    public var values: [String: ConfigValue]

    public init(values: [String: ConfigValue] = [:]) { self.values = values }

    public subscript(key: String) -> ConfigValue? {
        get { values[key] }
        set { values[key] = newValue }
    }

    public func string(_ key: String) -> String? {
        switch values[key] {
        case .string(let value):
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .list(let list): return list.first
        case nil: return nil
        }
    }

    public func list(_ key: String) -> [String] {
        let raw: [String]
        switch values[key] {
        case .list(let list): raw = list
        case .string(let value): raw = value.split(whereSeparator: { $0 == "\n" || $0 == "," }).map(String.init)
        case nil: raw = []
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Required keys of `descriptor` that have no value.
    public func missing(for descriptor: SourceDescriptor) -> [String] {
        descriptor.configFields.filter { field in
            field.isRequired && (values[field.key]?.isEmpty ?? true)
        }.map(\.key)
    }

    public var isEmpty: Bool { values.values.allSatisfy(\.isEmpty) }

    /// These values on top of `defaults`: every key set here wins, empty values fall through.
    public func layered(over defaults: SourceConfig) -> SourceConfig {
        var merged = defaults
        for (key, value) in values where !value.isEmpty { merged.values[key] = value }
        return merged
    }

    /// Parses user-supplied JSON: either the values directly, or `{"source": "jm", "config": {...}}`.
    /// Unknown keys are kept; `null` values are dropped.
    public static func parse(json data: Data) throws -> (source: SourceID?, config: SourceConfig) {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw SourceError.parsing("不是有效的 JSON")
        }
        guard var dict = object as? [String: Any] else { throw SourceError.parsing("JSON 顶层必须是对象") }
        var source: SourceID?
        if let nested = dict["config"] as? [String: Any] {
            source = (dict["source"] as? String).map(SourceID.init(rawValue:))
            dict = nested
        }
        var values: [String: ConfigValue] = [:]
        for (key, value) in dict {
            switch value {
            case let string as String: values[key] = .string(string)
            case let number as NSNumber: values[key] = .string(number.stringValue)
            case let list as [Any]:
                values[key] = .list(list.compactMap { item in
                    (item as? String) ?? (item as? NSNumber)?.stringValue
                })
            case is NSNull: continue
            default: throw SourceError.parsing("配置项 \(key) 的值必须是字符串或字符串数组")
            }
        }
        return (source, SourceConfig(values: values))
    }
}
