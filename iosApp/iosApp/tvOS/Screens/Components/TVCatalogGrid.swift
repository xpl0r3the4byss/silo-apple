#if os(tvOS)
import SwiftUI

/// Flexible poster grid for tvOS. Delegates pagination + prefetch to the
/// caller via callbacks so the same view works against any paged catalog
/// source (library browse, collection detail, filter result).
///
/// - Pagination: `onNearEnd(index)` fires when a cell in the last
///   `prefetchRowsRemaining` rows appears.
/// - Prefetch: row visibility reports let the caller cancel stale work and
///   warm a bounded nearby window. The grid does not touch the image cache.
/// - Columns: caller picks `columnCount` (default 6). Drop to 5 when a
///   side-rail (alphabet jumper etc.) eats horizontal space, or the
///   fixed `posterCardWidth` cards start overlapping each other. Under
///   `tvCatalogGridWidthFitting()` it also shows no more columns than fit.
struct TVCatalogGrid: View {
    @Environment(\.locale) private var locale
    @Environment(\.tvCatalogGridAvailableWidth) private var availableWidth
    let items: [BrowseItem]
    let isLoading: Bool
    let hasMore: Bool
    let onItemTap: (BrowseItem) -> Void
    let onNearEnd: (Int) -> Void
    var columnCount: Int = 6
    /// Per-card width. Defaults to the theme poster size; shrink when a
    /// side-rail squeezes the usable width and the default cards would
    /// overflow their grid cells.
    var cardWidth: CGFloat = SiloTheme.posterCardWidth
    /// Optional uniform card aspect for mixed grids (e.g. Watchlist/Favorites)
    /// so every card in a row shares the same height. Nil infers per item.
    var aspectOverride: MediaCardAspect? = nil
    var prefersDefaultFocusOnFirstItem: Bool = false
    var focusRequest: Int = 0
    /// Brings focus back to the card it was last on.
    var returnRequest: Int = 0
    var onRowVisibilityChange: ((Range<Int>, Bool) -> Void)? = nil
    var onUserStateChanged: ((BrowseItem, MediaItemUserState) -> Void)? = nil
    /// The grid has a place for every title in the list, some still loading.
    /// Cards belong to their position, so focus stays put as titles arrive.
    var isPositional = false
    /// Moves focus to a position, already scrolled into view by the caller.
    var positionFocus: TVGridPositionFocus? = nil
    var onPositionFocused: ((Int) -> Void)? = nil

    @Namespace private var gridFocusNamespace
    @FocusState private var focusedItemId: String?
    @State private var lastFocusedItemId: String?
    @State private var lastAppliedFocusRequest = 0
    @State private var lastPositionFocus: TVGridPositionFocus?
    @Environment(\.browseLibraryId) private var playbackLibraryId
    @Environment(\.allowsDirectPlayback) private var allowsDirectPlayback
    @Environment(AppRouter.self) private var router

    private let cardInputs = TVFocusInputs()

    /// Values `card(for:at:columnCount:)` reads that can change without a
    /// new grid from the parent.
    private struct CardContext: Equatable {
        let columnCount: Int
        let locale: Locale
        let playbackLibraryId: Int?
        let allowsDirectPlayback: Bool
    }

    private let columnSpacing: CGFloat = 40
    private let rowSpacing: CGFloat = 60

    private var resolvedColumnCount: Int {
        Self.columnCount(columnCount, cardWidth: cardWidth, availableWidth: availableWidth)
    }

    /// How many posters a row holds, for a caller that scrolls to a position.
    static func columnCount(
        _ columnCount: Int = 6, cardWidth: CGFloat = SiloTheme.posterCardWidth, availableWidth: CGFloat? = nil
    ) -> Int {
        let posterSize = UICustomizationPreferences.shared.cardPresentation.posterSize
        let count = AdaptiveColumns.tvPosterCount(standardCount: columnCount, posterSize: posterSize)
        guard let fit = AdaptiveColumns.widthFittedPosters(
                  containerWidth: availableWidth ?? (1920 - 2 * SiloTheme.safePadding),
                  minimumCardWidth: cardWidth * posterSize.scale,
                  spacing: 40,
                  minimumColumns: 1
              ) else { return count }
        return min(count, fit.columnCount)
    }

