import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// Legacy icon generator from the old name (open book on violet); the current icon lives in design/icon/.
let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
let bg = CGGradient(colorsSpace: space, colors: [rgb(0.60, 0.42, 1.0), rgb(0.33, 0.18, 0.78), rgb(0.16, 0.09, 0.42)] as CFArray,
    locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 1024, y: 0), options: [])
// Soft glow behind the book.
let glow = CGGradient(colorsSpace: space, colors: [rgb(1, 1, 1, 0.28), rgb(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 560), startRadius: 0,
    endCenter: CGPoint(x: 512, y: 560), endRadius: 460, options: [])
// Pages: two curved leaves meeting at the spine.
func leaf(_ dir: CGFloat, _ lift: CGFloat, _ color: CGColor) {
    let path = CGMutablePath()
    let spineTop = CGPoint(x: 512, y: 700 - lift * 0.3), spineBottom = CGPoint(x: 512, y: 300)
    path.move(to: spineBottom)
    path.addCurve(to: CGPoint(x: 512 + dir * 330, y: 330 + lift),
                  control1: CGPoint(x: 512 + dir * 110, y: 352), control2: CGPoint(x: 512 + dir * 230, y: 300 + lift))
    path.addLine(to: CGPoint(x: 512 + dir * 330, y: 740 + lift))
    path.addCurve(to: spineTop,
                  control1: CGPoint(x: 512 + dir * 230, y: 712 + lift), control2: CGPoint(x: 512 + dir * 110, y: 764 - lift * 0.3))
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
}
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: rgb(0.05, 0.02, 0.2, 0.45))
leaf(-1, -18, rgb(0.86, 0.82, 1.0))
leaf(1, -18, rgb(0.86, 0.82, 1.0))
ctx.setShadow(offset: .zero, blur: 0, color: nil)
leaf(-1, 0, rgb(1, 1, 1))
leaf(1, 0, rgb(0.97, 0.96, 1.0))
// Text lines on the pages.
ctx.setStrokeColor(rgb(0.55, 0.45, 0.95, 0.35))
ctx.setLineWidth(14)
ctx.setLineCap(.round)
for i in 0..<4 {
    let y = CGFloat(620 - i * 70)
    for dir: CGFloat in [-1, 1] {
        ctx.move(to: CGPoint(x: 512 + dir * 70, y: y - 6))
        ctx.addQuadCurve(to: CGPoint(x: 512 + dir * 270, y: y + 10), control: CGPoint(x: 512 + dir * 170, y: y - 22))
    }
}
ctx.strokePath()
// Ribbon bookmark hanging from the right page.
let ribbon = CGMutablePath()
ribbon.move(to: CGPoint(x: 640, y: 760))
ribbon.addLine(to: CGPoint(x: 720, y: 760))
ribbon.addLine(to: CGPoint(x: 720, y: 520))
ribbon.addLine(to: CGPoint(x: 680, y: 560))
ribbon.addLine(to: CGPoint(x: 640, y: 520))
ribbon.closeSubpath()
ctx.addPath(ribbon)
ctx.setFillColor(rgb(1.0, 0.45, 0.62))
ctx.fillPath()
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write icon") }
