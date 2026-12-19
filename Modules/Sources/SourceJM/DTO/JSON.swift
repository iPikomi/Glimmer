import Foundation
import FrameCore

/// Lenient view over parsed JSON: missing, null or oddly typed fields become empty values
/// instead of failing the whole response (JM mixes numbers, strings and arrays freely).
struct JSON {
    let raw: Any?

    init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }

    init(data: Data) throws {
        do {
            raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw SourceError.parsing("响应不是有效的 JSON")
        }
    }

    subscript(key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }

    var isNull: Bool { raw == nil }

    var string: String {
        switch raw {
        case let value as String: value
        case let value as NSNumber:
            CFGetTypeID(value) == CFBooleanGetTypeID() ? (value.boolValue ? "true" : "false") : value.stringValue
        default: ""
        }
    }

    var optionalString: String? {
        let value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var int: Int {
        switch raw {
        case let value as NSNumber: value.intValue
        case let value as String: Int(value.trimmingCharacters(in: .whitespaces)) ?? Int(Double(value) ?? 0)
        default: 0
        }
    }

    var bool: Bool {
        switch raw {
        case let value as NSNumber: value.boolValue
        case let value as String: value == "true" || value == "1"
        default: false
        }
    }

    var array: [JSON] { (raw as? [Any])?.map(JSON.init) ?? [] }

    var isObject: Bool { raw is [String: Any] }

    /// A list of strings from an array or a single scalar; blanks are dropped.
    var strings: [String] {
        let values = raw is [Any] ? array.map(\.string) : [string]
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