    var body: some View {
        let count = resolvedColumnCount
        TVCatalogGridRows(
            items: items,
            columnCount: count,
            columnSpacing: columnSpacing,
            rowSpacing: rowSpacing,
            isPositional: isPositional,
            onRowVisibilityChange: onRowVisibilityChange
        ) { index, item in
            TVFocusContent(
                inputs: cardInputs,
                context: CardContext(
                    columnCount: count,
                    locale: locale,
                    playbackLibraryId: playbackLibraryId,
                    allowsDirectPlayback: allowsDirectPlayback
                ),
                isFocused: focusedItemId == focusKey(item, at: index)
            ) {
                card(for: item, at: index, columnCount: count)
            }
            .equatable()
        }
        .focusScope(gridFocusNamespace)
        .focusSection()
        .onAppear { applyFocusRequest(focusRequest) }
        .onChange(of: focusRequest) { _, request in applyFocusRequest(request) }
        .onChange(of: focusedItemId) { _, id in lastFocusedItemId = id ?? lastFocusedItemId }
        .onChange(of: returnRequest) { _, _ in returnFocus() }
        // Only the first item matters: a pending request lands once it exists.
        .onChange(of: items.first?.contentId) { _, _ in applyFocusRequest(focusRequest) }
        .task(id: positionFocus) { await applyPositionFocus() }
        .onChange(of: focusedItemId) { _, key in
            guard isPositional, let key, let position = Int(key.dropFirst(Self.positionKey.count)) else { return }
            onPositionFocused?(position)
        }

        if isLoading {
            HStack {
                Spacer()
                ProgressView()
                    .tint(.siloOnSurface)
                    .padding()
                Spacer()
            }
        }
    }

    private func card(for item: BrowseItem, at index: Int, columnCount: Int) -> some View {
        let boxSet = item.isBoxSet ? item.boxSet : nil
        return TVMediaCard(
            title: EpisodeCardCaption.cardTitle(for: item),
            posterUrl: item.posterUrl ?? boxSet?.posterUrl ?? "",
            posterThumbhash: item.posterThumbhash ?? boxSet?.posterThumbhash,
            episodeWatchState: item.isEpisodeItem ? EpisodeWatchState(browseItem: item) : nil,
            imageIsEpisodeStill: item.posterIsEpisodeStill,
            mediaType: boxSet == nil ? item.type : "movie",
            year: item.year,
            subtitle: boxSet?.cardCaption(locale: locale)
                ?? EpisodeCardCaption.line(for: item, locale: locale)
                ?? CardYears.caption(for: item, locale: locale),
            userState: boxSet == nil ? item.userState : nil,
            overlayData: boxSet == nil ? OverlayData.from(item) : nil,
            action: { open(item) },
            playAction: playAction(for: item),
            cardWidth: cardWidth,
            aspect: aspectOverride ?? (item.isAudiobook ? .square : .poster),
            prefersDefaultFocus: prefersDefaultFocusOnFirstItem && index == 0,
            defaultFocusNamespace: gridFocusNamespace,
            focusBinding: $focusedItemId,
            focusContentId: focusKey(item, at: index),
            contentId: boxSet == nil && !item.isPlaceholder ? item.contentId : nil,
            boxSet: boxSet,
            onUserStateChanged: onUserStateChanged.map { update in { update(item, $0) } }
        )
        .onAppear {
            // Eight rows of lead time still catch fast scrolls that skip cells.
            if hasMore, index >= items.count - 8 * columnCount { onNearEnd(index) }
        }
    }

    private func open(_ item: BrowseItem) {
        if item.isPlaceholder { return }
        if item.isBoxSet {
            if let boxSet = item.boxSet, let route = Route.boxSet(boxSet) { router.navigate(to: route) }
            return
        }
        onItemTap(item)
    }

    private func playAction(for item: BrowseItem) -> (() -> Void)? {
        guard allowsDirectPlayback, !item.isPlaceholder, SiloMediaType.isDirectlyPlayable(item.type) else { return nil }
        return {
            router.presentPlayer(
                contentId: item.contentId,
                libraryId: playbackLibraryId,
                posterURL: item.posterUrl,
                backdropURL: item.backdropUrl
            )
        }
    }

    /// Goes to the first card when the last one is no longer listed.
    private func returnFocus() {
        guard let first = items.first else { return }
        let last = lastFocusedItemId.flatMap { key in
            items.indices.contains { focusKey(items[$0], at: $0) == key } ? key : nil
        }
        focusedItemId = last ?? focusKey(first, at: 0)
    }

    private func applyFocusRequest(_ request: Int) {
        guard request > 0, request != lastAppliedFocusRequest else { return }
        guard let first = items.first else { return }
        lastAppliedFocusRequest = request
        focusedItemId = focusKey(first, at: 0)
    }

    private static let positionKey = "position:"

    private func focusKey(_ item: BrowseItem, at index: Int) -> String {
        isPositional ? "\(Self.positionKey)\(index)" : item.contentId
    }

