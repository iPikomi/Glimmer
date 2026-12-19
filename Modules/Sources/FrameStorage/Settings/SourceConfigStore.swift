import Foundation
import FrameCore

/// Non-secret configuration of each source, one JSON file per source in Application Support.
public struct SourceConfigStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/SourceConfig`.
    public static func standard() -> SourceConfigStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SourceConfigStore(directory: base.appendingPathComponent("SourceConfig", isDirectory: true))
    }

    private func file(_ source: SourceID) -> URL {
        directory.appendingPathComponent(source.rawValue + ".json")
    }

    public func load(_ source: SourceID) -> SourceConfig {
        guard let data = try? Data(contentsOf: file(source)),
              let config = try? JSONDecoder().decode(SourceConfig.self, from: data) else { return SourceConfig() }
        return config
    }

    public func save(_ config: SourceConfig, for source: SourceID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(config).write(to: file(source), options: .atomic)
    }

    public func remove(_ source: SourceID) throws {
        let url = file(source)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

/// Reads and writes a source's whole configuration: secret fields go to `SecretStoring`
/// (the Keychain), the rest to `SourceConfigStore`.
public struct SourceConfigRepository: Sendable {
    public let secrets: any SecretStoring
    public let store: SourceConfigStore

    public init(secrets: any SecretStoring = SecretStore(), store: SourceConfigStore = .standard()) {
        self.secrets = secrets
        self.store = store
    }

    public func load(_ descriptor: SourceDescriptor) throws -> SourceConfig {
        var config = store.load(descriptor.id)
        for field in descriptor.configFields where field.isSecret {
            guard let raw = try secrets.read(field.key, source: descriptor.id.rawValue) else { continue }
            config[field.key] = field.isList
                ? .list((try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? [raw])
                : .string(raw)
        }
        return config
    }

    /// Replaces the stored configuration with `config`.
    public func save(_ config: SourceConfig, for descriptor: SourceDescriptor) throws {
        let source = descriptor.id.rawValue
        var plain = SourceConfig()
        for (key, value) in config.values {
            guard let field = descriptor.field(key), field.isSecret else {
                plain[key] = value
                continue
            }
            if value.isEmpty {
                try secrets.delete(key, source: source)
                continue
            }
            switch value {
            case .string(let string): try secrets.write(string, for: key, source: source)
            case .list(let list):
                try secrets.write(String(decoding: try JSONEncoder().encode(list), as: UTF8.self), for: key, source: source)
            }
        }
        // Secret fields absent from `config` are removed as well.
        for field in descriptor.configFields where field.isSecret && config[field.key] == nil {
            try secrets.delete(field.key, source: source)
        }
        try store.save(plain, for: descriptor.id)
    }

    /// Merges imported values over the stored ones and saves the result.
    /// Returns the merged configuration.
    @discardableResult
    public func merge(_ imported: SourceConfig, for descriptor: SourceDescriptor) throws -> SourceConfig {
        var config = try load(descriptor)
        for (key, value) in imported.values { config[key] = value }
        try save(config, for: descriptor)
        return config
    }

    public func clear(_ descriptor: SourceDescriptor) throws {
        try secrets.deleteAll(source: descriptor.id.rawValue)
        try store.remove(descriptor.id)
    }
}
