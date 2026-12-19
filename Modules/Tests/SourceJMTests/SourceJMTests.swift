import Foundation
import CoreGraphics
import Testing
import FrameCore
import FrameNetwork
@testable import SourceJM

// All keys below are made up for tests; real configuration is imported by the user.
let testSecret = "test-secret-0001"
let testVersion = "9.9.9"

func fixture(_ name: String) throws -> JSON {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try JSON(data: Data(contentsOf: url))
}

func testConfig(_ extra: [String: ConfigValue] = [:]) -> SourceConfig {
    var values: [String: ConfigValue] = [
        "apiSecret": .string(testSecret), "apiVersion": .string(testVersion),
        "fallbackEndpoints": .list(["api.example.com"]),
    ]
    values.merge(extra) { $1 }
    return SourceConfig(values: values)
}

struct SignerTests {
    let signer = JMSigner(secret: testSecret, version: testVersion)

    @Test func md5() { #expect(md5Hex("abc") == "900150983cd24fb0d6963f7d28e17f72") }

    @Test func requestSignature() {
        let signature = signer.request(at: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(signature.ts == "1700000000000")
        #expect(signature.token == "00731478cc7504bea3af57b33d1c61e0")
        #expect(signature.tokenParam == "1700000000000,9.9.9")
    }

    @Test func settingSignature() {
        let signature = signer.setting(at: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(signature.ts == "1700000000")
        #expect(signature.token == "97ad6457ba9e5e291b4e39c55f349d99")
        #expect(signature.tokenParam == "1700000000,9.9.9")
    }
}

struct CipherTests {
    let key = "a834becbc4d678dce07d76998dc444db"   // md5("1700000000000" + testSecret)

    @Test func decryptsKnownVector() throws {
        #expect(JMSigner(secret: testSecret, version: testVersion).responseKey(ts: "1700000000000") == key)
        let plain = try JMCipher.decryptString(base64: "HrVIGcDLfJxaMCbfHOve5HGoWWVknC6CXmVtA6/IK+Y=", key: key)
        #expect(plain == #"{"id":123,"name":"测试"}"#)
    }

    @Test func roundTrips() throws {
        let text = String(repeating: "拾页", count: 40)
        let encrypted = try JMCipher.encrypt(Data(text.utf8), key: key)
        #expect(try JMCipher.decryptString(base64: encrypted, key: key) == text)
    }

    @Test func rejectsWrongKey() {
        #expect(throws: SourceError.self) {
            try JMCipher.decryptString(base64: "HrVIGcDLfJxaMCbfHOve5HGoWWVknC6CXmVtA6/IK+Y=", key: String(repeating: "0", count: 32))
        }
    }
}

struct EnvelopeTests {
    let key = "a834becbc4d678dce07d76998dc444db"

    @Test func plainData() throws {
        let data = try JMEnvelope.decode(Data(#"{"code":200,"data":{"id":123}}"#.utf8), keys: [key])
        #expect(try JSON(data: data)["id"].int == 123)
    }

    @Test func encryptedDataTriesEachKey() throws {
        let body = #"{"code":200,"data":"HrVIGcDLfJxaMCbfHOve5HGoWWVknC6CXmVtA6/IK+Y="}"#
        let data = try JMEnvelope.decode(Data(body.utf8), keys: [String(repeating: "1", count: 32), key])
        #expect(try JSON(data: data)["name"].string == "测试")
    }

    @Test func businessErrors() {
        #expect(throws: SourceError.site("密码错误")) {
            try JMEnvelope.decode(Data(#"{"code":400,"errorMsg":"密码错误"}"#.utf8), keys: [])
        }
        #expect(throws: SourceError.self) { try JMEnvelope.decode(Data("not JSON".utf8), keys: []) }
        #expect(throws: SourceError.self) { try JMEnvelope.decode(Data(#"{"code":200}"#.utf8), keys: []) }
    }

    @Test func httpErrors() {
        #expect((JMEnvelope.httpError(status: 503, body: Data()) as? HTTPStatusError)?.isTransient == true)
        #expect(JMEnvelope.httpError(status: 400, body: Data(#"{"errorMsg":"缺少参数"}"#.utf8)) as? SourceError == .site("缺少参数"))
        #expect(JMEnvelope.httpError(status: 404, body: Data("Not Found".utf8)) as? SourceError == .notFound)
    }
}

struct ConfigurationTests {
    @Test func builtInDefaultsNeedNoSetup() throws {
        let config = try JMConfiguration(SourceConfig())
        #expect(!config.apiSecret.isEmpty)
        #expect(!config.apiVersion.isEmpty)
        #expect(config.hostConfigSeed != nil)
        #expect(!config.hostConfigURLs.isEmpty)
        #expect(!config.fallbackEndpoints.isEmpty)
        #expect(!config.imageHosts.isEmpty)
        #expect(config.userAgent == JMConfiguration.defaultUserAgent)
        #expect(JMConfiguration.fields.allSatisfy { !$0.isRequired && $0.hasDefault })
        #expect(SourceConfig().missing(for: JMSource().descriptor).isEmpty)
    }

    @Test func overridesWinPerKey() throws {
        let config = try JMConfiguration(SourceConfig(values: [
            "apiVersion": .string("9.9.9"),
            "fallbackEndpoints": .list(["override.example.com"]),
            "apiSecret": .string("   "),
        ]))
        #expect(config.apiVersion == "9.9.9")
        #expect(config.fallbackEndpoints == ["https://override.example.com"])
        // Blank overrides fall through to the built-in value.
        #expect(config.apiSecret == (try JMConfiguration(SourceConfig())).apiSecret)
        #expect(config.hostConfigSeed == (try JMConfiguration(SourceConfig())).hostConfigSeed)
    }

    @Test func requiresKeysAndAnEndpointSourceWithoutDefaults() {
        #expect(throws: SourceError.needsConfig(["apiSecret", "apiVersion", "fallbackEndpoints"])) {
            try JMConfiguration(SourceConfig(), defaults: SourceConfig())
        }
        #expect(throws: SourceError.needsConfig(["hostConfigSeed"])) {
            try JMConfiguration(SourceConfig(values: [
                "apiSecret": .string("s"), "apiVersion": .string("v"),
                "hostConfigURLs": .list(["https://config.example/hosts.txt"]),
            ]), defaults: SourceConfig())
        }
    }

    @Test func normalizesHosts() throws {
        let config = try JMConfiguration(testConfig([
            "fallbackEndpoints": .list(["api.example.com/", "https://API2.example.com", "http://plain.example", "https://x.example/path"]),
            "imageHosts": .list(["http://img.example"]),
        ]), defaults: SourceConfig())
        #expect(config.fallbackEndpoints == ["https://api.example.com", "https://api2.example.com"])
        #expect(config.imageHosts == ["http://img.example"])
        #expect(config.userAgent == JMConfiguration.defaultUserAgent)
    }

    @Test func sourceWorksOutOfTheBox() throws {
        let source = JMSource()
        #expect(source.isConfigured)
        try source.apply(SourceConfig())
        #expect(source.isConfigured)
        try source.apply(testConfig())
        #expect(try source.client.configuration().apiVersion == testVersion)
        // Invalid overrides are reported, and the source falls back to the built-in values.
        #expect(throws: SourceError.self) {
            try source.apply(SourceConfig(values: ["fallbackEndpoints": .list(["https://x.example/path"]),
                                                   "hostConfigURLs": .list(["ftp://nope"])]))
        }
        #expect(source.isConfigured)
        #expect(try source.client.configuration() == (try JMConfiguration(SourceConfig())))
        #expect(source.descriptor.configFields.filter(\.isSecret).map(\.key).contains("apiSecret"))
    }

    @Test func hostConfigDecodes() throws {
        let body = "y3OsQ2GFuor/f+IZrK9m/ck30BbQY9f9IziR23b2PjeJOUpVTd3KWDLU9rkEJewPMmzs9yIavVhJ7j+5Y1/5pRKoUnuG/sqcbkFmFZdnOCM=\n"
        #expect(try JMEndpoints.decodeHostConfig(body, seed: "test-host-seed")
            == ["https://api-a.example.com", "https://api-b.example.com"])
        #expect(throws: SourceError.self) { try JMEndpoints.decodeHostConfig(body, seed: "wrong-seed") }
    }

    @Test func comicIds() {
        #expect(JMSource.comicId("123") == "123")
        #expect(JMSource.comicId("JM 456") == "456")
        #expect(JMSource.comicId("jm12a") == nil)
        #expect(JMSource.comicId("") == nil)
    }

    @Test func chinaWeekday() {
        // 2026-12-13 20:00 UTC is Monday 04:00 in China.
        #expect(JMSource.chinaWeekday(Date(timeIntervalSince1970: 1_797_192_000)) == 1)
        #expect(JMSource.chinaWeekday(Date(timeIntervalSince1970: 1_797_105_600)) == 7)
    }
}

struct MappingTests {
    let mapping = JMMapping(imageHost: "https://img.example", referer: "https://ref.example/")

