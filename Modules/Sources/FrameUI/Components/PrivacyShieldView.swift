import SwiftUI

/// What the app switcher shows instead of the app: a dark, slowly drifting mosaic in the theme
/// colour with the app's mark, the way private browsing and banking apps hide their screens.
public struct PrivacyShieldView: View {
    let title: String
    var animated: Bool

    public init(title: String = "微光", animated: Bool = true) {
        self.title = title
        self.animated = animated
    }

    public var body: some View {
        ZStack {
            Color.black
            MosaicVeil(palette: nil, seed: 0x6d69_6775_616e, depth: 0.62, animated: animated)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 14) {
                GlimmerMark()
                    .fill(LinearGradient(colors: [.white, .white.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 34, height: 34)
                    .frame(width: 78, height: 78)
                    .glassEffect(.regular, in: .circle)
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Label("内容已隐藏", systemImage: "lock.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.62))
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

/// The app's four-pointed glint with a small companion, as on the icon.
struct GlimmerMark: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        var p = Path()
        p.addPath(glint(CGPoint(x: rect.midX - unit, y: rect.midY + unit), unit * 9.5))
        p.addPath(glint(CGPoint(x: rect.midX + unit * 7.4, y: rect.midY - unit * 7.4), unit * 3.6))
        return p
    }

    private func glint(_ c: CGPoint, _ r: CGFloat) -> Path {
        let k = r * 0.16
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        p.closeSubpath()
        return p
    }
}
