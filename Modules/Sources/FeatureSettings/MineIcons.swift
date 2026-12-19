import SwiftUI

/// Glimmer's own icon set for the 我的 pages: a white line glyph, drawn on a 24-point grid,
/// on a rounded tile with a soft gradient. One glyph per entry so the lists read at a glance.
public enum MineIcon: CaseIterable, Sendable {
    case account, lines, appearance, reading, subtitles, storage, about, lab, coverShield, appSwitcher

    var color: Color {
        switch self {
        case .account: Color(red: 0.22, green: 0.55, blue: 1.00)
        case .lines: Color(red: 0.18, green: 0.76, blue: 0.46)
        case .appearance: Color(red: 0.56, green: 0.38, blue: 1.00)
        case .reading: Color(red: 1.00, green: 0.58, blue: 0.20)
        case .subtitles: Color(red: 0.95, green: 0.36, blue: 0.30)
        case .storage: Color(red: 0.10, green: 0.68, blue: 0.78)
        case .about: Color(red: 1.00, green: 0.40, blue: 0.56)
        case .lab: Color(red: 0.52, green: 0.56, blue: 0.64)
        case .coverShield: Color(red: 0.36, green: 0.42, blue: 0.96)
        case .appSwitcher: Color(red: 0.12, green: 0.60, blue: 0.72)
        }
    }
}

/// The rounded tile with its glyph. 30 points in lists.
public struct MineIconTile: View {
    let icon: MineIcon
    let size: CGFloat

