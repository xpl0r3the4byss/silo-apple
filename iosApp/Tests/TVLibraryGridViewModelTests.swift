#if os(tvOS)
import Foundation
import XCTest
@testable import Silo

/// The Apple TV library grid paints page 1 from the response cache, then
/// fetches it again once, so a title added or removed on the server shows
/// without a relaunch. A list that already holds a live page is left alone.
@MainActor
final class TVLibraryGridViewModelTests: XCTestCase {
    private let stub = APIv2TestStub()
    private var cacheKeys: [String] = []

    override func tearDown() async throws {
        for key in cacheKeys { ResponseCache.shared.remove(key) }
        cacheKeys = []
        try await super.tearDown()
    }

    private func api(session: URLSession? = nil) async throws -> SiloAPI {
        let name = "TVLibraryGridViewModelTests.\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let tokens = TokenStore(keychain: SharedKeychain(service: name, accessGroup: nil),
            defaults: SharedDefaults(suite: suite, standard: suite))
        await tokens.switchActiveServer(serverId: "tv-grid-test")
        await tokens.setServerUrl("https://tv-grid.example")
        await tokens.setProfileId("profile-one")
        let http = HTTPClient(session: session ?? stub.makeSession(), tokenStore: tokens)
        // Its own capability, so sizing the artwork never reaches the shared client.
        let capability = ImageSizeCapability(platformPrefersLargeImages: false) { throw URLError(.unsupportedURL) }
        return SiloAPI(http: http, tokenStore: tokens, imageSizeCapability: capability)
    }

    /// A grid opened over `ids` cached as the library's page 1. Nothing
    /// suspends between the cache write and the model's `init`, so the host
    /// app's own startup cannot clear the entry in between.
    private func cachedGrid(
        _ ids: [String], libraryId: Int, hasMore: Bool, filter: CatalogFilterState = .none, api: SiloAPI
    ) throws -> TVLibraryGridViewModel {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let items = try ids.map {
            try decoder.decode(BrowseItem.self, from: Data(#"{"content_id":"\#($0)","type":"movie","title":"\#($0)"}"#.utf8))
        }
        let key = CacheKey.tvLibrary(libraryId: libraryId, filterKey: filter.cacheKeyFragment)
        cacheKeys.append(key)
        ResponseCache.shared.set(
            CatalogResponse(items: items, total: items.count, totalExact: true, hasMore: hasMore), for: key
        )
        let model = TVLibraryGridViewModel(libraryId: libraryId, libraryType: "movies", initialFilter: filter, api: api)
        XCTAssertEqual(model.items.map(\.contentId), ids, "the cached page shows before any request")
        return model
    }

    private func page(_ ids: [String], nextCursor: String? = nil) -> APIv2TestStub.Reply {
        .json(200, Self.pageBody(ids, nextCursor: nextCursor))
    }

    private nonisolated static func pageBody(_ ids: [String], nextCursor: String? = nil) -> String {
        let items = ids.map { #"{"content_id":"\#($0)","type":"movie","title":"\#($0)"}"# }.joined(separator: ",")
        let page = nextCursor.map { #"{"has_more":true,"next_cursor":"\#($0)"}"# } ?? #"{"has_more":false}"#
        return #"{"items":[\#(items)],"page":\#(page),"total":\#(ids.count),"total_exact":true,"window_cursor":"w"}"#
    }

    func testLetterIndexIgnoresCurrentPrefixAndKeepsLibraryScope() async throws {
        stub.reply(.json(200, #"{"total":1,"letters":[{"letter":"A","count":1,"position":0}],"runs":[{"letter":"A","position":0}]}"#))
        var filter = CatalogFilterState.none
        filter.namePrefix = "Z"
        let model = TVLibraryGridViewModel(
            libraryId: 990_106, libraryType: "mixed", mediaScope: .movie, initialFilter: filter, api: try await api()
        )

        await model.loadLetterIndex()

        let request = try XCTUnwrap(stub.requests.first)
        XCTAssertEqual(request.path, "/api/v2/catalog/letters")
        let body = try XCTUnwrap(request.body)
        let query = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(query["library_id"] as? String, "990106")
        XCTAssertEqual(query["type"] as? String, "movie")
        XCTAssertNil(query["name_prefix"])
        XCTAssertEqual(model.availableLetters, ["A"])
        XCTAssertEqual(model.filter.namePrefix, "Z")
    }

    /// 250 titles: A to 119, L from 120, M from 200.
    private nonisolated static let letters = #"""
    {"total":250,"letters":[{"letter":"A","count":120,"position":0},{"letter":"L","count":80,"position":120},
      {"letter":"M","count":50,"position":200}],
     "runs":[{"letter":"A","position":0},{"letter":"L","position":120},{"letter":"M","position":200}]}
    """#

    /// A server of `total` titles that answers by list position.
    private func listServer(total: Int = 250) -> StubURLProtocol.Handler {
        let handler = StubURLProtocol.Handler()
        handler.route(StubURLProtocol.path("/api/v2/catalog/letters")) { _ in .json(Self.letters) }
        handler.route(StubURLProtocol.any) { request in
            let start = request.query["seek"].flatMap(Int.init) ?? 0
            let limit = request.query["limit"].flatMap(Int.init) ?? 100
            return .json(Self.pageBody((start..<min(total, start + limit)).map { "movie:\($0)" }, nextCursor: "next"))
        }
        return handler
    }

    func testLetterJumpKeepsTheWholeListAroundIt() async throws {
        let server = listServer()
        let model = TVLibraryGridViewModel(
            libraryId: 990_107, libraryType: "mixed", mediaScope: .movie,
            api: try await api(session: server.makeSession())
        )
        await model.loadInitial()
        await model.loadLetterIndex()
        XCTAssertTrue(model.jumpsToLetters)
        guard model.items.count == 250 else { return XCTFail("every title has its place at once") }
        XCTAssertEqual(model.items.count, 250, "every title has its place at once")
        XCTAssertFalse(model.hasMore)
        XCTAssertTrue(model.items[120].isPlaceholder)

        let position = await model.position(forJumpTo: "L")
        XCTAssertEqual(position, 120)
        XCTAssertNil(model.filter.namePrefix, "a jump does not narrow the list")
        XCTAssertEqual(model.items.count, 250)
        XCTAssertEqual(model.items[119].contentId, "movie:119", "the title before the letter")
        XCTAssertEqual(model.items[120].contentId, "movie:120")

        model.setPosterRowVisibility(198..<204, isVisible: true)
        for _ in 0..<200 where model.items[200].isPlaceholder { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.items[200].contentId, "movie:200", "the next letter follows")
        XCTAssertEqual(model.items[0].contentId, "movie:0")

        model.noteFocus(at: 199)
        XCTAssertEqual(model.selectedLetter, "L")
        model.noteFocus(at: 200)
        XCTAssertEqual(model.selectedLetter, "M")
        let missing = await model.position(forJumpTo: "Q")
        XCTAssertNil(missing)
    }

    func testLetterIndexBeforeTheFirstPageStillGivesTheWholeList() async throws {
        let server = listServer()
        let model = TVLibraryGridViewModel(
            libraryId: 990_110, libraryType: "movies", api: try await api(session: server.makeSession())
        )
        await model.loadLetterIndex()
        XCTAssertTrue(model.items.isEmpty, "the skeleton stays until there are titles")
        await model.loadInitial()
        XCTAssertEqual(model.items.count, 250)
        XCTAssertEqual(model.items[0].contentId, "movie:0")

        await model.setSort(.addedAt)
        XCTAssertFalse(model.jumpsToLetters)
        XCTAssertFalse(model.items.contains(where: \.isPlaceholder), "only title order has positions")
    }

    func testOlderServerUsesLiteralLettersAndNeverRequestsLiteralHash() async throws {
        stub.sequence([.json(404, "{}"), page(["movie:eagle"])])
        let model = TVLibraryGridViewModel(libraryId: 990_108, libraryType: "movies", api: try await api())
        await model.loadLetterIndex()
        XCTAssertNil(model.availableLetters)
        await model.filterToPrefix("#")
        XCTAssertEqual(stub.requests.count, 1)
        await model.filterToPrefix("E")
        XCTAssertEqual(stub.requests.last?.query["name_prefix"], "E")
        XCTAssertEqual(model.items.map(\.contentId), ["movie:eagle"])
    }

    func testCachedFirstPageIsRefetchedWhenTheGridOpens() async throws {
        stub.reply(page(["movie:new", "movie:old"]))
        let model = try cachedGrid(["movie:old"], libraryId: 990_101, hasMore: false, api: try await api())

        await model.loadInitial()

        XCTAssertEqual(stub.requestedPaths, ["/api/v2/catalog"])
        XCTAssertNil(stub.requests.first?.query["cursor"], "page 1 is read again")
        XCTAssertEqual(model.items.map(\.contentId), ["movie:new", "movie:old"])
    }

    func testCachedPageStaysUpWhileItIsRefetched() async throws {
        stub.reply(page(["movie:new", "movie:old"]))
        let model = try cachedGrid(["movie:old"], libraryId: 990_104, hasMore: false, api: try await api())
        // A watched or favorite change drops the cached library pages.
        ResponseCache.shared.remove(try XCTUnwrap(cacheKeys.last))
        stub.hold()

        let refresh = Task { await model.loadInitial() }
        try await stub.handler.waitForRequest(where: StubURLProtocol.path("/api/v2/catalog"))

        XCTAssertEqual(model.items.map(\.contentId), ["movie:old"], "the grid is not emptied for the refresh")
        stub.release()
        await refresh.value
        XCTAssertEqual(model.items.map(\.contentId), ["movie:new", "movie:old"])
    }

    func testEmptyRefreshKeepsTheCachedPageUntilItsReasonIsKnown() async throws {
        var filter = CatalogFilterState()
        filter.namePrefix = "Z"
        // The grid asks for a page of 100; the check for whether the library
        // has any titles asks for one, and waits here until the test lets it go.
        let isLibraryCheck: StubURLProtocol.Matcher = { $0.query["limit"] == "1" }
        let libraryCheck = StubURLProtocol.Gate()
        let handler = StubURLProtocol.Handler()
        let otherTitle = Self.pageBody(["movie:other"])
        let noTitles = Self.pageBody([])
        handler.route(isLibraryCheck) { _ in
            await libraryCheck.wait()
            return .json(otherTitle)
        }
        handler.route(StubURLProtocol.any) { _ in .json(noTitles) }
        let model = try cachedGrid(
            ["movie:old"], libraryId: 990_105, hasMore: false, filter: filter,
            api: try await api(session: handler.makeSession())
        )

        let refresh = Task { await model.loadInitial() }
        try await handler.waitForRequest(where: isLibraryCheck)

        XCTAssertEqual(model.items.map(\.contentId), ["movie:old"], "no empty state before its message is settled")
        await libraryCheck.open()
        await refresh.value
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.emptyReason, .noFilterMatches)
    }

    func testLivePagedListIsLeftAloneWhenTheGridReappears() async throws {
        stub.sequence([page(["movie:a"], nextCursor: "cursor-2"), page(["movie:b"])])
        let model = try cachedGrid(["movie:old"], libraryId: 990_102, hasMore: true, api: try await api())
        await model.loadInitial()
        await model.loadMoreIfNeeded()
        XCTAssertEqual(model.items.map(\.contentId), ["movie:a", "movie:b"])

        // Coming back from a title page runs the grid's appear task again.
        await model.loadInitial()

        XCTAssertEqual(stub.requests.count, 2, "no request once a live page has arrived")
        XCTAssertEqual(model.items.map(\.contentId), ["movie:a", "movie:b"])
    }

    func testFailedRefreshKeepsTheCachedPageAndIsTriedAgain() async throws {
        stub.fail()
        let model = try cachedGrid(["movie:old"], libraryId: 990_103, hasMore: false, api: try await api())

        await model.loadInitial()

        XCTAssertEqual(model.items.map(\.contentId), ["movie:old"])
        XCTAssertNil(model.error, "a cached page stays up without an error")

        stub.reply(page(["movie:new", "movie:old"]))
        await model.loadInitial()

        XCTAssertEqual(model.items.map(\.contentId), ["movie:new", "movie:old"])
    }
}
#endif