    @Test func feedDropsUnsupportedAndEmptySections() throws {
        let feed = mapping.feed(try fixture("promote").array.map(JMSectionDTO.init))
        #expect(feed.sections.map(\.title) == ["本周推荐", "每周连载更新", "韩漫"])
        let first = try #require(feed.sections.first?.items.first)
        #expect(first.ref == MediaRef(source: "jm", kind: .comic, id: "500001"))
        #expect(first.subtitle == "作者甲")
        #expect(first.badges == ["同人"])
        #expect(first.cover?.url.absoluteString == "https://img.example/media/albums/500001_3x4.jpg")
        #expect(first.cover?.headers == ["Referer": "https://ref.example/"])
        #expect(feed.sections[1].items.first?.subtitle == "作者乙 / 作者丙")
    }

    @Test func sectionsLeadToLists() throws {
        let sections = try fixture("promote").array.map(JMSectionDTO.init)
        #expect(JMMapping.listQuery(for: sections[0]) == ListQuery(id: "promote", title: "本周推荐", params: ["id": "30"]))
        #expect(JMMapping.listQuery(for: sections[1])?.id == "weekly")
        #expect(JMMapping.listQuery(for: sections[2]) == ListQuery(id: "ranking", title: "韩漫",
                                                                  params: ["c": "hanman", "o": "new", "rankTag": "hanManTypeMap"]))
        #expect(JMMapping.listQuery(for: sections[4]) == nil)
    }

    @Test func detail() throws {
        let detail = mapping.detail(JMDetailDTO(try fixture("album")))
        #expect(detail.summary.title == "测试详情")
        #expect(detail.creators.map(\.name) == ["单个作者"])
        #expect(detail.tags.map(\.title) == ["标签A", "7", "角色A"])
        #expect(detail.tags.first?.query == SearchQuery(keyword: "标签A"))
        #expect(detail.stats.map(\.value) == ["1001", "1", "0", "128"])
        #expect(detail.units.map(\.ref.id) == ["500011", "500012", "500013"])
        #expect(detail.units.map(\.title) == ["第 1 话", "第二话", "第三话"])
        #expect(detail.related.first?.subtitle == "相关作者")
    }

    @Test func oneShotHasOneUnit() throws {
        var json = try fixture("album")
        let dict = (json.raw as! [String: Any]).merging(["series": []]) { $1 }
        json = JSON(dict)
        let units = mapping.detail(JMDetailDTO(json)).units
        #expect(units.count == 1)
        #expect(units[0].ref.id == "500000")
    }

    @Test func pagesCarryDescramble() throws {
        let pages = try mapping.pages(JMChapterImagesDTO(fixture("chapter")), chapterId: "500011").pages
        #expect(pages.count == 3)
        #expect(pages[0].url.absoluteString == "https://img.example/media/photos/500011/00001.webp")
        #expect(pages[0].transform != nil)
        #expect(pages[1].transform == nil)                  // GIFs are not scrambled
        #expect(pages[2].url.absoluteString.hasSuffix("/00003.webp?v=2"))
        #expect(pages[0].headers["Referer"] == "https://ref.example/")
    }

    @Test func pagesNeedImageHost() throws {
        #expect(throws: SourceError.self) {
            try JMMapping(imageHost: nil, referer: nil).pages(JMChapterImagesDTO(fixture("chapter")), chapterId: "1")
        }
    }

    @Test func searchPayload() throws {
        let result = JMSearchDTO(try fixture("search"))
        #expect(result.total == 2)
        #expect(result.redirectAid == nil)
        #expect(result.content.map(\.name) == ["甲", "乙"])
    }
}

