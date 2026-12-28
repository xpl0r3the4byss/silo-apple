#if os(tvOS)
import Foundation
import Observation

/// The administrator's library tabs (`Library.tab`). While any library has one
/// they replace the tabs by library type.
enum TVLibraryTabs {
    /// Tab titles in the administrator's order.
    static func titles(in libraries: [Library]) -> [String] {
        var positions: [String: Int] = [:]
        for tab in libraries.compactMap(\.tab) {
            positions[tab.title] = min(positions[tab.title] ?? .max, tab.position)
        }
        return positions.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key)
    }

    static func libraries(in title: String, of libraries: [Library]) -> [Library] {
        libraries.filter { $0.tab?.title == title }.sorted { place($0) < place($1) }
    }

    /// Every library, in tab order with those outside the tabs last.
    static func ordered(_ libraries: [Library]) -> [Library] {
        libraries.sorted { place($0) < place($1) }
    }

    private static func place(_ library: Library) -> (Int, Int, Int, Int) {
        (library.tab?.position ?? .max, library.tab?.order ?? .max, library.sortOrder ?? .max, library.id)
    }
}

/// Where a tab of several libraries is: on its page of libraries, or in one.
struct TVLibraryTabPlace: Equatable {
    /// The library that is open; nil on the tab's page.
    var libraryID: Int?
    /// The card that takes focus when the page is back.
    var lastLibraryID: Int?
}

/// Which tabs this Apple TV shows, per profile. Only choices that differ from
/// a tab's default are kept, so a new tab from the server shows up by itself.
@Observable
final class TVTabPreferences {
    static let shared = TVTabPreferences()
    static let storagePrefix = "skyline.nav.tabs"

    private var choices: [String: Bool]
    @ObservationIgnored private let defaults: SharedDefaults
    @ObservationIgnored private let storageKey: () -> String?

    init(defaults: SharedDefaults = .shared, storageKey: (() -> String?)? = nil) {
        let storageKey = storageKey ?? {
            AccountScope.current?.adoptedKey(Self.storagePrefix, defaults: .shared)
        }
        self.defaults = defaults
        self.storageKey = storageKey
        choices = Self.read(from: defaults, key: storageKey())
    }

    func shows(_ root: TVRootDestination, byDefault: Bool) -> Bool {
        choices[root.name] ?? byDefault
    }

    func set(_ root: TVRootDestination, shown: Bool, byDefault: Bool) {
        choices[root.name] = shown == byDefault ? nil : shown
        guard let key = storageKey(), let data = try? JSONEncoder().encode(choices) else { return }
        defaults.set(data, forKey: key)
    }

    /// Re-read the active profile's choices.
    func refresh() {
        let stored = Self.read(from: defaults, key: storageKey())
        if stored != choices { choices = stored }
    }

    private static func read(from defaults: SharedDefaults, key: String?) -> [String: Bool] {
        guard let key, let data = defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: Bool].self, from: data)) ?? [:]
    }
}

/// Words for the tabs and the libraries row. Not in the shared translation
/// catalog yet.
enum TVLibraryTabLabel {
    static let libraries = "Libraries" // i18n-ignore: not in the shared catalog yet
    static let allTitles = "All Titles" // i18n-ignore: not in the shared catalog yet
    static func browse(_ library: Library) -> String { "Browse \(library.name)" } // i18n-ignore: not in the shared catalog yet
    static let topTabs = "Top Tabs" // i18n-ignore: not in the shared catalog yet
    static let topTabsCaption = "Choose which tabs this Apple TV shows. The server decides which libraries go in each tab." // i18n-ignore: not in the shared catalog yet
}
#endif
