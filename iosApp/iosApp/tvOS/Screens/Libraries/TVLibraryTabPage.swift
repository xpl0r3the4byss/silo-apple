#if os(tvOS)
import SwiftUI

/// The page of a tab that holds several libraries: a card for each.
struct TVLibraryTabPage: View {
    let title: String
    let libraries: [Library]
    /// The library Back came from, whose card takes focus.
    let lastLibraryID: Int?
    var focusRequest = 0
    var isTopMenuFocused = false
    let onTopMenuFocusRequest: (() -> Void)?

    @Environment(AppRouter.self) private var router
    @FocusState private var focused: Int?

    private let columns = Array(repeating: GridItem(.fixed(540), spacing: 50, alignment: .topLeading), count: 3)

    private var entryCard: Int? {
        libraries.first { $0.id == lastLibraryID }?.id ?? libraries.first?.id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                Text(verbatim: title)
                    .font(.system(size: 57, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 50) {
                    ForEach(libraries) { library in
                        TVLibraryCard(library: library, width: 540) {
                            router.requestedLibrary = .init(library: library)
                        }
                        .focused($focused, equals: library.id)
                    }
                }
                .focusSection()
                .modifier(TVCatalogFirstRowBoundary(onMoveUp: onTopMenuFocusRequest))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SiloTheme.safePadding)
            .padding(.top, TVTopMenuLayout.contentTopInset)
            .padding(.bottom, 80)
        }
        .scrollClipDisabled()
        .background { TVTabSplashBackground(splash: TVTabSplash(tab: title, libraries: libraries)) }
        .defaultFocus($focused, entryCard, priority: isTopMenuFocused ? .userInitiated : .automatic)
        .task(id: focusRequest) {
            guard focusRequest > 0, !isTopMenuFocused else { return }
            // The outgoing page's focus is torn down first.
            await Task.yield()
            guard !Task.isCancelled, !isTopMenuFocused else { return }
            focused = entryCard
        }
    }
}
#endif
