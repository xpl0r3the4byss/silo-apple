#if os(tvOS)
import SwiftUI

/// What a tab's page shows behind its rows until a card is highlighted: the
/// tab's name over a background of its own. Without it the page previews its
/// first card, and two tabs that start with the same title look the same.
struct TVTabSplash: Equatable {
    let title: String
    /// Nil shows the Silo mark.
    let symbol: String?
    /// Picks the color, so tabs beside each other differ.
    let position: Int

    static var home: TVTabSplash { TVTabSplash(title: AppLanguage.string(.topBarHome), symbol: nil, position: 0) }

    /// `library` under its tab's name when it is the tab's only library.
    init(library: Library, isWholeTab: Bool) {
        title = isWholeTab ? library.tab?.title ?? library.name : library.name
        symbol = library.navigationIcon
        position = (library.tab?.position ?? library.id) + 1
    }

    /// The page of a tab with several libraries.
    init(tab title: String, libraries: [Library]) {
        self.title = title
        symbol = "square.stack.3d.up"
        position = (libraries.first?.tab?.position ?? 0) + 1
    }

    private init(title: String, symbol: String?, position: Int) {
        self.title = title
        self.symbol = symbol
        self.position = position
    }

    /// Deep enough for white text and for the cards on top.
    private static let colors: [Color] = [
        Color(red: 0.20, green: 0.22, blue: 0.52),
        Color(red: 0.10, green: 0.33, blue: 0.52),
        Color(red: 0.38, green: 0.18, blue: 0.48),
        Color(red: 0.08, green: 0.38, blue: 0.34),
        Color(red: 0.50, green: 0.27, blue: 0.12),
        Color(red: 0.48, green: 0.14, blue: 0.27),
    ]

    var color: Color { Self.colors[position % Self.colors.count] }
}

struct TVTabSplashBackground: View {
    let splash: TVTabSplash

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.siloBackground
            LinearGradient(
                stops: [
                    .init(color: splash.color, location: 0),
                    .init(color: splash.color.opacity(0.45), location: 0.45),
                    .init(color: splash.color.opacity(0.12), location: 1),
                ],
                startPoint: .topTrailing, endPoint: .bottomLeading
            )
            symbol
                .frame(width: 560, height: 480, alignment: .trailing)
                .padding(.top, 130)
                .padding(.trailing, 110)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var symbol: some View {
        if let name = splash.symbol {
            Image(systemName: name)
                .resizable()
                .scaledToFit()
                .fontWeight(.light)
                .foregroundStyle(.white.opacity(0.13))
        } else {
            Image("SiloMark")
                .resizable()
                .scaledToFit()
                .opacity(0.35)
        }
    }
}

/// The name, where the page puts the title of a highlighted card.
struct TVTabSplashTitle: View {
    let splash: TVTabSplash

    var body: some View {
        Text(verbatim: splash.title)
            .font(.system(size: SiloTheme.Skyline.marqueeTitleSizeHome, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.horizontal, SiloTheme.Skyline.safeAreaX)
            .padding(.bottom, SiloTheme.Skyline.marqueeBottomInsetHome)
            .ignoresSafeArea(edges: [.top, .horizontal])
            .allowsHitTesting(false)
    }
}
#endif