struct DescrambleTests {
    @Test func segmentCounts() {
        #expect(JMDescramble.segmentCount(chapterId: 100_000, pageName: "001") == 0)
        #expect(JMDescramble.segmentCount(chapterId: 250_000, pageName: "001") == 10)
        // md5("50000000003") ends with "f" (102): (102 % 8) * 2 + 2
        #expect(JMDescramble.segmentCount(chapterId: 500_000, pageName: "00003") == 14)
        // Upstream switches to 8-way at `aid >= 421926`; md5("42192600002") ends with "5" (53).
        #expect(JMDescramble.segmentCount(chapterId: 421_926, pageName: "00002") == 12)
        #expect(JMDescramble.segmentCount(chapterId: 421_925, pageName: "00002") == 20)
        #expect(JMDescramble.forPage(chapterId: "100", image: "00001.webp") == nil)
        #expect(JMDescramble.forPage(chapterId: "250000", image: "00001.gif") == nil)
        #expect(JMDescramble.pageName("a/b/00012.webp?v=1") == "00012")
    }

    @Test func stripsCoverEveryRowOnce() {
        for (height, segments) in [(100, 10), (103, 7), (2000, 14)] {
            let strips = JMDescramble.strips(height: height, segments: segments)
            #expect(strips.map(\.height).reduce(0, +) == height)
            #expect(Set(strips.flatMap { $0.destinationY..<($0.destinationY + $0.height) }).count == height)
            #expect(Set(strips.flatMap { $0.sourceY..<($0.sourceY + $0.height) }).count == height)
        }
    }

