import SwiftUI
import FrameCore
import FrameUI

struct ArticleContentView: View {
    let sourceID: SourceID
    let article: ArticleBody
    let units: [MediaUnit]
    let articleCover: ImageRequest?
    let playerPresented: Bool
    let play: (MediaUnit) -> Void
    @Environment(\.coversHidden) private var protected
    @State private var gallery: ArticlePhoto?
    @State private var visible = Set<String>()

    @Environment(\.present) private var present
    @Environment(\.openURL) private var openURL
    @State private var webLink: URL?

    private func follow(_ link: ArticleLink, cover: ImageRequest? = nil) {
        switch link.destination {
        case .article(let ref):
            present(.detail(MediaSummary(ref: ref, title: link.title, cover: cover)))
        case .category(let query):
            present(.list(sourceID, query))
        case .search(let query):
            present(.search(sourceID, query))
        case .web:
            webLink = link.url
        }
    }

    @ViewBuilder private func linkedText(_ spans: [ArticleSpan], heading: Bool) -> some View {
        if spans.count == 1, case .link(let link) = spans[0] {
            linkButton(link)
        } else {
            let text = spans.reduce(into: AttributedString()) { result, span in
                switch span {
                case .text(let value): result.append(AttributedString(value))
                case .link(let link):
                    var label = AttributedString(link.title)
                    label.link = link.url
                    label.underlineStyle = .single
                    result.append(label)
                }
            }
            Text(text)
                .font(heading ? .title3.bold() : .body)
                .lineSpacing(6)
                .tint(Color(red: 0.57, green: 0.86, blue: 1))
                .environment(\.openURL, OpenURLAction { url in
                    for case let .link(link) in spans where link.url == url {
                        follow(link)
                        return .handled
                    }
                    return .discarded
                })
        }
    }

    private func linkButton(_ link: ArticleLink, cover: ImageRequest? = nil) -> some View {
        Button { follow(link, cover: cover) } label: {
            HStack(spacing: 10) {
                Image(systemName: "link")
                Text(link.title).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if case .web = link.destination {
                    Image(systemName: "arrow.up.right.square")
                } else {
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(link.title)
    }

    private func picture(_ block: ArticleBlock, request: ImageRequest, ratio: Double?) -> some View {
        let photo = ArticlePhoto(id: block.id, request: request)
        return VStack(spacing: 0) {
            Button {
                if let link = block.imageLink { follow(link, cover: request) }
                else { gallery = photo }
            } label: {
                Color.clear.aspectRatio(ratio ?? 1, contentMode: .fit)
                    .overlay {
                        if !visible.contains(block.id) {
                            Color.white.opacity(0.05)
                        } else if protected {
                            ProtectedCover(request)
                                .overlay {
                                    if block.imageLink == nil {
                                        Label("查看图片", systemImage: "eye").padding(12).background(.ultraThinMaterial, in: Capsule())
                                    }
                                }
                        } else {
                            RemoteImage(request, maxPixel: 1440, contentMode: .fit)
                        }
                    }
                    .clipped()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(block.imageLink?.title ?? "全屏查看图片")
            .overlay(alignment: .topTrailing) {
                if block.imageLink != nil {
                    Button { gallery = photo } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.55), in: Circle())
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("全屏查看图片")
                }
            }
            if let link = block.imageLink {
                linkButton(link, cover: request).background(.white.opacity(0.1))
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .onScrollVisibilityChange(threshold: 0.01) { show in
            if show { visible.insert(block.id) } else { visible.remove(block.id) }
        }
    }

    private var photos: [ArticlePhoto] {
        article.blocks.compactMap {
            guard case let .image(request, _) = $0.content else { return nil }
            return ArticlePhoto(id: $0.id, request: request)
        }
    }

    var body: some View {
        // Measure text and reserved photo heights eagerly for precise restoration.
        // The actual images are loaded only as they enter the viewport.
        VStack(alignment: .leading, spacing: 18) {
            ForEach(article.blocks) { block in
                content(block)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(block.id)
            }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 18)
        .alert("打开网页？", isPresented: Binding(
            get: { webLink != nil }, set: { if !$0 { webLink = nil } }
        ), presenting: webLink) { url in
            Button("取消", role: .cancel) {}
            Button("打开") { openURL(url) }
        } message: { url in
            Text(url.host ?? url.absoluteString)
        }
        .fullScreenCover(item: $gallery) { selected in
            ArticleGallery(photos: photos, selected: selected.id)
        }
    }

    @ViewBuilder private func content(_ block: ArticleBlock) -> some View {
        switch block.content {
        case let .heading(title):
            Text(title).font(.title3.bold()).padding(.top, 8).textSelection(.enabled)
        case let .paragraph(text):
            Text(text).font(.body).lineSpacing(6).textSelection(.enabled)
        case let .linkedText(spans, heading):
            linkedText(spans, heading: heading)
        case let .image(request, ratio):
            picture(block, request: request, ratio: ratio)
        case let .video(ref, poster):
            if let unit = units.first(where: { $0.ref == ref }) {
                Button { play(unit) } label: {
                    // Keep the resolved still while scrolling or showing the full-screen player.
                    // Only network and decoding work depend on visibility.
                    ClipPoster(unit: unit, poster: poster, variant: article.previewSources[ref],
                               fallback: articleCover,
                               active: visible.contains(block.id) && !playerPresented && gallery == nil)
                        .id(unit.ref)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放" + unit.title)
                .onScrollVisibilityChange(threshold: 0.1) { show in
                    if show { visible.insert(block.id) } else { visible.remove(block.id) }
                }
            }
        case let .unavailable(message):
            Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
        }
    }
}

private struct ArticlePhoto: Identifiable {
    let id: String
    let request: ImageRequest
}

private struct ArticleGallery: View {
    let photos: [ArticlePhoto]
    @State var selected: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TabView(selection: $selected) {
            ForEach(photos) { photo in
                ZoomPhoto(request: photo.request).tag(photo.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) {
            HStack {
                if let index = photos.firstIndex(where: { $0.id == selected }) {
                    Text("\(index + 1) / \(photos.count)").monospacedDigit()
                }
                Spacer()
                Button("关闭", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            }
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}

private struct ZoomPhoto: View {
    let request: ImageRequest
    @State private var zoom = 1.0
    @State private var size: CGSize = .zero
    @GestureState private var scale = 1.0
    @State private var offset = CGSize.zero
    @GestureState private var drag = CGSize.zero

    var body: some View {
        RemoteImage(request, maxPixel: 3200, contentMode: .fit)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .scaleEffect(min(5, max(1, zoom * scale)))
            .offset(x: offset.width + drag.width, y: offset.height + drag.height)
            .gesture(MagnifyGesture().updating($scale) { value, state, _ in state = value.magnification }
                .onEnded { value in
                    zoom = min(5, max(1, zoom * value.magnification))
                    offset = .zero
                })
            .gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    let x = size.width * (zoom - 1) / 2
                    let y = size.height * (zoom - 1) / 2
                    offset.width = max(-x, min(x, offset.width + value.translation.width))
                    offset.height = max(-y, min(y, offset.height + value.translation.height))
                }, isEnabled: zoom > 1)
            .onTapGesture(count: 2) {
                withAnimation { zoom = zoom == 1 ? 2.5 : 1; offset = .zero }
            }
    }
}
