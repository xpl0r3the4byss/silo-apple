#if os(tvOS)
import XCTest
@testable import Silo

final class TVLibraryTabsTests: XCTestCase {
    private func library(_ id: Int, _ name: String, _ type: String = "movies", tab: LibraryTab? = nil) -> Library {
        Library(id: id, name: name, type: type, sortOrder: id, posterUrl: nil, tab: tab)
    }

    private var tabbed: [Library] {
        [
            library(2, "Movies", tab: .init(title: "Movies", position: 1, order: 1)),
            library(3, "Family Friendly Movies", tab: .init(title: "Movies", position: 1, order: 0)),
            library(1, "DVDs", tab: .init(title: "DVDs", position: 0, order: 0)),
            library(9, "Loose"),
        ]
    }

    func testTheAdministratorsTabsReplaceTheTabsByType() {
        XCTAssertEqual(
            TVRootDestination.visibleRoots(libraries: tabbed, showAudiobooks: true, liveTVEnabled: true),
            [.home, .libraryTab("DVDs"), .libraryTab("Movies"), .liveTV]
        )
    }

    func testLibrariesFollowTheirPlaceInTheTab() {
        XCTAssertEqual(TVLibraryTabs.libraries(in: "Movies", of: tabbed).map(\.id), [3, 2])
        XCTAssertEqual(TVLibraryTabs.ordered(tabbed).map(\.id), [1, 3, 2, 9])
    }

    func testAChoiceOnThisAppleTVOverridesTheDefaultAndHomeAlwaysStays() {
        let roots = TVRootDestination.visibleRoots(libraries: tabbed, showAudiobooks: true) { root, byDefault in
            switch root {
            case .calendar: true
            case .libraryTab("DVDs"), .home: false
            default: byDefault
            }
        }
        XCTAssertEqual(roots, [.home, .libraryTab("Movies"), .calendar])
    }

    func testChoicesAreKeptPerProfileAndOnlyWhereTheyDiffer() throws {
        let keys = ["tabs.test.\(UUID())", "tabs.test.\(UUID())"]
        defer { keys.forEach { SharedDefaults.shared.removeObject(forKey: $0) } }
        var key = keys[0]
        let store = TVTabPreferences(storageKey: { key })
        store.set(.calendar, shown: true, byDefault: false)
        XCTAssertTrue(TVTabPreferences(storageKey: { key }).shows(.calendar, byDefault: false))
        key = keys[1]
        store.refresh()
        XCTAssertFalse(store.shows(.calendar, byDefault: false))
        key = keys[0]
        store.refresh()
        store.set(.calendar, shown: false, byDefault: false)
        let data = try XCTUnwrap(SharedDefaults.shared.data(forKey: key))
        XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: data), [:])
    }

    func testAServerWithoutTabsStillReadsAndOneWithThemPlacesTheLibrary() throws {
        let old = Data(#"{"id":"4","name":"DVDs","type":"movies","sort_order":1}"#.utf8)
        let new = Data(
            #"{"id":"4","name":"DVDs","type":"movies","sort_order":1,"tab":{"title":"DVDs","position":2,"order":0}}"#.utf8
        )
        let decoder = HTTPClient.makeJSONDecoder(artworkServerURL: nil)
        XCTAssertNil(try Library(v2: decoder.decode(APIv2UserLibrary.self, from: old)).tab)
        XCTAssertEqual(
            try Library(v2: decoder.decode(APIv2UserLibrary.self, from: new)).tab,
            LibraryTab(title: "DVDs", position: 2, order: 0)
        )
    }

    func testHomePutsTheLibrariesSecond() {
        let layout = HomeFeedSlot.layout([], with: [], libraries: tabbed)
        XCTAssertEqual(layout.map(\.id), [TVLibrariesRow.id])
        XCTAssertEqual(layout.first?.firstCardID, "2")
        XCTAssertTrue(HomeFeedSlot.layout([], with: [], libraries: []).isEmpty)
    }
}
#endif
