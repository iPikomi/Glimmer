import SwiftUI

/// Built-in animated avatars, drawn in code so they stay sharp and cost nothing to ship.
/// The raw value is what `AppSettings.avatar` stores.
public enum AvatarKind: String, CaseIterable, Identifiable, Sendable {
    case glimmer, cat, ghost, planet, jelly, cloud

    public var id: String { rawValue }

    public init(stored: String) { self = AvatarKind(rawValue: stored) ?? .glimmer }

    public var name: String {
        switch self {
        case .glimmer: "微光"
        case .cat: "橘猫"
        case .ghost: "小幽灵"
        case .planet: "星环"
        case .jelly: "果冻"
        case .cloud: "云朵"
        }
    }
}

/// One avatar, animated unless Reduce Motion is on or `animated` is false.
public struct AnimatedAvatar: View {
    let kind: AvatarKind
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ kind: AvatarKind, animated: Bool = true) {
        self.kind = kind
        self.animated = animated
    }

    public var body: some View {
        TimelineView(.animation(paused: !animated || reduceMotion)) { timeline in
            let t = animated && !reduceMotion ? timeline.date.timeIntervalSinceReferenceDate : 1.2
            Canvas { context, size in
                let unit = min(size.width, size.height) / 100
                context.scaleBy(x: unit, y: unit)
                AvatarPainter(t: t).draw(kind, in: &context)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.circle)
        .accessibilityLabel("头像：\(kind.name)")
    }
}

/// Draws on a 100 × 100 grid.
private struct AvatarPainter {
    let t: Double

    func draw(_ kind: AvatarKind, in g: inout GraphicsContext) {
        switch kind {
        case .glimmer: glimmer(&g)
        case .cat: cat(&g)
        case .ghost: ghost(&g)
        case .planet: planet(&g)
        case .jelly: jelly(&g)
        case .cloud: cloud(&g)
        }
    }

    // MARK: Shared

