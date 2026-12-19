import SwiftUI
import UIKit
import FrameCore
import FrameImages

private struct ImagePipelineKey: EnvironmentKey {
    static let defaultValue: ImagePipeline? = nil
}

extension EnvironmentValues {
    public var imagePipeline: ImagePipeline? {
        get { self[ImagePipelineKey.self] }
        set { self[ImagePipelineKey.self] = newValue }
    }
}

/// A remote image that fills its frame. Retries a few times with backoff, then offers a
/// manual retry button.
public struct RemoteImage: View {
    let request: ImageRequest?
    var maxPixel: Int
    var contentMode: ContentMode
    var onLoad: ((UIImage) -> Void)?

    @Environment(\.imagePipeline) private var pipeline
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    public init(_ request: ImageRequest?, maxPixel: Int = 600, contentMode: ContentMode = .fill,
                onLoad: ((UIImage) -> Void)? = nil) {
        self.request = request
        self.maxPixel = maxPixel
        self.contentMode = contentMode
        self.onLoad = onLoad
    }

    public init(url: URL?, maxPixel: Int = 600, contentMode: ContentMode = .fill, onLoad: ((UIImage) -> Void)? = nil) {
        self.init(url.map { ImageRequest(url: $0) }, maxPixel: maxPixel, contentMode: contentMode, onLoad: onLoad)
    }

    public var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                Rectangle().fill(Color(uiColor: .secondarySystemFill))
                    .overlay {
                        if failed {
                            Button { failed = false; attempt += 1 } label: {
                                Image(systemName: "arrow.clockwise").font(.title3).foregroundStyle(.secondary)
                            }
                        }
                    }
            }
        }
        .task(id: "\(request?.cacheKey ?? "")#\(attempt)") { await load() }
    }

    private func load() async {
        guard let request, let pipeline else { return }
        if let cached = pipeline.cached(request, maxPixel: maxPixel) {
            image = cached
            onLoad?(cached)
            return
        }
        image = nil
        for delay in [0.0, 0.6, 1.8, 4.0] {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if Task.isCancelled { return }
            do {
                let loaded = try await pipeline.image(request, maxPixel: maxPixel)
                withAnimation(.easeOut(duration: 0.18)) { image = loaded }
                onLoad?(loaded)
                return
            } catch SourceError.notFound {
                break
            } catch {
                continue
            }
        }
        if !Task.isCancelled { failed = true }
    }
}
