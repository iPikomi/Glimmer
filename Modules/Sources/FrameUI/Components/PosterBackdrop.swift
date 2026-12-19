import SwiftUI
import UIKit
import CoreImage
import FrameCore

/// The colour of a poster, for pages that take on the colour of what they show (the detail
/// page, the home poster), as SenPlayer and Infuse do.
public enum PosterTint {
    /// Until the cover has loaded, or while covers are hidden.
    public static let fallback = Color(red: 0.11, green: 0.11, blue: 0.13)

    /// The cover's average colour, kept in hue but made dark and calm enough for white text,
    /// like the tinted pages of SenPlayer or Infuse.
    public static func color(of image: UIImage) async -> Color {
        await Task.detached(priority: .utility) {
            guard let input = CIImage(image: image) else { return fallback }
            let filter = CIFilter(name: "CIAreaAverage",
                                  parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)])
            guard let output = filter?.outputImage else { return fallback }
            var pixel = [UInt8](repeating: 0, count: 4)
            CIContext(options: [.workingColorSpace: NSNull()])
                .render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                        format: .RGBA8, colorSpace: nil)
            return tone(UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                                blue: CGFloat(pixel[2]) / 255, alpha: 1))
        }.value
    }

    /// An average colour made dark and calm enough for white text, keeping its hue.
    public static func tone(_ average: UIColor) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: min(0.7, max(0.25, saturation * 1.2)), brightness: min(0.42, max(0.26, brightness * 0.55)))
    }
}

/// Behind the whole page, fixed while it scrolls: the cover blurred until only its colours are
/// left, washed with the poster's main colour, as SenPlayer does.
public struct PosterBackdrop: View {
    let media: MediaSummary?
    let tint: Color
    @Environment(\.coversHidden) private var coversHidden

    public init(media: MediaSummary?, tint: Color) {
        self.media = media
        self.tint = tint
    }

    public var body: some View {
        tint
            .overlay {
                if !coversHidden, let media {
                    RemoteImage(media.cover, maxPixel: 160)
                        .blur(radius: 70, opaque: true)
                        .opacity(0.7)
                }
            }
            .overlay { tint.opacity(0.45) }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.25), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}