    /// Builds an image whose row y has gray level y, scrambles it the way JM does,
    /// and checks the transform restores the original order.
    @Test func restoresScrambledImage() throws {
        let width = 4, height = 23, segments = 5
        var original = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width { for c in 0..<3 { original[(y * width + x) * 4 + c] = UInt8(y * 10) } } }
        var scrambled = original
        for strip in JMDescramble.strips(height: height, segments: segments) {
            for row in 0..<strip.height {
                let from = (strip.destinationY + row) * width * 4, to = (strip.sourceY + row) * width * 4
                scrambled.replaceSubrange(to..<(to + width * 4), with: original[from..<(from + width * 4)])
            }
        }
        let image = try #require(makeImage(scrambled, width: width, height: height))
        let restored = try JMDescramble(segments: segments).apply(to: image)
        let pixels = try #require(rgba(restored))
        for y in 0..<height {
            #expect(pixels[(y * width + 1) * 4] == UInt8(y * 10), "row \(y)")
        }
    }

    func makeImage(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func rgba(_ image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        guard let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }
}

struct ListFilterTests {
    @Test func catalogAndFilters() {
        let source = JMSource()
        #expect(source.catalog.map(\.id) == ["ranking", "weekly", "latest"])
        let ranking = source.filters(for: source.catalog[0])
        #expect(ranking.groups.map(\.id) == ["o", "c"])
        #expect(ranking.groups[1].options.first?.id == "latest")
        let hanman = source.filters(for: JMLists.ranking(rankTag: "hanManTypeMap"))
        #expect(hanman.groups[1].options.map(\.id) == ["hanman", "hanman_chinese"])
        #expect(source.filters(for: JMLists.latest).groups.isEmpty)
        #expect(JMLists.weekly(today: 3).params["date"] == "3")
    }
}
