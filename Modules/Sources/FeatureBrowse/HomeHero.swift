import SwiftUI
import FrameCore
import FrameUI

/// Full-bleed poster pager at the top of the Discover tab, in the style of media players such as
/// SenPlayer or Infuse: the cover fills the width, runs up behind the status bar and dissolves
/// into the page, which takes on the colour of the poster on show. It shows the source's daily
/// ranking with each work's place, and pages turn by themselves.
struct HomeHero: View {
    let items: [MediaSummary]
    let height: CGFloat
    /// The items are today's ranking, in order.
    let ranked: Bool
    let sourceName: String
    /// The poster on show and its colour, for the page behind.
    let onCurrent: (MediaSummary, Color) -> Void

    /// One page of the pager, by its place in the strip. The strip is the posters with a copy
    /// of the last one before them and of the first one after them: swiping or sliding onto a
    /// copy looks exactly like reaching that poster, and once it settles the pager moves to the
    /// real one without anything moving on screen.
    typealias Slot = Int

    @State private var position: Slot?
    @State private var tints: [MediaRef: Color] = [:]
    @State private var scrolling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var looping: Bool { items.count > 1 }
    private var slots: Range<Slot> { looping ? 0..<(items.count + 2) : 0..<items.count }
    private var home: Slot { looping ? 1 : 0 }

    private func offset(of slot: Slot) -> Int {
        looping ? (slot - 1 + items.count) % items.count : slot
    }

    private var index: Int { offset(of: position ?? home) }

    var body: some View {
        ScrollView(.horizontal) {
            // A plain stack, not a lazy one: a lazy stack dropped the page sliding away during
            // back-to-back programmatic slides. There are only twelve pages.
            HStack(spacing: 0) {
                ForEach(slots, id: \.self) { slot in
                    let offset = offset(of: slot)
                    let media = items[offset]
                    NavigationLink(value: Route.detail(media)) {
                        HeroPoster(media: media, height: height, rank: ranked ? offset + 1 : nil, sourceName: sourceName) { color in
                            tints[media.ref] = color
                            if offset == index { onCurrent(media, color) }
                        }
                    }
                    .buttonStyle(.plain)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .onScrollPhaseChange { _, phase in
            scrolling = phase != .idle
            if phase == .idle { recentre() }
        }
        .frame(height: height)
        .overlay(alignment: .bottomTrailing) {
            if looping {
                PageDots(count: items.count, index: index).padding(.trailing, 20).padding(.bottom, 32)
            }
        }
        .onAppear { if position == nil { jump(to: home) } }
        .onChange(of: items.map(\.ref)) {
            jump(to: home)
            report()
        }
        // Keyed on the poster, not the slot, so moving off a copy does not restart the pause.
        .task(id: index) {
            report()
            await advance()
        }
    }

    private func report() {
        guard items.indices.contains(index) else { return }
        let media = items[index]
        onCurrent(media, tints[media.ref] ?? PosterTint.fallback)
    }

    /// From a copy at either end to the real poster, without moving anything on screen.
    private func recentre() {
        guard looping, !scrolling, let position else { return }
        if position == 0 {
            jump(to: items.count)
        } else if position == items.count + 1 {
            jump(to: 1)
        }
    }

    private func jump(to slot: Slot) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { position = slot }
    }

    /// Slides to the next poster after a pause, from the last one on to the first. Restarts
    /// whenever the poster changes, including when the person swipes, so a page they just
    /// reached stays up for the full pause.
    private func advance() async {
        guard looping else { return }
        // Once the slide that brought this poster has settled, leave the copy (a programmatic
        // slide does not always report its scroll phase).
        try? await Task.sleep(for: .seconds(0.9))
        guard !Task.isCancelled else { return }
        recentre()
        guard !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(5.1))
        guard !Task.isCancelled else { return }
        let next = min((position ?? home) + 1, items.count + 1)
        withAnimation(.spring(duration: 0.75, bounce: 0)) { position = next }
    }
}

struct HeroPoster: View {
    let media: MediaSummary
    let height: CGFloat
    let rank: Int?
    let sourceName: String
    let onTint: (Color) -> Void
    @Environment(\.coversHidden) private var coversHidden
    @Environment(\.accent) private var accent

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            // Portrait covers keep their top, where comic titles and faces usually are.
            .overlay(alignment: media.coverShape == .portrait ? .top : .center) { artwork }
            .clipped()
            // The picture dissolves into the page instead of ending on a line.
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay { scrims }
            .overlay(alignment: .bottomLeading) { caption }
            .contentShape(.rect)
    }

    @ViewBuilder private var artwork: some View {
        if coversHidden {
            ProtectedCover(media.cover) { onTint(PosterTint.tone($0)) }
        } else {
            RemoteImage(media.cover, maxPixel: 1200) { image in
                Task { onTint(await PosterTint.color(of: image)) }
            }
        }
    }

    /// A light wash at the top keeps the toolbar readable; a soft shade under the caption, easing
    /// out again at the bottom so no edge shows.
    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
            Spacer(minLength: 0)
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.3), location: 0.6),
                                   .init(color: .black.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: height * 0.4)
        }
        .allowsHitTesting(false)
    }

    /// The same caption as the detail page: source and rank, title, then one line of facts.
    private var caption: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(sourceName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(accent, in: .rect(cornerRadius: 6, style: .continuous))
                if media.ref.kind == .article {
                    Label("今日焦点", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                if let rank {
                    Text("今日第 \(rank) 名")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.6)) }
                }
                if let label = media.cornerLabel, !coversHidden {
                    Text(label)
                        .font(.caption)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.6)) }
                }
            }
            Text(media.title)
                .font(.title2.bold())
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !details.isEmpty {
                Text(details)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 6)
        .padding(.leading, 20)
        .padding(.trailing, 20)
        .padding(.bottom, 54)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Author or studio, then up to three badges such as duration or category.
    private var details: String {
        if media.ref.kind == .article { return media.subtitle ?? "" }
        return ([media.subtitle].compactMap { $0 } + media.badges.prefix(3)).joined(separator: " · ")
    }
}

struct PageDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { page in
                Capsule()
                    .fill(page == index ? Color.primary : Color.primary.opacity(0.25))
                    .frame(width: page == index ? 16 : 6, height: 6)
            }
        }
        .animation(.smooth, value: index)
        .accessibilityHidden(true)
    }
}

extension HomeHero {
    /// Poster height for a viewport: tall for portrait covers, shorter for video thumbnails so
    /// less of a 16:9 picture is cropped, and never more than most of the screen.
    static func height(for shape: CoverShape, in viewport: CGSize) -> CGFloat {
        guard viewport.width > 0, viewport.height > 0 else { return shape == .portrait ? 500 : 360 }
        return shape == .portrait
            ? min(viewport.width * 1.3, viewport.height * 0.7)
            : min(viewport.width * 0.9, viewport.height * 0.58)
    }
}
