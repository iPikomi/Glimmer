import Foundation
import CoreGraphics
import Testing
@testable import SourceJM

/// Synthetic scanlines cover uneven strip heights without bundling third-party artwork.
@Suite struct DescrambleSampleTests {
    struct Sample: CustomTestStringConvertible, Sendable {
        let chapterId: String
        let page: String
        let segments: Int
        var name: String { "\(chapterId)_\(page)" }
        var testDescription: String { "\(name) (\(segments) segments)" }
    }

    static let samples = [
        Sample(chapterId: "421926", page: "00002", segments: 12),   // first chapter of the 8-way rule
        Sample(chapterId: "1448778", page: "00002", segments: 6),   // well past 421926
        Sample(chapterId: "350000", page: "00004", segments: 18),   // 268850..<421926, 10-way rule
    ]

    @Test(arguments: samples)
    func restoresScanlines(_ sample: Sample) throws {
        let transform = try #require(JMDescramble.forPage(chapterId: sample.chapterId, image: "\(sample.page).webp"))
        #expect(transform.segments == sample.segments)

        // The first strip is 8 rows tall, all subsequent strips are 5 rows tall.
        let strips = (0..<sample.segments).map { i in
            Array((i == 0 ? 0 : 5 * i + 3)..<(5 * i + 8))
        }
        let scrambled = try image(rows: strips.reversed().flatMap { $0 })
        let expected = try image(rows: Array(0..<(5 * sample.segments + 3)))

        let actual = try rgb(transform.apply(to: scrambled))
        let reference = try rgb(expected)
        let mismatch = zip(actual.indices, zip(actual, reference)).first { $1.0 != $1.1 }?.0
        #expect(mismatch == nil, "first differing byte at \(mismatch.map { "row \($0 / (scrambled.width * 3))" } ?? "")")
        #expect(actual.count == reference.count)
    }

    /// The old rule kept the 10-way split up to and including 421926, which gives 8 strips here.
    @Test func boundaryChapterUsesEightWayRule() {
        #expect(JMDescramble.segmentCount(chapterId: 421_926, pageName: "00002") == 12)
        let lastValue = Int(md5Hex("42192600002").utf8.last ?? 0)
        #expect((lastValue % 10) * 2 + 2 == 8)
    }

    private func image(rows: [Int]) throws -> CGImage {
        let pixels = rows.flatMap { row -> [UInt8] in
            let shade = UInt8(row)
            return [shade, 255 - shade, 0, 255, 0, shade, 255 - shade, 255]
        }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        return try #require(CGImage(width: 2, height: rows.count, bitsPerComponent: 8,
                                    bitsPerPixel: 32, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// Draws into the same RGB buffer the transform uses and returns the RGB bytes row by row.
    private func rgb(_ image: CGImage) throws -> [UInt8] {
        let width = image.width, height = image.height
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](); out.reserveCapacity(width * height * 3)
        for pixel in 0..<(width * height) {
            out.append(data[pixel * 4]); out.append(data[pixel * 4 + 1]); out.append(data[pixel * 4 + 2])
        }
        return out
    }
}
