import Foundation
import UIKit
import FrameCore

/// Draws covers and comic pages once and keeps them as files, so the mock source works offline.
struct MockArtwork: Sendable {
    let directory: URL

    func cover(id: String, title: String, hue: Double) -> ImageRequest {
        ImageRequest(url: file("cover-\(id).png") {
            Self.draw(size: CGSize(width: 300, height: 400), hue: hue, title: title, caption: "示例")
        })
    }

    func page(chapter: Int, page: Int, of count: Int, hue: Double) -> ImageRequest {
        ImageRequest(url: file("page-\(chapter)-\(page).png") {
            Self.draw(size: CGSize(width: 800, height: 1200), hue: (hue + Double(page) * 0.06).truncatingRemainder(dividingBy: 1),
                      title: "第 \(chapter) 话", caption: "\(page) / \(count)")
        })
    }

    /// The file's URL, drawing it first when missing.
    private func file(_ name: String, draw: () -> UIImage) -> URL {
        let url = directory.appending(path: name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? draw().pngData()?.write(to: url, options: .atomic)
        }
        return url
    }

    private static func draw(size: CGSize, hue: Double, title: String, caption: String) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let top = UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1)
            let bottom = UIColor(hue: hue, saturation: 0.75, brightness: 0.35, alpha: 1)
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])

            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let titleFont = UIFont.systemFont(ofSize: size.width * 0.1, weight: .bold)
            let captionFont = UIFont.systemFont(ofSize: size.width * 0.06, weight: .medium)
            let titleRect = CGRect(x: size.width * 0.08, y: size.height * 0.36, width: size.width * 0.84, height: size.height * 0.3)
            (title as NSString).draw(in: titleRect, withAttributes: [.font: titleFont, .foregroundColor: UIColor.white,
                                                                     .paragraphStyle: style])
            let captionRect = CGRect(x: 0, y: size.height * 0.82, width: size.width, height: size.height * 0.1)
            (caption as NSString).draw(in: captionRect, withAttributes: [.font: captionFont,
                                                                         .foregroundColor: UIColor.white.withAlphaComponent(0.8),
                                                                         .paragraphStyle: style])
        }
    }
}
