import SwiftUI
import FrameCore
import FrameUI
import FrameStorage

/// Search across the whole shelf: history, favorites, downloads and saved creators, each work once.
struct ShelfSearchResults: View {
    @Environment(LibraryStore.self) var library
    @Environment(\.accent) var accent
    @Environment(\.sources) var sources
    let query: String

    var body: some View {
        let hits = ShelfHit.search(query,
                                   history: library.history().map(\.media),
                                   favorites: library.favorites().map(\.media),
                                   downloads: DownloadGroup.group(library.downloads()).map(\.media))
        let words = query.split(whereSeparator: \.isWhitespace)
        let creators = library.savedCreators().filter { person in
            words.allSatisfy { person.works.title.range(of: $0, options: [.caseInsensitive, .widthInsensitive]) != nil }
        }
        let sections = ShelfFilter().sections(hits)
        if hits.isEmpty && creators.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !creators.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(sources.creatorLabel(creators)).font(.title3.bold())
                            FlowLayout(spacing: 8) {
                                ForEach(creators) { person in
                                    NavigationLink(value: Route.list(person.source, person.works)) {
                                        Label(person.works.title, systemImage: "person.fill")
                                            .font(.subheadline.weight(.medium))
                                            .padding(.horizontal, 12).padding(.vertical, 8)
                                            .background(accent.opacity(0.12), in: .capsule)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(sections, id: \.kind) { section in
                        let shape = CoverShape.dominant(section.items.map(\.media))
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(section.kind.shelfName).font(.title3.bold())
                                Text("\(section.items.count) 部").font(.footnote).foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: shape.gridColumns, spacing: 16) {
                                ForEach(section.items, id: \.media.ref) { hit in
                                    link(hit) { ShelfCard(media: hit.media, shape: shape, status: hit.placesText) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    /// Works that are only downloaded open their offline units; everything else opens the detail page.
    @ViewBuilder private func link<Content: View>(_ hit: ShelfHit, @ViewBuilder label: () -> Content) -> some View {
        if hit.places == [.downloads] {
            NavigationLink(value: ShelfDestination.downloadedWork(hit.media), label: label)
        } else {
            NavigationLink(value: Route.detail(hit.media), label: label)
        }
    }
}