    private func background(_ g: inout GraphicsContext, _ top: Color, _ bottom: Color) {
        g.fill(Path(CGRect(x: 0, y: 0, width: 100, height: 100)),
               with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: 100)))
    }

    private func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    private func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h))
    }

    /// Eyes open most of the time, with a quick blink every `period` seconds.
    private func eyeOpen(period: Double, offset: Double = 0) -> Double {
        let phase = (t + offset).truncatingRemainder(dividingBy: period)
        guard phase < 0.18 else { return 1 }
        return max(0.08, abs(cos(phase / 0.18 * .pi)))
    }

    private func smile(_ g: inout GraphicsContext, x: Double, y: Double, width: Double, color: Color, line: Double = 2.4) {
        var p = Path()
        p.move(to: CGPoint(x: x - width / 2, y: y))
        p.addQuadCurve(to: CGPoint(x: x + width / 2, y: y), control: CGPoint(x: x, y: y + width * 0.7))
        g.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: line, lineCap: .round))
    }

    private func blush(_ g: inout GraphicsContext, _ x: Double, _ y: Double, _ gap: Double) {
        let pink = Color(red: 1, green: 0.45, blue: 0.55).opacity(0.45)
        g.fill(oval(x - gap, y, 9, 5), with: .color(pink))
        g.fill(oval(x + gap, y, 9, 5), with: .color(pink))
    }

    // MARK: Avatars

    /// A glowing orb with three glints circling it: the app's own mark.
    private func glimmer(_ g: inout GraphicsContext) {
        background(&g, Color(red: 0.40, green: 0.25, blue: 0.92), Color(red: 0.10, green: 0.08, blue: 0.32))
        let pulse = sin(t * 2)
        g.drawLayer { layer in
            layer.addFilter(.blur(radius: 9))
            layer.fill(circle(50, 50, 30 + pulse * 3), with: .color(Color(red: 1, green: 0.62, blue: 0.95).opacity(0.55)))
        }
        g.fill(circle(50, 50, 19 + pulse * 1.5),
               with: .radialGradient(Gradient(colors: [.white, Color(red: 1, green: 0.78, blue: 0.97), Color(red: 0.78, green: 0.50, blue: 1)]),
                                     center: CGPoint(x: 45, y: 44), startRadius: 0, endRadius: 24))
        for i in 0..<3 {
            let angle = t * 0.9 + Double(i) * 2 * .pi / 3
            let x = 50 + cos(angle) * 33
            let y = 50 + sin(angle) * 33
            let size = 5 + sin(t * 3 + Double(i) * 1.7) * 1.8
            g.fill(sparkle(center: CGPoint(x: x, y: y), radius: size), with: .color(.white.opacity(0.92)))
        }
        g.fill(sparkle(center: CGPoint(x: 50, y: 50), radius: 9 + pulse), with: .color(.white))
    }

    /// An orange cat that tilts its head and blinks.
    private func cat(_ g: inout GraphicsContext) {
        background(&g, Color(red: 1.0, green: 0.78, blue: 0.42), Color(red: 0.98, green: 0.50, blue: 0.26))
        var head = g
        head.translateBy(x: 50, y: 80)
        head.rotate(by: .degrees(sin(t * 1.3) * 7))
        head.translateBy(x: -50, y: -80)
        let fur = Color(red: 1, green: 0.95, blue: 0.86)
        let ink = Color(red: 0.25, green: 0.17, blue: 0.14)
        for side in [-1.0, 1.0] {
            var ear = Path()
            ear.move(to: CGPoint(x: 50 + side * 9, y: 40))
            ear.addLine(to: CGPoint(x: 50 + side * 25, y: 17 - sin(t * 1.3 + side) * 1.5))
            ear.addLine(to: CGPoint(x: 50 + side * 29, y: 46))
            ear.closeSubpath()
            head.fill(ear, with: .color(fur))
            var inner = Path()
            inner.move(to: CGPoint(x: 50 + side * 14, y: 40))
            inner.addLine(to: CGPoint(x: 50 + side * 24, y: 25))
            inner.addLine(to: CGPoint(x: 50 + side * 26, y: 42))
            inner.closeSubpath()
            head.fill(inner, with: .color(Color(red: 1, green: 0.66, blue: 0.70)))
        }
        head.fill(oval(50, 57, 60, 48), with: .color(fur))
        // Stripes on the forehead.
        for dx in [-6.0, 0, 6] {
            var stripe = Path()
            stripe.move(to: CGPoint(x: 50 + dx, y: 35))
            stripe.addLine(to: CGPoint(x: 50 + dx * 0.8, y: 42))
            head.stroke(stripe, with: .color(Color(red: 0.98, green: 0.62, blue: 0.30)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
        }
        let open = eyeOpen(period: 3.4)
        head.fill(oval(39, 56, 7, 9 * open), with: .color(ink))
        head.fill(oval(61, 56, 7, 9 * open), with: .color(ink))
        if open > 0.6 {
            head.fill(circle(40.5, 54, 1.4), with: .color(.white))
            head.fill(circle(62.5, 54, 1.4), with: .color(.white))
        }
        blush(&head, 50, 64, 17)
        var nose = Path()
        nose.move(to: CGPoint(x: 47.5, y: 62))
        nose.addLine(to: CGPoint(x: 52.5, y: 62))
        nose.addLine(to: CGPoint(x: 50, y: 65))
        nose.closeSubpath()
        head.fill(nose, with: .color(Color(red: 0.95, green: 0.45, blue: 0.50)))
        smile(&head, x: 46.5, y: 66, width: 7, color: ink, line: 1.8)
        smile(&head, x: 53.5, y: 66, width: 7, color: ink, line: 1.8)
        for side in [-1.0, 1.0] {
            for dy in [-2.5, 2.5] {
                var whisker = Path()
                whisker.move(to: CGPoint(x: 50 + side * 21, y: 63 + dy * 0.5))
                whisker.addLine(to: CGPoint(x: 50 + side * 33, y: 61 + dy))
                head.stroke(whisker, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
        }
    }

    /// A small ghost floating under twinkling stars.
    private func ghost(_ g: inout GraphicsContext) {
        background(&g, Color(red: 0.24, green: 0.27, blue: 0.58), Color(red: 0.08, green: 0.09, blue: 0.24))
        let stars: [(Double, Double)] = [(18, 22), (80, 18), (84, 46), (14, 58), (30, 84), (74, 80)]
        for (i, star) in stars.enumerated() {
            let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 2.4 + Double(i) * 1.9))
            g.fill(sparkle(center: CGPoint(x: star.0, y: star.1), radius: 2.6), with: .color(.white.opacity(twinkle)))
        }
        let bob = sin(t * 2) * 4
        let top = 30 + bob
        var body = Path()
        body.move(to: CGPoint(x: 28, y: 76 + bob))
        body.addLine(to: CGPoint(x: 28, y: top + 22))
        body.addArc(center: CGPoint(x: 50, y: top + 22), radius: 22, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        body.addLine(to: CGPoint(x: 72, y: 76 + bob))
        let waves = 4
        let phase = t * 5
        for i in 0..<waves {
            let x0 = 72 - Double(i) * 11
            let wobble = sin(phase + Double(i)) * 2.5
            body.addQuadCurve(to: CGPoint(x: x0 - 11, y: 76 + bob), control: CGPoint(x: x0 - 5.5, y: 83 + bob + wobble))
        }
        body.closeSubpath()
        g.drawLayer { layer in
            layer.addFilter(.blur(radius: 6))
            layer.fill(body, with: .color(.white.opacity(0.35)))
        }
        g.fill(body, with: .color(Color(red: 0.97, green: 0.97, blue: 1)))
        let ink = Color(red: 0.18, green: 0.18, blue: 0.32)
        let open = eyeOpen(period: 4.1, offset: 1)
        g.fill(oval(42, top + 20, 6, 9 * open), with: .color(ink))
        g.fill(oval(58, top + 20, 6, 9 * open), with: .color(ink))
        blush(&g, 50, top + 28, 14)
        g.fill(oval(50, top + 31, 4.5, 5 + sin(t * 2) * 1), with: .color(ink))
    }

    /// A ringed planet with a moon passing in front of and behind it.
    private func planet(_ g: inout GraphicsContext) {
        background(&g, Color(red: 0.08, green: 0.16, blue: 0.40), Color(red: 0.02, green: 0.04, blue: 0.14))
        for (i, star) in [(16.0, 20.0), (82, 26), (24, 80), (78, 84), (60, 12)].enumerated() {
            let a = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * 1.8 + Double(i) * 2.3))
            g.fill(circle(star.0, star.1, 1.3), with: .color(.white.opacity(a)))
        }
        let tilt = Angle.degrees(-18)
        let ring = oval(50, 50, 72, 20)
            .applying(CGAffineTransform(translationX: -50, y: -50).concatenating(CGAffineTransform(rotationAngle: tilt.radians)).concatenating(CGAffineTransform(translationX: 50, y: 50)))
        let ringStyle = StrokeStyle(lineWidth: 4.5)
        let ringColor = Color(red: 1, green: 0.85, blue: 0.62)
        let angle = t * 1.1
        let local = CGPoint(x: cos(angle) * 40, y: sin(angle) * 13)
        let moon = CGPoint(x: 50 + local.x * cos(tilt.radians) - local.y * sin(tilt.radians),
                           y: 50 + local.x * sin(tilt.radians) + local.y * cos(tilt.radians))
        let moonInFront = sin(angle) > 0
        let moonPath = circle(moon.x, moon.y, 5.5)
        let moonFill = GraphicsContext.Shading.color(Color(red: 0.88, green: 0.90, blue: 0.98))
        if !moonInFront { g.fill(moonPath, with: moonFill) }
        g.stroke(ring, with: .color(ringColor.opacity(0.85)), style: ringStyle)
        g.fill(circle(50, 50, 21),
               with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.66, blue: 0.42), Color(red: 0.86, green: 0.30, blue: 0.58)]),
                                     startPoint: CGPoint(x: 36, y: 32), endPoint: CGPoint(x: 64, y: 70)))
        // Bands on the planet.
        var bands = g
        bands.clip(to: circle(50, 50, 21))
        for (dy, w) in [(-7.0, 3.0), (4.0, 4.0)] {
            var band = Path()
            band.move(to: CGPoint(x: 26, y: 50 + dy + 4))
            band.addQuadCurve(to: CGPoint(x: 74, y: 50 + dy - 6), control: CGPoint(x: 50, y: 50 + dy + 3))
            bands.stroke(band, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: w))
        }
        // Front half of the ring.
        var front = g
        front.clip(to: Path(CGRect(x: 0, y: 50, width: 100, height: 50))
            .applying(CGAffineTransform(translationX: -50, y: -50).concatenating(CGAffineTransform(rotationAngle: tilt.radians)).concatenating(CGAffineTransform(translationX: 50, y: 50))))
        front.stroke(ring, with: .color(ringColor), style: ringStyle)
        if moonInFront { g.fill(moonPath, with: moonFill) }
    }

    /// A jelly that squishes and bounces.
    private func jelly(_ g: inout GraphicsContext) {
        background(&g, Color(red: 0.62, green: 0.94, blue: 0.84), Color(red: 0.24, green: 0.70, blue: 0.66))
        let squish = sin(t * 3.2)
        let width = 58 * (1 + 0.09 * squish)
        let height = 46 * (1 - 0.09 * squish)
        let bottom = 78.0
        g.fill(oval(50, bottom + 1, width * 0.9, 7), with: .color(.black.opacity(0.12)))
        let rect = CGRect(x: 50 - width / 2, y: bottom - height, width: width, height: height)
        var blob = Path()
        blob.move(to: CGPoint(x: rect.minX, y: rect.maxY - 6))
        blob.addCurve(to: CGPoint(x: rect.midX, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + height * 0.25),
                      control2: CGPoint(x: rect.minX + width * 0.2, y: rect.minY))
        blob.addCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - 6), control1: CGPoint(x: rect.maxX - width * 0.2, y: rect.minY),
                      control2: CGPoint(x: rect.maxX, y: rect.minY + height * 0.25))
        blob.addQuadCurve(to: CGPoint(x: rect.maxX - 6, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        blob.addLine(to: CGPoint(x: rect.minX + 6, y: rect.maxY))
        blob.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - 6), control: CGPoint(x: rect.minX, y: rect.maxY))
        blob.closeSubpath()
        g.fill(blob, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.66, blue: 0.80), Color(red: 0.96, green: 0.42, blue: 0.62)]),
                                          startPoint: CGPoint(x: 50, y: rect.minY), endPoint: CGPoint(x: 50, y: rect.maxY)))
        g.fill(oval(rect.minX + width * 0.28, rect.minY + height * 0.26, 10, 6), with: .color(.white.opacity(0.65)))
        let ink = Color(red: 0.35, green: 0.12, blue: 0.22)
        let eyeY = rect.minY + height * 0.52
        let open = eyeOpen(period: 2.9, offset: 0.7)
        g.fill(oval(41, eyeY, 5.5, 7 * open), with: .color(ink))
        g.fill(oval(59, eyeY, 5.5, 7 * open), with: .color(ink))
        blush(&g, 50, eyeY + 6, 15)
        smile(&g, x: 50, y: eyeY + 5, width: 7, color: ink)
    }

    /// A sleepy cloud drifting, with Z's floating up.
    private func cloud(_ g: inout GraphicsContext) {
        background(&g, Color(red: 0.58, green: 0.80, blue: 1.0), Color(red: 0.32, green: 0.52, blue: 0.95))
        let drift = sin(t * 0.9) * 2.5
        var puff = Path()
        puff.addPath(circle(35 + drift, 58, 14))
        puff.addPath(circle(52 + drift, 49, 19))
        puff.addPath(circle(67 + drift, 58, 13))
        puff.addRoundedRect(in: CGRect(x: 25 + drift, y: 55, width: 52, height: 17), cornerSize: CGSize(width: 8.5, height: 8.5))
        g.fill(puff.offsetBy(dx: 0, dy: 3), with: .color(Color(red: 0.25, green: 0.42, blue: 0.85).opacity(0.35)))
        g.fill(puff, with: .color(.white))
        let ink = Color(red: 0.24, green: 0.30, blue: 0.50)
        for x in [44.0, 58] {
            var lid = Path()
            lid.move(to: CGPoint(x: x - 4 + drift, y: 57))
            lid.addQuadCurve(to: CGPoint(x: x + 4 + drift, y: 57), control: CGPoint(x: x + drift, y: 61))
            g.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
        blush(&g, 51 + drift, 63, 12)
        g.fill(oval(51 + drift, 65, 3.6, 2.6 + (sin(t * 1.6) + 1) * 0.8), with: .color(ink))
        for i in 0..<3 {
            let p = (t * 0.32 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let opacity = sin(p * .pi)
            let text = Text("z").font(.system(size: 7 + p * 8, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(opacity))
            g.draw(text, at: CGPoint(x: 70 + p * 14 + drift, y: 40 - p * 24))
        }
    }
}

/// Telegram-style profile header: a large round avatar, the nickname and one status line.
struct ProfileHeader: View {
    let avatar: AvatarKind
    let nickname: String
    let status: String
    let edit: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: edit) {
                AnimatedAvatar(avatar)
                    .frame(width: 104, height: 104)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityHint("更换头像")
            VStack(spacing: 4) {
                Text(nickname).font(.title2.bold())
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

/// Sheet for picking an avatar and setting a nickname.
struct ProfileEditor: View {
    @Binding var avatar: String
    @Binding var nickname: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    AnimatedAvatar(AvatarKind(stored: avatar))
                        .frame(width: 112, height: 112)
                        .padding(.top, 12)
                    TextField("昵称", text: $draft)
                        .multilineTextAlignment(.center)
                        .font(.title3.weight(.semibold))
                        .padding(.vertical, 12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 24)
                        .submitLabel(.done)
                        .onSubmit(save)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("内置头像").font(.subheadline).foregroundStyle(.secondary).padding(.leading, 8)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 18) {
                            ForEach(AvatarKind.allCases) { kind in
                                let selected = AvatarKind(stored: avatar) == kind
                                Button {
                                    withAnimation(.snappy) { avatar = kind.rawValue }
                                } label: {
                                    VStack(spacing: 8) {
                                        AnimatedAvatar(kind)
                                            .frame(width: 76, height: 76)
                                            .padding(4)
                                            .overlay { Circle().strokeBorder(selected ? accent : .clear, lineWidth: 3) }
                                        Text(kind.name).font(.footnote).foregroundStyle(selected ? .primary : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(18)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous))
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("编辑资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", action: save)
                }
            }
            .onAppear { draft = nickname }
        }
    }

    private func save() {
        nickname = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        dismiss()
    }
}
