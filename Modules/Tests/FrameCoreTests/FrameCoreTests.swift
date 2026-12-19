import Foundation
import CoreGraphics
import Testing
@testable import FrameCore

struct IdentifierTests {
    @Test func refsHaveStableKeys() {
        let media = MediaRef(source: "jm", kind: .comic, id: "123")
        #expect(media.key == "jm:comic:123")
        #expect(UnitRef(media: media, id: "456").key == "jm:comic:123:456")
    }

    @Test func refsRoundTripThroughJSON() throws {
        let unit = UnitRef(media: MediaRef(source: "mock", kind: .video, id: "v1"), id: "e2")
        let data = try JSONEncoder().encode(unit)
        #expect(try JSONDecoder().decode(UnitRef.self, from: data) == unit)
        #expect(String(decoding: data, as: UTF8.self).contains("\"source\":\"mock\""))
    }
}

struct SourceConfigTests {
    let descriptor = SourceDescriptor(id: "test", name: "Test", symbol: "book", kinds: [.comic], configFields: [
        ConfigField(key: "secret", title: "Secret", isSecret: true),
        ConfigField(key: "hosts", title: "Hosts", isList: true),
        ConfigField(key: "optional", title: "Optional", isRequired: false),
    ])

    @Test func parsesFlatJSON() throws {
        let json = #"{"secret": "abc", "hosts": ["a.example", " b.example ", ""], "version": 2, "nothing": null}"#
        let (source, config) = try SourceConfig.parse(json: Data(json.utf8))
        #expect(source == nil)
        #expect(config.string("secret") == "abc")
        #expect(config.list("hosts") == ["a.example", "b.example"])
        #expect(config.string("version") == "2")
        #expect(config["nothing"] == nil)
        #expect(config.missing(for: descriptor).isEmpty)
    }

    @Test func parsesWrappedJSON() throws {
        let json = #"{"source": "test", "config": {"secret": "abc"}}"#
        let (source, config) = try SourceConfig.parse(json: Data(json.utf8))
        #expect(source == "test")
        #expect(config.missing(for: descriptor) == ["hosts"])
    }

    @Test func rejectsInvalidJSON() {
        #expect(throws: SourceError.self) { try SourceConfig.parse(json: Data("[1]".utf8)) }
        #expect(throws: SourceError.self) { try SourceConfig.parse(json: Data("nope".utf8)) }
        #expect(throws: SourceError.self) { try SourceConfig.parse(json: Data(#"{"a": {"b": 1}}"#.utf8)) }
    }

    @Test func blankValuesCountAsMissing() {
        let config = SourceConfig(values: ["secret": .string("  "), "hosts": .list([""])])
        #expect(config.missing(for: descriptor) == ["secret", "hosts"])
    }

    @Test func listAcceptsSeparatedString() {
        let config = SourceConfig(values: ["hosts": .string("a.example\nb.example, c.example")])
        #expect(config.list("hosts") == ["a.example", "b.example", "c.example"])
    }
}

struct SourceConfigLayeringTests {
    @Test func overridesWinAndBlanksFallThrough() {
        let defaults = SourceConfig(values: ["a": .string("1"), "b": .list(["x"]), "c": .string("3")])
        let overrides = SourceConfig(values: ["a": .string("override"), "b": .list([]), "d": .string("new")])
        let merged = overrides.layered(over: defaults)
        #expect(merged.string("a") == "override")
        #expect(merged.list("b") == ["x"])
        #expect(merged.string("c") == "3")
        #expect(merged.string("d") == "new")
    }
}

struct SourceErrorTests {
    @Test func mapsURLErrors() {
        #expect(SourceError.from(URLError(.timedOut)) as? SourceError == .timeout)
        #expect(SourceError.from(URLError(.notConnectedToInternet)) as? SourceError == .offline)
        #expect(SourceError.from(URLError(.cancelled)) is CancellationError)
        #expect(SourceError.from(CancellationError()) is CancellationError)
    }

    @Test func describesMissingConfig() {
        #expect(SourceError.needsConfig(["a", "b"]).errorDescription == "来源缺少配置：a、b")
    }
}

struct ImageRequestTests {
    struct Flip: ImageTransform {
        var cacheKey: String { "flip" }
        func apply(to image: CGImage) throws -> CGImage { image }
    }

    @Test func transformIsPartOfIdentity() {
        let url = URL(string: "https://img.example/1.jpg")!
        let plain = ImageRequest(url: url)
        let flipped = ImageRequest(url: url, transform: Flip())
        #expect(plain != flipped)
        #expect(flipped == ImageRequest(url: url, transform: Flip()))
        #expect(flipped.cacheKey == "https://img.example/1.jpg#flip")
    }

    @Test func positionFraction() {
        #expect(PlaybackPosition.page(index: 4, count: 10).fraction == 0.5)
        #expect(PlaybackPosition.time(seconds: 30, duration: 60).fraction == 0.5)
    }
}
