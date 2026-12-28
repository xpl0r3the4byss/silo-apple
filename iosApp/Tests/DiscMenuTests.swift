import Foundation
import XCTest
@testable import Silo

/// The menus of a DVD image: what the disc is asked, where its arrows lead,
/// and how its titles come back to it.
@MainActor
final class DiscMenuTests: XCTestCase {
    private nonisolated static let pixel = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

    private nonisolated static func button(down: Int, auto: Bool = false) -> String {
        #"{"x":10,"y":20,"width":100,"height":30,"up":0,"down":\#(down),"left":0,"right":9,"auto":\#(auto),"selected_image":"\#(pixel)","pressed_image":"\#(pixel)"}"#
    }

    private nonisolated static func menu(state: String, id: String = "1-2-3-4", buttons: [String], hold: Int = -1) throws -> DiscMenu {
        try decode(#"{"state":"\#(state)","clip":{"id":"\#(id)","width":720,"height":480,"aspect_ratio":1.3333,"hold_seconds":\#(hold),"buttons_from":0,"selected":\#(buttons.isEmpty ? 0 : 1),"buttons":[\#(buttons.joined(separator: ","))]}}"#)
    }

    private nonisolated static func decode(_ json: String) throws -> DiscMenu {
        try HTTPClient.makeJSONDecoder().decode(DiscMenu.self, from: Data(json.utf8))
    }

    /// Play goes back to where the viewer was; a scene, even the first, does not.
    func testPlayResumesButAScenePickDoesNot() throws {
        func startsOver(_ fields: String) throws -> Bool {
            let menu = try Self.decode(#"{"state":"s","title":{"file_id":"7","content_id":"movie","# + fields + "}}")
            return try XCTUnwrap(menu.title).startsOver
        }
        XCTAssertFalse(try startsOver(#""start_seconds":0,"resume":true"#))
        XCTAssertTrue(try startsOver(#""start_seconds":0,"resume":false"#))
        XCTAssertTrue(try startsOver(#""start_seconds":0"#))
        XCTAssertFalse(try startsOver(#""start_seconds":40.2,"resume":false"#))
    }

    func testArrowsFollowTheDiscAndStayWithoutATarget() throws {
        let clip = try XCTUnwrap(Self.menu(state: "s", buttons: [Self.button(down: 2), Self.button(down: 0)]).clip)
        XCTAssertEqual(clip.next(from: 1, .down), 2)
        XCTAssertEqual(clip.next(from: 1, .right), 1, "button 9 does not exist")
        XCTAssertEqual(clip.next(from: 2, .down), 2)
        XCTAssertEqual(clip.next(from: 0, .down), 0)
        XCTAssertNotNil(DiscMenu.Button.png(clip.buttons[0].selectedImage))
        XCTAssertNil(DiscMenu.Button.png("https://example.com/a.png"))
    }

    #if os(tvOS)
    @MainActor
    private final class Disc {
        var steps: [DiscMenuStep] = []
        var states: [String?] = []
        var answers: [Result<DiscMenu, Error>] = []

        var service: TVDiscPlayer.Service {
            .init(step: { _, step, state in
                self.steps.append(step)
                self.states.append(state)
                return try self.answers.removeFirst().get()
            }, clip: { _, _ in Data() })
        }
    }

    private func settle(_ until: () -> Bool) async throws {
        for _ in 0..<200 where !until() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(until())
    }

    func testATitleComesBackToTheDisc() async throws {
        let disc = Disc()
        let main = try Self.menu(state: "main", buttons: [Self.button(down: 2), Self.button(down: 0)])
        let title = try Self.decode(#"{"state":"film","title":{"file_id":"7","content_id":"movie","start_seconds":40.2,"subtitle_track_index":-1}}"#)
        disc.answers = [.success(main), .success(title), .success(main), .success(title), .success(main)]
        let player = TVDiscPlayer(fileID: 1, service: disc.service)
        defer { player.eject() }

        player.insert()
        try await settle { player.clip != nil }
        XCTAssertEqual(player.selected, 1)
        player.move(.down)
        XCTAssertEqual(player.selected, 2)
        XCTAssertNil(player.highlight(2), "the last clip's picture is still up")
        player.pictureShown(by: player.video)
        XCTAssertNil(player.highlight(1))
        XCTAssertNotNil(player.highlight(2))
        player.press()
        player.press()
        try await settle { player.playing != nil }
        let first = try XCTUnwrap(player.playing)
        XCTAssertEqual(first.fileID, 7)
        XCTAssertEqual(first.title.subtitleTrackIndex, -1)

        player.titleClosed(first.id, ended: true)
        player.titleClosed(first.id, ended: false)
        try await settle { player.clip != nil }
        player.press()
        try await settle { player.playing != nil }
        player.titleClosed(first.id, ended: true)
        XCTAssertNotNil(player.playing, "a player that has gone cannot close the next one")
        player.titleClosed(try XCTUnwrap(player.playing).id, ended: false)
        try await settle { player.clip != nil }

        XCTAssertEqual(disc.steps, [.start, .press(button: 2), .finished(button: nil), .press(button: 1), .menu])
        XCTAssertEqual(disc.states, [nil, "main", "film", "main", "film"])
    }

    func testSelectSkipsALogoAndAutoButtonsPressThemselves() async throws {
        let disc = Disc()
        disc.answers = [
            .success(try Self.menu(state: "logo", buttons: [], hold: 0)),
            .success(try Self.menu(state: "main", buttons: [Self.button(down: 2), Self.button(down: 0, auto: true)])),
            .success(try Self.decode(#"{"state":"end"}"#)),
        ]
        let player = TVDiscPlayer(fileID: 1, service: disc.service)
        defer { player.eject() }
        player.insert()
        try await settle { player.clip != nil }
        player.press()
        try await settle { player.clip?.buttons.count == 2 }
        player.move(.down)
        try await settle { player.isStopped }
        XCTAssertEqual(disc.steps, [.start, .finished(button: nil), .press(button: 2)])
    }

    func testBackLeadsToTheMenuBefore() async throws {
        let disc = Disc()
        let buttons = [Self.button(down: 2), Self.button(down: 0)]
        func menu(_ name: String, _ id: String) throws -> Result<DiscMenu, Error> {
            .success(try Self.menu(state: name, id: id, buttons: buttons))
        }
        disc.answers = [
            .success(try Self.menu(state: "logo", id: "1-1-1-1", buttons: [], hold: -1)),
            try menu("main", "1-1-1-2"), try menu("scenes", "1-1-1-3"), try menu("more", "1-1-1-4"),
            try menu("scenes2", "1-1-1-3"), try menu("main2", "1-1-1-2"),
            // The disc's own way back must not lead round in circles.
            try menu("scenes3", "1-1-1-3"), try menu("main3", "1-1-1-2"),
        ]
        let player = TVDiscPlayer(fileID: 1, service: disc.service)
        defer { player.eject() }
        func shows(_ id: String) async throws { try await settle { player.clip?.id == id && !player.isPressed } }

        player.insert()
        try await shows("1-1-1-1")
        XCTAssertFalse(player.back(), "nothing comes before the logo")
        player.press()
        try await shows("1-1-1-2")
        XCTAssertFalse(player.back(), "the main menu is the first")
        player.move(.down)
        player.press()
        try await shows("1-1-1-3")
        player.press()
        try await shows("1-1-1-4")
        XCTAssertTrue(player.back())
        try await shows("1-1-1-3")
        XCTAssertTrue(player.back())
        try await shows("1-1-1-2")
        XCTAssertEqual(player.selected, 2, "the button that was pressed there")
        XCTAssertFalse(player.back())
        player.press()
        try await shows("1-1-1-3")
        player.press()
        try await shows("1-1-1-2")
        XCTAssertFalse(player.back())
        XCTAssertEqual(disc.steps, [.start, .finished(button: nil), .press(button: 2), .press(button: 1),
                                    .back(to: "scenes"), .back(to: "main"), .press(button: 2), .press(button: 1)])
    }

    func testAFailedStepIsTriedAgain() async throws {
        let disc = Disc()
        let main = try Self.menu(state: "main", buttons: [Self.button(down: 0)])
        disc.answers = [.success(main), .failure(URLError(.timedOut)), .success(main)]
        let player = TVDiscPlayer(fileID: 1, service: disc.service)
        defer { player.eject() }
        player.insert()
        try await settle { player.clip != nil }
        player.press()
        try await settle { player.error != nil }
        player.retry()
        XCTAssertNil(player.error)
        try await settle { disc.steps.count == 3 && !player.isPressed }
        XCTAssertEqual(disc.steps, [.start, .press(button: 1), .press(button: 1)])
    }
    #endif

    func testDiscSetsReadAsABox() {
        let disc = CatalogDisc(
            number: 2, label: "Theatrical Cut", fileId: 41, durationSeconds: 7394, extraCount: 5, discMenu: true
        )
        XCTAssertEqual(DiscSetLabel.title(disc), "Disc 2: Theatrical Cut")
        XCTAssertTrue(DiscSetLabel.detail(disc).hasSuffix("5 special features"))
        XCTAssertEqual(DiscSetLabel.badge(2), "2 Discs")
        XCTAssertNil(DiscSetLabel.badge(1))
        XCTAssertNil(DiscSetLabel.badge(nil))
    }
}
