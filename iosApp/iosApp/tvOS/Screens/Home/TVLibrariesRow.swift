#if os(tvOS)
import SwiftUI

/// A row of library cards: every library on Home, or a library's other
/// screens on its own page.
struct TVLibrariesRow: View {
    static let id = "home.libraries"

    struct Entry: Identifiable {
        let library: Library
        /// The screen the card opens; nil is the library itself.
        var page: TVLibraryPill?
        var id: String { page?.rawValue ?? String(library.id) }
    }

    let title: String
    let entries: [Entry]
    var isFirst = false
    var isTopMenuFocused = false
    var focusRequest = 0
    var mayClaimFocus: () -> Bool = { false }
    var onMoveUp: (() -> Void)?
    var onFocus: ((Entry) -> Void)?

    @Environment(AppRouter.self) private var router
    @FocusState private var focusedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: title)
                .font(.siloHeadline)
                .lineLimit(1)
                .padding(.horizontal, SiloTheme.safePadding)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 28) {
                        ForEach(entries) { entry in
                            TVLibraryCard(library: entry.library, page: entry.page, width: 380) {
                                if let page = entry.page {
                                    router.navigate(to: .libraryPage(entry.library, page))
                                } else {
                                    router.requestedLibrary = .init(library: entry.library)
                                }
                            }
                            .focused($focusedID, equals: entry.id)
                            .id(entry.id)
                        }
                    }
                    .padding(.vertical, SiloTheme.Skyline.rowBandCardVerticalPadding)
                }
                .padding(.horizontal, SiloTheme.safePadding)
                .scrollClipDisabled()
                .focusSection()
                .applyDefaultFirstItemFocus(
                    enabled: isFirst, binding: $focusedID, firstItemId: entries.first?.id,
                    priority: isTopMenuFocused ? .userInitiated : .automatic
                )
                .task(id: focusRequest) {
                    guard isFirst, focusRequest > 0, mayClaimFocus(), let first = entries.first else { return }
                    proxy.scrollTo(first.id, anchor: .leading)
                    await Task.yield()
                    guard !Task.isCancelled, mayClaimFocus() else { return }
                    focusedID = first.id
                }
                .onChange(of: focusedID) { _, id in
                    if let entry = entries.first(where: { $0.id == id }) { onFocus?(entry) }
                }
                .modifier(TVCatalogFirstRowBoundary(onMoveUp: isFirst ? onMoveUp : nil))
            }
        }
    }
}
#endif
