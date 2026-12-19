import SwiftUI
import FrameCore
import FrameImages

/// Resolve a single still per clip. The labelled article image is a last
/// resort, never a temporary poster while a frame is being extracted.
public struct ClipPoster: View {
    let unit: MediaUnit
    let poster: ImageRequest?
    let variant: VideoVariant?
    let fallback: ImageRequest?
    let active: Bool
    @Environment(\.coversHidden) private var protected
    @Environment(\.imagePipeline) private var pipeline
    @Environment(\.scenePhase) private var phase
    @State private var result: Result?

    private enum Result {
        case still(UIImage)
        case article
    }

    public init(unit: MediaUnit, poster: ImageRequest?, variant: VideoVariant?, fallback: ImageRequest?, active: Bool = true) {
        self.unit = unit
        self.poster = poster
        self.variant = variant
        self.fallback = fallback
        self.active = active
    }

    public var body: some View {
        Color.black.opacity(0.32)
            .aspectRatio(16/9, contentMode: .fit)
            .overlay {
                if protected {
                    if active { ProtectedCover(poster ?? fallback) }
                } else if case let .still(preview) = result {
                    let image = Image(uiImage: preview)
                    image.resizable().scaledToFill().blur(radius: 18).opacity(0.55)
                    image.resizable().scaledToFit()
                } else if case .article = result, let fallback {
                    RemoteImage(fallback, maxPixel: 600)
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.12), .black.opacity(0.58)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                Image(systemName: "play.fill")
                    .font(.title2).padding(.leading, 3).frame(width: 54, height: 54)
                    .background(.black.opacity(0.4), in: Circle())
                    .glassEffect(.regular, in: .circle)
            }
            .overlay(alignment: .bottom) {
                HStack {
                    Text(unit.title).font(.subheadline.bold())
                    Spacer()
                    if !protected, case .article = result, fallback != nil {
                        Text("文章配图").font(.caption)
                    }
                }
                .padding(14)
            }
            .foregroundStyle(.white)
            .clipShape(.rect(cornerRadius: 14))
            .task(id: active && !protected && phase == .active) {
                guard active, !protected, phase == .active, result == nil, let pipeline else { return }
                if let image = pipeline.cachedVideoPoster(for: unit.ref) {
                    result = .still(image)
                    return
                }
                if let poster, let image = pipeline.cached(poster, maxPixel: 960) {
                    result = .still(image)
                    return
                }
                // Avoid fetching any part of a clip during a quick scroll.
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                var still: UIImage?
                if let poster { still = try? await pipeline.image(poster, maxPixel: 960) }
                if still == nil, let variant, !Task.isCancelled {
                    still = try? await pipeline.videoPoster(for: unit.ref, variant: variant)
                }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { result = still.map(Result.still) ?? .article }
            }
    }
}
