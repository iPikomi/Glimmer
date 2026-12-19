import Foundation
import CoreGraphics
import Testing
import UIKit
import UniformTypeIdentifiers
import FrameCore
@testable import FrameImages

/// Swaps the top and bottom halves of the image.
struct SwapHalves: ImageTransform {
    var cacheKey: String { "swap" }
    func apply(to image: CGImage) throws -> CGImage {
        let width = image.width, height = image.height, half = height / 2
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // CoreGraphics origin is bottom-left: the top half of the source is drawn at the bottom.
        context.draw(image.cropping(to: CGRect(x: 0, y: 0, width: width, height: half))!,
                     in: CGRect(x: 0, y: 0, width: width, height: half))
        context.draw(image.cropping(to: CGRect(x: 0, y: half, width: width, height: height - half))!,
                     in: CGRect(x: 0, y: half, width: width, height: height - half))
        return context.makeImage()!
    }
}

func pixel(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
    var data = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return (data[0], data[1], data[2])
}

/// PNG with a red top half and a blue bottom half.
func twoColorPNG(width: Int = 40, height: Int = 80) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

struct ImagePipelineTests {
    @Test func decodesWithoutTransform() throws {
        let image = try #require(ImagePipeline.decode(twoColorPNG(), transform: nil, maxPixel: 1000).cgImage)
        #expect(pixel(image, x: 5, y: 5).0 > 200)        // red on top
        #expect(pixel(image, x: 5, y: 75).2 > 200)       // blue at the bottom
    }

    @Test func appliesTransformBeforeDownsampling() throws {
        let image = try #require(ImagePipeline.decode(twoColorPNG(), transform: SwapHalves(), maxPixel: 40).cgImage)
        #expect(max(image.width, image.height) == 40)
        #expect(pixel(image, x: 2, y: 2).2 > 200)        // blue now on top
        #expect(pixel(image, x: 2, y: 37).0 > 200)       // red at the bottom
    }

    @Test func rejectsGarbage() {
        #expect(throws: SourceError.self) { try ImagePipeline.decode(Data("nope".utf8), transform: nil, maxPixel: 100) }
    }

    @Test func diskCacheRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DiskCache(directory: directory)
        let url = URL(string: "https://img.example/a.png")!
        #expect(cache.data(for: url) == nil)
        cache.store(Data([1, 2, 3]), for: url)
        #expect(cache.data(for: url) == Data([1, 2, 3]))
        #expect(cache.size() == 3)
        cache.removeAll()
        #expect(cache.data(for: url) == nil)
    }

    @Test func diskCacheDropsLeastRecentlyUsedOverLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DiskCache(directory: directory, limit: 100)
        let old = URL(string: "https://img.example/old.png")!
        cache.store(Data(repeating: 1, count: 40), for: old)
        // Age the only file so far, as if it was last used a week ago.
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7 * 86_400)],
                                                  ofItemAtPath: file.path)
        }
        let recent = [URL(string: "https://img.example/b.png")!, URL(string: "https://img.example/c.png")!]
        for url in recent { cache.store(Data(repeating: 2, count: 40), for: url) }
        cache.trim()
        #expect(cache.size() == 80)
        #expect(cache.data(for: old) == nil)
        for url in recent { #expect(cache.data(for: url) != nil) }
    }
}

private actor TestImageProvider: ImageDataProviding {
    var requests = 0
    let width: Int
    init(width: Int) { self.width = width }

    func imageData(for url: URL) async throws -> Data {
        requests += 1
        return twoColorPNG(width: width)
    }
}

@Test func providerCacheIsIsolatedAndRestoresAcrossLaunches() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = TestImageProvider(width: 40)
    let second = TestImageProvider(width: 60)
    let providers: [SourceID: any ImageDataProviding] = ["one": first, "two": second]
    let url = URL(string: "https://img.example/shared.jpg")!
    let a = ImageRequest(url: url, provider: "one")
    let b = ImageRequest(url: url, provider: "two")
    let pipeline = ImagePipeline(diskDirectory: directory, providers: providers)
    #expect(a.cacheKey != b.cacheKey)
    let image = try await pipeline.image(a, maxPixel: 1024)
    #expect(image.cgImage?.width == 40)
    let restored = ImagePipeline(diskDirectory: directory, providers: providers)
    let data = try await restored.renderedData(a)
    #expect(UIImage(data: data)?.cgImage?.width == 40)
    let other = try await restored.image(b, maxPixel: 1024)
    #expect(other.cgImage?.width == 60)
    #expect(await first.requests == 1)
    #expect(await second.requests == 1)
}