    public init(_ icon: MineIcon, size: CGFloat = 30) {
        self.icon = icon
        self.size = size
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(icon.color.gradient)
            .overlay {
                ZStack {
                    GlyphShape(icon: icon, part: .fill).fill(.white)
                    GlyphShape(icon: icon, part: .stroke)
                        .stroke(.white, style: StrokeStyle(lineWidth: size * 0.066, lineCap: .round, lineJoin: .round))
                }
                .padding(size * 0.17)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Tile for a source: its SF Symbol on the same tile shape, so source rows match the set.
struct SourceIconTile: View {
    let symbol: String
    var size: CGFloat = 30
    @Environment(\.accent) private var accent

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(accent.gradient)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A row label with a tile icon, used across the 我的 pages.
struct MineRow<Trailing: View>: View {
    let icon: MineIcon
    let title: String
    let trailing: Trailing

    init(_ icon: MineIcon, _ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            MineIconTile(icon)
            Text(title)
            Spacer(minLength: 8)
            trailing.foregroundStyle(.secondary)
        }
    }
}

extension MineRow where Trailing == EmptyView {
    init(_ icon: MineIcon, _ title: String) { self.init(icon, title) { EmptyView() } }
}

/// Each glyph has a stroked part and an optional filled part.
struct GlyphShape: Shape {
    enum Part { case stroke, fill }
    let icon: MineIcon
    let part: Part

    func path(in rect: CGRect) -> Path {
        let grid = part == .stroke ? strokePath : fillPath
        let scale = min(rect.width, rect.height) / 24
        return grid.applying(CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale)))
    }

    private var strokePath: Path {
        var p = Path()
        switch icon {
        case .account:
            p.addEllipse(in: CGRect(x: 8.2, y: 4.2, width: 7.6, height: 7.6))
            p.move(to: CGPoint(x: 4.8, y: 20))
            p.addCurve(to: CGPoint(x: 19.2, y: 20), control1: CGPoint(x: 5.6, y: 13.4), control2: CGPoint(x: 18.4, y: 13.4))
        case .lines:
            p.addEllipse(in: CGRect(x: 3.4, y: 3.4, width: 5.2, height: 5.2))
            p.addEllipse(in: CGRect(x: 15.4, y: 15.4, width: 5.2, height: 5.2))
            p.move(to: CGPoint(x: 8.8, y: 6))
            p.addCurve(to: CGPoint(x: 15.2, y: 18), control1: CGPoint(x: 21.5, y: 6), control2: CGPoint(x: 2.5, y: 18))
        case .appearance:
            p.addEllipse(in: CGRect(x: 4, y: 4, width: 16, height: 16))
        case .reading:
            p.move(to: CGPoint(x: 12, y: 7.4))
            p.addQuadCurve(to: CGPoint(x: 3.6, y: 6.2), control: CGPoint(x: 7.6, y: 4.9))
            p.addLine(to: CGPoint(x: 3.6, y: 17.8))
            p.addQuadCurve(to: CGPoint(x: 12, y: 19.2), control: CGPoint(x: 7.6, y: 16.6))
            p.addQuadCurve(to: CGPoint(x: 20.4, y: 17.8), control: CGPoint(x: 16.4, y: 16.6))
            p.addLine(to: CGPoint(x: 20.4, y: 6.2))
            p.addQuadCurve(to: CGPoint(x: 12, y: 7.4), control: CGPoint(x: 16.4, y: 4.9))
            p.addLine(to: CGPoint(x: 12, y: 19.2))
        case .subtitles:
            // A screen with two caption lines.
            p.addRoundedRect(in: CGRect(x: 3.4, y: 5, width: 17.2, height: 14), cornerSize: CGSize(width: 3, height: 3))
            p.move(to: CGPoint(x: 7, y: 12.6))
            p.addLine(to: CGPoint(x: 17, y: 12.6))
            p.move(to: CGPoint(x: 9, y: 15.6))
            p.addLine(to: CGPoint(x: 15, y: 15.6))
        case .storage:
            p.addEllipse(in: CGRect(x: 5, y: 3.6, width: 14, height: 5.2))
            p.move(to: CGPoint(x: 5, y: 6.2))
            p.addLine(to: CGPoint(x: 5, y: 17.8))
            p.addCurve(to: CGPoint(x: 19, y: 17.8), control1: CGPoint(x: 5, y: 21.3), control2: CGPoint(x: 19, y: 21.3))
            p.addLine(to: CGPoint(x: 19, y: 6.2))
            p.move(to: CGPoint(x: 5, y: 12))
            p.addCurve(to: CGPoint(x: 19, y: 12), control1: CGPoint(x: 5, y: 15.5), control2: CGPoint(x: 19, y: 15.5))
        case .about:
            break
        case .lab:
            p.move(to: CGPoint(x: 8.4, y: 3.8))
            p.addLine(to: CGPoint(x: 15.6, y: 3.8))
            p.move(to: CGPoint(x: 10, y: 3.8))
            p.addLine(to: CGPoint(x: 10, y: 9.6))
            p.addLine(to: CGPoint(x: 5.2, y: 17.6))
            p.addQuadCurve(to: CGPoint(x: 6.9, y: 20.2), control: CGPoint(x: 4.4, y: 20.2))
            p.addLine(to: CGPoint(x: 17.1, y: 20.2))
            p.addQuadCurve(to: CGPoint(x: 18.8, y: 17.6), control: CGPoint(x: 19.6, y: 20.2))
            p.addLine(to: CGPoint(x: 14, y: 9.6))
            p.addLine(to: CGPoint(x: 14, y: 3.8))
            p.move(to: CGPoint(x: 7.4, y: 14.4))
            p.addLine(to: CGPoint(x: 16.6, y: 14.4))
        case .coverShield:
            p.move(to: CGPoint(x: 2.8, y: 12))
            p.addQuadCurve(to: CGPoint(x: 21.2, y: 12), control: CGPoint(x: 12, y: 2.6))
            p.addQuadCurve(to: CGPoint(x: 2.8, y: 12), control: CGPoint(x: 12, y: 21.4))
            p.addEllipse(in: CGRect(x: 9.3, y: 9.3, width: 5.4, height: 5.4))
            p.move(to: CGPoint(x: 4.6, y: 4.6))
            p.addLine(to: CGPoint(x: 19.4, y: 19.4))
        case .appSwitcher:
            // Two cards as in the app switcher; the front one is closed by a lock bar.
            p.move(to: CGPoint(x: 8.2, y: 6.2))
            p.addLine(to: CGPoint(x: 17, y: 6.2))
            p.addQuadCurve(to: CGPoint(x: 19.8, y: 9), control: CGPoint(x: 19.8, y: 6.2))
            p.addLine(to: CGPoint(x: 19.8, y: 16.4))
            p.addRoundedRect(in: CGRect(x: 4.2, y: 9.6, width: 12.4, height: 11), cornerSize: CGSize(width: 2.6, height: 2.6))
            // The padlock's shackle; its body is in the fill.
            p.move(to: CGPoint(x: 8.9, y: 14.4))
            p.addArc(center: CGPoint(x: 10.4, y: 13.6), radius: 1.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: 11.9, y: 14.4))
        }
        return p
    }

    private var fillPath: Path {
        var p = Path()
        switch icon {
        case .appearance:
            // Left half of the disc: light and dark in one mark.
            p.move(to: CGPoint(x: 12, y: 4))
            p.addArc(center: CGPoint(x: 12, y: 12), radius: 8, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
            p.closeSubpath()
            // A small glint in the dark half.
            p.addEllipse(in: CGRect(x: 14.2, y: 7.6, width: 2.4, height: 2.4))
        case .about:
            p.addPath(sparkle(center: CGPoint(x: 11, y: 13), radius: 8.6))
            p.addPath(sparkle(center: CGPoint(x: 18.6, y: 5.4), radius: 3.4))
        case .lines:
            p.addEllipse(in: CGRect(x: 4.9, y: 4.9, width: 2.2, height: 2.2))
            p.addEllipse(in: CGRect(x: 16.9, y: 16.9, width: 2.2, height: 2.2))
        case .appSwitcher:
            // A small padlock in the front card.
            p.addRoundedRect(in: CGRect(x: 7.6, y: 14.4, width: 5.6, height: 4.2), cornerSize: CGSize(width: 0.9, height: 0.9))
        default:
            break
        }
        return p
    }
}

/// Four-pointed glint, the app's mark.
func sparkle(center c: CGPoint, radius r: CGFloat) -> Path {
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
