import SwiftUI
import UIKit
import FrameCore

/// Shown instead of a cover when covers are hidden, in the style of Telegram's hidden media:
/// the picture is reduced to a dozen colour cells that slowly drift into each other, under a
/// faint mosaic and a layer of drifting, twinkling dust. Nothing in the picture can be made
/// out, but neighbouring covers still look different.
public struct ProtectedCover: View {
    let request: ImageRequest?
    var onAverage: ((UIColor) -> Void)?
    @Environment(\.imagePipeline) private var pipeline
    @State private var palette: MosaicPalette?

    /// - Parameter request: the hidden picture, used only for its colours. Without one the
    ///   cover is drawn from the theme colour.
    ///   - onAverage: the picture's average colour once known, for pages that take their colour
    ///     from the cover without showing it.
    public init(_ request: ImageRequest? = nil, onAverage: ((UIColor) -> Void)? = nil) {
        self.request = request
        self.onAverage = onAverage
    }

    public var body: some View {
        MosaicVeil(palette: palette, seed: MosaicNoise.seed(request?.cacheKey ?? ""))
            .task(id: request?.cacheKey) { await load() }
            .accessibilityElement()
            .accessibilityLabel("封面已隐藏")
    }

    private func load() async {
        guard let request else { palette = nil; return }
        if let known = MosaicPalette.cached(request.cacheKey) {
            palette = known
            onAverage?(known.averageColor)
            return
        }
        guard let pipeline else { return }
        // A tiny decode is enough: only the average colours of a 3 × 4 grid are kept.
        let image: UIImage?
        if let hit = pipeline.cached(request, maxPixel: MosaicPalette.samplePixels) {
            image = hit
        } else {
            image = try? await pipeline.image(request, maxPixel: MosaicPalette.samplePixels, prefetch: true)
        }
        guard !Task.isCancelled, let cgImage = image?.cgImage, let sampled = MosaicPalette.sample(cgImage) else { return }
        MosaicPalette.remember(sampled, for: request.cacheKey)
        withAnimation(.easeOut(duration: 0.35)) { palette = sampled }
        onAverage?(sampled.averageColor)
    }
}

// MARK: - Palette

/// Average colours of a cover on a coarse grid: 3 × 4 for portrait pictures, 4 × 3 for landscape.
public struct MosaicPalette: Sendable, Equatable {
    public let columns: Int
    public let rows: Int
    /// Row-major from the top left, `columns * rows` entries, each RGB in 0...1.
    public let cells: [SIMD3<Double>]

    public init(columns: Int, rows: Int, cells: [SIMD3<Double>]) {
        precondition(columns > 0 && rows > 0 && cells.count == columns * rows)
        self.columns = columns
        self.rows = rows
        self.cells = cells
    }

    var average: SIMD3<Double> { cells.reduce(.zero, +) / Double(cells.count) }

    public var averageColor: UIColor {
        let rgb = average
        return UIColor(red: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1)
    }

    static let samplePixels = 64

    /// Averages `image` over the grid. Each cell is the mean of an 8 × 8 block of a small redraw,
    /// so the result does not depend on how the picture happens to be resampled.
    public static func sample(_ image: CGImage) -> MosaicPalette? {
        let landscape = image.width >= image.height
        let columns = landscape ? 4 : 3
        let rows = landscape ? 3 : 4
        let block = 8
        let width = columns * block
        let height = rows * block
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var cells: [SIMD3<Double>] = []
        cells.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = SIMD3<Double>.zero
                for y in row * block..<(row + 1) * block {
                    for x in column * block..<(column + 1) * block {
                        let i = (y * width + x) * 4
                        sum += SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
                    }
                }
                cells.append(sum / Double(block * block * 255))
            }
        }
        return MosaicPalette(columns: columns, rows: rows, cells: cells)
    }

    /// Cells varied around `base`, for covers without a picture and for the background shield.
    /// - Parameter depth: 0 keeps the colour as it is, 1 pulls it close to black.
    public static func tinted(_ base: SIMD3<Double>, depth: Double, seed: UInt64) -> MosaicPalette {
        let cells = (0..<12).map { i -> SIMD3<Double> in
            let k = MosaicNoise.value(i, 0, seed)
            let shade = (1 - depth) * (0.55 + 0.45 * k)
            // A slight shift towards blue in the darker cells keeps the mix from looking muddy.
            let cool = SIMD3<Double>(0.06, 0.08, 0.22) * (1 - k) * depth
            return (base * shade + cool).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
        }
        return MosaicPalette(columns: 3, rows: 4, cells: cells)
    }

    // A small in-memory cache, so scrolling back does not decode the picture again.
    @MainActor private static var memory: [String: MosaicPalette] = [:]

    @MainActor static func cached(_ key: String) -> MosaicPalette? { memory[key] }

    @MainActor static func remember(_ palette: MosaicPalette, for key: String) {
        if memory.count > 600 { memory.removeAll(keepingCapacity: true) }
        memory[key] = palette
    }
}

// MARK: - Drawing

/// The animated veil itself. Draws from `palette`, or from the theme colour when there is none.
/// Holds still when Reduce Motion is on.
///
/// Every pixel is worked out by a Metal shader (`MosaicVeil.metal`); each frame the CPU only
/// moves a dozen blob centres and three dust offsets. Drawing it with Core Graphics instead
/// re-rasterised every visible cover 30 times a second on the main thread, which made lists
/// stutter while scrolling.
public struct MosaicVeil: View {
    let palette: MosaicPalette?
    let seed: UInt64
    var depth: Double
    var animated: Bool
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - depth: how far the theme-colour fallback is darkened, 0...1.
    ///   - animated: false draws one still frame.
    public init(palette: MosaicPalette?, seed: UInt64, depth: Double = 0.45, animated: Bool = true) {
        self.palette = palette
        self.seed = seed
        self.depth = depth
        self.animated = animated
    }