    /// The row was just scrolled to and may not be built yet.
    private func applyPositionFocus() async {
        // The task runs again when the grid is back from a title's page.
        guard let positionFocus, positionFocus != lastPositionFocus,
              isPositional, items.indices.contains(positionFocus.position) else { return }
        lastPositionFocus = positionFocus
        let key = focusKey(items[positionFocus.position], at: positionFocus.position)
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, focusedItemId != key else { return }
            focusedItemId = key
        }
    }
}

/// A request to focus a grid position. Each one is new, also for the same place.
struct TVGridPositionFocus: Equatable {
    let position: Int
    private let request = UUID()

    init(position: Int) { self.position = position }
}

extension BrowseItem {
    private static let placeholderPrefix = "placeholder:"

    /// Holds the place of a title that has not been read yet.
    static func placeholder(at position: Int, type: String) -> BrowseItem {
        BrowseItem(
            contentId: "\(placeholderPrefix)\(position)", type: type, title: " ", year: nil, genres: nil,
            contentRating: nil, advisoryAge: nil, advisorySource: nil, status: nil, ratingImdb: nil,
            ratingTmdb: nil, ratingRtCritic: nil, ratingRtAudience: nil, runtime: nil, originalLanguage: nil,
            studios: nil, networks: nil, showStatus: nil, overview: nil, posterThumbhash: nil,
            backdropThumbhash: nil, addedAt: nil, releaseDate: nil, lastAirDate: nil, userState: nil,
            overlaySummary: nil
        )
    }

    var isPlaceholder: Bool { contentId.hasPrefix(Self.placeholderPrefix) }
}

/// Full-width row focus sections let a down swipe land in a ragged row.
struct TVCatalogGridRows<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let columnCount: Int
    let columnSpacing: CGFloat
    let rowSpacing: CGFloat
    /// Cards keep their identity by position instead of by item.
    var isPositional = false
    var onRowVisibilityChange: ((Range<Int>, Bool) -> Void)? = nil
    @ViewBuilder let card: (Int, Item) -> Card

    var body: some View {
        // Build the entry row eagerly so focus can reach it from an earlier
        // section, even when it starts just below the scroll view's edge.
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: rowSpacing) {
                row(start: 0)
                if items.count > columnCount {
                    LazyVStack(alignment: .leading, spacing: rowSpacing) {
                        ForEach(Array(stride(from: columnCount, to: items.count, by: columnCount)), id: \.self) { start in
                            row(start: start)
                        }
                    }
                }
            }
        }
    }

    private func row(start: Int) -> some View {
        let end = min(start + columnCount, items.count)
        return HStack(alignment: .top, spacing: columnSpacing) {
            if isPositional {
                // Not a bare Int: that names a row (`scrollTo`).
                ForEach(Array(items[start..<end].enumerated()), id: \.offset.description) { offset, item in
                    card(start + offset, item)
                        .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(Array(items[start..<end].enumerated()), id: \.element.id) { offset, item in
                    card(start + offset, item)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<(columnCount - (end - start)), id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity).frame(height: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .focusSection()
        .onScrollVisibilityChange(threshold: 0.01) { isVisible in
            onRowVisibilityChange?(start..<end, isVisible)
        }
    }
}

/// A focused row can become the first row or stop being it. Keep the
/// modifier in place so that change doesn't rebuild the focused card.
/// A nil action leaves movement entirely to the native focus engine.
struct TVCatalogFirstRowBoundary: ViewModifier {
    let onMoveUp: (() -> Void)?

    func body(content: Content) -> some View {
        content.onMoveCommand(perform: move)
    }

    private var move: ((MoveCommandDirection) -> Void)? {
        guard let onMoveUp else { return nil }
        return { direction in
            if direction == .up { onMoveUp() }
        }
    }
}

extension EnvironmentValues {
    /// Set by `tvCatalogGridWidthFitting()`. Nil fits columns to the full
    /// 1920pt tvOS canvas minus horizontal safe-area padding.
    @Entry var tvCatalogGridAvailableWidth: CGFloat? = nil
}

extension View {
    /// Fits a tvOS search page's result grids to the width the system gives
    /// the page. Beside the Grid keyboard that is about 1030pt. Six poster
    /// columns don't fit there; their rows widen the scroll view, which is
    /// then centered under the keyboard with its last column off-screen.
    ///
    /// The width comes from a `GeometryReader` because that is the proposal,
    /// which doesn't grow with the content as the scroll view does. Columns
    /// fit that width, so a full row can still reach into the page's
    /// horizontal padding, as six columns always have. The fixed frame keeps
    /// the page centered when it does; a reader alone would pin it leading.
    func tvCatalogGridWidthFitting() -> some View {
        GeometryReader { proxy in
            self
                .environment(\.tvCatalogGridAvailableWidth, proxy.size.width)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}
#endif
