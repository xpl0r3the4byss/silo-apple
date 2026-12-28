import Foundation

/// What a DVD image shows next: a clip, a title or, when the disc stopped,
/// neither. The server runs the disc's own programs and keeps nothing between
/// steps, so `state` goes back with the next one.
struct DiscMenu: Decodable, Equatable {
    let state: String
    let clip: Clip?
    let title: Title?

    /// A menu or a logo.
    struct Clip: Decodable, Equatable {
        let id: String
        /// The picture the buttons are placed on. Its pixels are not square.
        let width: Int
        let height: Int
        let aspectRatio: Double
        /// How long the last picture stays; negative until a button is pressed.
        let holdSeconds: Int
        let buttonsFrom: Double
        /// From 1; 0 without buttons.
        let selected: Int
        let buttons: [Button]

        enum Direction { case up, down, left, right }

        /// The button an arrow leads to: the one the disc names, or none.
        func next(from selected: Int, _ direction: Direction) -> Int {
            guard buttons.indices.contains(selected - 1) else { return selected }
            let button = buttons[selected - 1]
            let target = switch direction {
            case .up: button.up
            case .down: button.down
            case .left: button.left
            case .right: button.right
            }
            return buttons.indices.contains(target - 1) ? target : selected
        }
    }

    struct Button: Decodable, Equatable {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
        let up: Int
        let down: Int
        let left: Int
        let right: Int
        /// Pressed as soon as it is highlighted.
        let auto: Bool
        /// PNG data URLs of the disc's own highlight.
        let selectedImage: String
        let pressedImage: String

        static func png(_ dataURL: String) -> Data? {
            let prefix = "data:image/png;base64,"
            guard dataURL.hasPrefix(prefix) else { return nil }
            return Data(base64Encoded: String(dataURL.dropFirst(prefix.count)))
        }
    }

    /// A title of the disc, played in the ordinary player.
    struct Title: Decodable, Equatable {
        let fileId: String
        let contentId: String
        let startSeconds: Double
        /// Play from where the viewer left the title: they did not pick a scene.
        var resume: Bool?
        let audioTrackIndex: Int?
        /// -1 for off.
        let subtitleTrackIndex: Int?

        /// From the first frame, even when the viewer left the title partway.
        var startsOver: Bool { startSeconds <= 0 && resume != true }
    }
}

enum DiscMenuStep: Equatable {
    case start
    /// The clip or title played to its end.
    case finished(button: Int?)
    case press(button: Int)
    /// The remote's menu key while a title plays.
    case menu
    /// Return to a menu shown before, named by the state it came with.
    case back(to: String)
}

extension APIv2Client {
    /// `POST /api/v2/playback/disc-menu`, answered with 200.
    func stepDiscMenu(fileID: Int, _ step: DiscMenuStep, state: String?) async throws -> DiscMenu {
        struct Body: Encodable {
            let fileId: String
            let action: String
            let state: String?
            let button: Int?
            var backTo: String?
        }
        let (action, button): (String, Int?) = switch step {
        case .start: ("start", nil)
        case .finished(let button): ("finished", button)
        case .press(let button): ("press", button)
        case .menu: ("menu", nil)
        case .back: ("back", nil)
        }
        var request = Body(fileId: String(fileID), action: action, state: state, button: button)
        if case .back(let earlier) = step { request.backTo = earlier }
        let body = try Self.snakeCaseEncoder.encode(request)
        let raw = try await playbackRequest(method: "POST", suffix: "/disc-menu", body: body, auth: discMenuOwner())
        guard raw.statusCode == 200 else { throw APIv2Error.httpStatus(raw.statusCode) }
        return try HTTPClient.makeJSONDecoder().decode(DiscMenu.self, from: raw.data)
    }

    /// `GET /api/v2/playback/disc-menu/{file_id}/clips/{clip_id}`: an MP4 file.
    func discMenuClip(fileID: Int, clipID: String) async throws -> Data {
        guard clipID.wholeMatch(of: /[0-9]+(-[0-9]+){3}/) != nil else { throw PlaybackSequencedError.invalidResponse }
        let raw = try await playbackRequest(method: "GET", suffix: "/disc-menu/\(fileID)/clips/\(clipID)",
            auth: discMenuOwner(), timeout: .extended)
        guard raw.statusCode == 200 else { throw APIv2Error.httpStatus(raw.statusCode) }
        return raw.data
    }

    private func discMenuOwner() async throws -> CapturedOrdinaryRequestAuth {
        guard let auth = await tokenStore.captureOrdinaryRequestAuth() else { throw HTTPError.requestIdentityChanged }
        return auth
    }
}