    public var body: some View {
        let moving = animated && !reduceMotion
        let cells = palette ?? .tinted(Self.rgb(accent, scheme: colorScheme), depth: depth, seed: seed)
        let colors = cells.cells.flatMap { [Float($0.x), Float($0.y), Float($0.z)] }
        let seedHalves = MosaicFrame.seedHalves(seed)
        let scale = Float(displayScale)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { timeline in
            // Kept small so the drift maths stays precise; the jump every few hours is invisible.
            let t = moving ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7200) : 0
            let frame = MosaicFrame(palette: cells, seed: seed, t: t)
            let centers = frame.centers, drift = frame.drift
            Rectangle()
                .fill(.black)
                .visualEffect { content, proxy in
                    content.colorEffect(MosaicFrame.shader(
                        size: proxy.size, t: Float(t), scale: scale, seed: seedHalves,
                        grid: CGPoint(x: cells.columns, y: cells.rows),
                        colors: colors, centers: centers, drift: drift))
                }
        }
    }

    nonisolated static func rgb(_ color: Color, scheme: ColorScheme) -> SIMD3<Double> {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let resolved = color.resolve(in: environment)
        return SIMD3(Double(resolved.red), Double(resolved.green), Double(resolved.blue))
    }

    /// Compiles the shader ahead of time, so the first hidden cover does not hitch while the
    /// GPU pipeline is built.
    public static func prewarm() async {
        let palette = MosaicPalette.tinted(SIMD3(0.5, 0.3, 1), depth: 0.45, seed: 0)
        let frame = MosaicFrame(palette: palette, seed: 0, t: 0)
        let shader = MosaicFrame.shader(
            size: CGSize(width: 120, height: 160), t: 0, scale: 3, seed: .zero,
            grid: CGPoint(x: palette.columns, y: palette.rows),
            colors: palette.cells.flatMap { [Float($0.x), Float($0.y), Float($0.z)] },
            centers: frame.centers, drift: frame.drift)
        try? await shader.compile(as: .colorEffect)
    }
}

/// The per-frame inputs of the shader. Everything is a function of the time and the seed, so
/// the view keeps no state and every card can share the same clock.
struct MosaicFrame {
    /// Blob centres, x and y in 0...1 of the view, one per palette cell.
    let centers: [Float]
    /// How far each of the three dust layers has drifted, in points.
    let drift: [Float]

    init(palette: MosaicPalette, seed: UInt64, t: Double) {
        var centers: [Float] = []
        centers.reserveCapacity(palette.cells.count * 2)
        for row in 0..<palette.rows {
            for column in 0..<palette.columns {
                let i = row * palette.columns + column
                let phase = MosaicNoise.value(i, 1, seed) * 2 * .pi
                let speed = 0.22 + 0.18 * MosaicNoise.value(i, 2, seed)
                let x = (Double(column) + 0.5 + sin(t * speed + phase) * 0.42) / Double(palette.columns)
                let y = (Double(row) + 0.5 + cos(t * speed * 0.83 + phase * 1.7) * 0.42) / Double(palette.rows)
                centers += [Float(x), Float(y)]
            }
        }
        self.centers = centers
        // Each layer heads its own way at its own pace, swaying a little so the paths curve.
        var drift: [Float] = []
        for layer in 0..<3 {
            let heading = MosaicNoise.value(layer, 21, seed) * 2 * .pi
            let speed = [4.0, 7.5, 11.0][layer]
            let sway = 6 * sin(t * 0.3 + MosaicNoise.value(layer, 22, seed) * 9)
            drift += [Float(cos(heading) * speed * t - sin(heading) * sway),
                      Float(sin(heading) * speed * t + cos(heading) * sway)]
        }
        self.drift = drift
    }

    static func seedHalves(_ seed: UInt64) -> CGPoint {
        let folded = UInt32(truncatingIfNeeded: seed ^ (seed >> 32))
        return CGPoint(x: Double(folded & 0xffff), y: Double(folded >> 16))
    }

    nonisolated static func shader(size: CGSize, t: Float, scale: Float, seed: CGPoint, grid: CGPoint,
                                   colors: [Float], centers: [Float], drift: [Float]) -> Shader {
        ShaderLibrary.bundle(.module).mosaicVeil(
            .float2(size), .float(t), .float(scale), .float2(seed), .float2(grid),
            .floatArray(colors), .floatArray(centers), .floatArray(drift))
    }
}

/// Deterministic noise, so the veil needs no stored state.
public enum MosaicNoise {
    /// A stable seed for a string (Swift's own hashing changes on every launch).
    public static func seed(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    /// A value in 0..<1 for a pair of integers.
    static func value(_ a: Int, _ b: Int, _ seed: UInt64) -> Double {
        var x = UInt64(bitPattern: Int64(a)) &* 0x9e37_79b9_7f4a_7c15
        x ^= UInt64(bitPattern: Int64(b)) &* 0xbf58_476d_1ce4_e5b9
        x ^= seed
        x ^= x >> 30; x &*= 0xbf58_476d_1ce4_e5b9
        x ^= x >> 27; x &*= 0x94d0_49bb_1331_11eb
        x ^= x >> 31
        return Double(x >> 11) / Double(UInt64(1) << 53)
    }
}
