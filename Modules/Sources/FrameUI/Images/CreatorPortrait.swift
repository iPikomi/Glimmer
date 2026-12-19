import SwiftUI
import FrameCore
import FrameImages

public struct CreatorPortrait: View {
    private let provider: any CreatorPortraitProviding
    private let query: ListQuery
    private let preview: ImageRequest
    @Environment(\.imagePipeline) private var pipeline
    @Environment(\.coversHidden) private var hidden
    @State private var portrait: UIImage?
    @State private var usePreview = false

    public init(_ provider: any CreatorPortraitProviding, query: ListQuery, preview: ImageRequest) {
        self.provider = provider
        self.query = query
        self.preview = preview
    }

    public var body: some View {
        Group {
            if hidden {
                ProtectedCover(preview)
            } else if let portrait {
                Image(uiImage: portrait).resizable().scaledToFill()
                    .accessibilityLabel("博主头像")
            } else if usePreview {
                GeometryReader { proxy in
                    RemoteImage(preview, maxPixel: 320)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .accessibilityLabel("作品封面")
            } else {
                Circle().fill(.secondary.opacity(0.13))
            }
        }
        .task(id: Request(query: query, hidden: hidden)) {
            portrait = nil
            usePreview = false
            guard !hidden else { return }
            if let request = await provider.portrait(for: query), let pipeline,
               !Task.isCancelled, let image = try? await pipeline.image(request, maxPixel: 240) {
                if !Task.isCancelled { portrait = image }
            } else if !Task.isCancelled {
                usePreview = true
            }
        }
    }

    private struct Request: Equatable {
        let query: ListQuery
        let hidden: Bool
    }
}
