#if os(tvOS)
import SwiftUI

/// A library as a wide card: its own picture, else one from its first row,
/// under its name. With `page`, a card for that screen of the library.
struct TVLibraryCard: View {
    let library: Library
    var page: TVLibraryPill?
    let width: CGFloat
    let open: () -> Void

    @State private var artwork: String?

    private var title: String {
        switch page {
        case nil: library.name
        case .browse: TVLibraryTabLabel.allTitles
        case .recommended, .collections: page?.title ?? library.name
        }
    }

    private var height: CGFloat { (width * 9 / 16).rounded() }

    var body: some View {
        Button(action: open) {
            Face { focused in
                face
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .strokeBorder(.white, lineWidth: focused ? 6 : 0)
                    }
                    .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 24, y: 12)
                    .scaleEffect(focused ? 1.05 : 1)
                    .animation(.easeOut(duration: SiloTheme.fastDuration), value: focused)
            }
        }
        .buttonStyle(.siloFlat)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityIdentifier("library.\(library.id)" + (page.map { ".\($0.rawValue)" } ?? ""))
        .task(id: library.id) { if page == nil { await loadArtwork() } }
    }

    private var face: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            if page == nil, let url = library.posterUrl ?? artwork {
                AsyncImageView(
                    url: url, targetSize: CGSize(width: width, height: height),
                    placeholderStyle: .clear, placeholderSymbol: nil
                )
                .frame(width: width, height: height)
                .clipped()
                LinearGradient(
                    colors: [.black.opacity(0), .black.opacity(0.8)],
                    startPoint: .center, endPoint: .bottom
                )
            }
            HStack(spacing: 14) {
                Image(systemName: page?.systemImage ?? library.navigationIcon)
                Text(verbatim: title)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .font(.system(size: width > 450 ? 32 : 26, weight: .semibold))
            .foregroundStyle(.white)
            .padding(width > 450 ? 28 : 20)
        }
        .frame(width: width, height: height)
        .background(Color.siloBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    /// The library page's own rows, which opening the card reads anyway.
    private func loadArtwork() async {
        guard library.posterUrl == nil else { return }
        var sections: SectionsResponse? = ResponseCache.shared.get(CacheKey.librarySections(library.id))
        if sections == nil {
            sections = try? await StartupContentPrefetcher.fetchLibrarySections(libraryId: library.id)
        }
        guard !Task.isCancelled else { return }
        artwork = Self.artwork(in: sections)
    }

    static func artwork(in response: SectionsResponse?) -> String? {
        response?.sections.lazy.flatMap(\.items)
            .filter { $0.type.lowercased() != "episode" }
            .compactMap(\.backdropUrl)
            .first { !$0.isEmpty }
    }

    /// Reads native focus itself, so a move redraws two cards and not the row.
    private struct Face<Tile: View>: View {
        @ViewBuilder let tile: (_ focused: Bool) -> Tile
        @Environment(\.isFocused) private var isFocused

        var body: some View { tile(isFocused) }
    }
}
#endif
