import Foundation
import CoreGraphics
import FrameCore

/// Undoes JM's page scrambling: the page is cut into horizontal strips stacked in reverse
/// order. The strip count depends on the chapter id and the page file name.
struct JMDescramble: ImageTransform {
    let segments: Int

    var cacheKey: String { "jm-descramble-\(segments)" }

    /// Chapters below this id are not scrambled.
    static let scrambleStartId = 220_980
    static let fixedSegmentsBeforeId = 268_850
    static let eightWayFromId = 421_926

    /// The transform for a page, or nil when the page is not scrambled.
    static func forPage(chapterId: String, image: String) -> JMDescramble? {
        guard let id = Int(chapterId) else { return nil }
        let name = pageName(image)
        if image.lowercased().split(separator: "?").first?.hasSuffix(".gif") == true { return nil }
        let count = segmentCount(chapterId: id, pageName: name)
        return count > 1 ? JMDescramble(segments: count) : nil
    }

    static func segmentCount(chapterId: Int, pageName: String) -> Int {
        if chapterId < scrambleStartId { return 0 }
        if chapterId < fixedSegmentsBeforeId { return 10 }
        let last = Int(md5Hex("\(chapterId)\(pageName)").utf8.last ?? 0)
        if chapterId >= eightWayFromId { return (last % 8) * 2 + 2 }
        return (last % 10) * 2 + 2
    }

    /// File name without directory, query or extension: `.../00012.webp?v=1` → `00012`.
    static func pageName(_ image: String) -> String {
        let path = image.split(separator: "?", maxSplits: 1).first.map(String.init) ?? image
        let file = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = file.lastIndex(of: ".") else { return file }
        return String(file[..<dot])
    }

    /// Destination and source rows (top-left origin) of each strip.
    static func strips(height: Int, segments: Int) -> [(destinationY: Int, sourceY: Int, height: Int)] {
        let remainder = height % segments
        return (0..<segments).map { index in
            var block = height / segments
            var destination = block * index
            let source = height - block * (index + 1) - remainder
            if index == 0 { block += remainder } else { destination += remainder }
            return (destination, source, block)
        }
    }

    func apply(to image: CGImage) throws -> CGImage {
        let width = image.width, height = image.height
        guard segments > 1, height >= segments else { return image }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw SourceError.parsing("无法创建图片缓冲区")
        }
        for strip in Self.strips(height: height, segments: segments) where strip.height > 0 {
            // `cropping(to:)` uses a top-left origin; drawing uses bottom-left.
            guard let piece = image.cropping(to: CGRect(x: 0, y: strip.sourceY, width: width, height: strip.height)) else {
                throw SourceError.parsing("图片切片失败")
            }
            context.draw(piece, in: CGRect(x: 0, y: height - strip.destinationY - strip.height, width: width, height: strip.height))
        }
        guard let result = context.makeImage() else { throw SourceError.parsing("图片还原失败") }
        return result
    }
}
