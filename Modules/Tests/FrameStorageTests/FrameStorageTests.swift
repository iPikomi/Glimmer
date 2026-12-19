import Foundation
import Testing
import FrameCore
@testable import FrameStorage

struct SourceConfigRepositoryTests {
    let descriptor = SourceDescriptor(id: "test", name: "Test", symbol: "book", kinds: [.comic], configFields: [
        ConfigField(key: "apiKey", title: "Key", isSecret: true),
        ConfigField(key: "seeds", title: "Seeds", isSecret: true, isList: true),
        ConfigField(key: "hosts", title: "Hosts", isList: true),
    ])

    func makeRepository() -> (SourceConfigRepository, MemorySecretStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let secrets = MemorySecretStore()
        return (SourceConfigRepository(secrets: secrets, store: SourceConfigStore(directory: directory)), secrets, directory)
    }

    @Test func splitsSecretsFromPlainValues() throws {
        let (repository, secrets, directory) = makeRepository()
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = SourceConfig(values: [
            "apiKey": .string("test-key-not-real"),
            "seeds": .list(["s1", "s2"]),
            "hosts": .list(["a.example"]),
            "extra": .string("x"),
        ])
        try repository.save(config, for: descriptor)

        #expect(try secrets.read("apiKey", source: "test") == "test-key-not-real")
        let file = try String(contentsOf: directory.appendingPathComponent("test.json"), encoding: .utf8)
        #expect(!file.contains("test-key-not-real"))
        #expect(!file.contains("s1"))
        #expect(file.contains("a.example"))

        #expect(try repository.load(descriptor) == config)
    }

    @Test func mergeKeepsExistingValues() throws {
        let (repository, _, directory) = makeRepository()
        defer { try? FileManager.default.removeItem(at: directory) }
        try repository.save(SourceConfig(values: ["apiKey": .string("k1"), "hosts": .list(["a"])]), for: descriptor)
        let merged = try repository.merge(SourceConfig(values: ["hosts": .list(["b"])]), for: descriptor)
        #expect(merged.string("apiKey") == "k1")
        #expect(merged.list("hosts") == ["b"])
    }

    @Test func clearRemovesEverything() throws {
        let (repository, secrets, directory) = makeRepository()
        defer { try? FileManager.default.removeItem(at: directory) }
        try repository.save(SourceConfig(values: ["apiKey": .string("k1"), "hosts": .list(["a"])]), for: descriptor)
        try repository.clear(descriptor)
        #expect(try secrets.read("apiKey", source: "test") == nil)
        #expect(try repository.load(descriptor).isEmpty)
    }
}
