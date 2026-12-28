#if os(tvOS)
import AVFoundation
import Observation
import OSLog
import UIKit

/// A DVD player for one disc image: plays the clip the server names, holds the
/// highlighted button and says which title plays in the ordinary player.
@MainActor
@Observable
final class TVDiscPlayer {
    struct Playing: Equatable, Identifiable {
        let id = UUID()
        let title: DiscMenu.Title
        let fileID: Int
    }

    struct Service {
        var step: (Int, DiscMenuStep, String?) async throws -> DiscMenu
        var clip: (Int, String) async throws -> Data

        static let live = Service(
            step: { try await SiloAPI.shared.apiV2Client.stepDiscMenu(fileID: $0, $1, state: $2) },
            clip: { try await SiloAPI.shared.apiV2Client.discMenuClip(fileID: $0, clipID: $1) })
    }

    private(set) var clip: DiscMenu.Clip?
    private(set) var playing: Playing?
    private(set) var selected = 0
    private(set) var isPressed = false
    private(set) var buttonsShown = false
    private(set) var error: Error?
    /// The disc stopped, or the viewer left it.
    private(set) var isStopped = false

    /// Each clip has its own, so the last picture stays up until the next is ready.
    private(set) var video = AVPlayer()
    /// The clip's own picture is on screen, not the one before it.
    private(set) var isPictureShown = false

    @ObservationIgnored private let fileID: Int
    @ObservationIgnored private let service: Service
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var state: String?
    @ObservationIgnored private var failedStep: DiscMenuStep = .start
    @ObservationIgnored private var images: [String: UIImage] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var hold: Task<Void, Never>?
    @ObservationIgnored private var clipStarted = ContinuousClock.now
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    private struct Shown {
        let state: String
        let clipID: String
        var selected: Int
    }

    /// The menu on screen, or the last one, and those that led to it.
    @ObservationIgnored private var menu: Shown?
    @ObservationIgnored private var history: [Shown] = []
    /// The step the clip's end will ask for, asked early so it does not stall.
    @ObservationIgnored private var prepared: (step: DiscMenuStep, answer: Task<(DiscMenu, URL?), Error>)?

    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "disc.menu")
    private static let prepareBefore = 2.0
    /// A clip of a single picture that loops is not asked for again and again.
    private static let shortestClip = Duration.seconds(1)
    private static let pressedLook = Duration.milliseconds(150)

    init(fileID: Int, service: Service = .live) {
        self.fileID = fileID
        self.service = service
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("disc-menu-\(UUID().uuidString)")
    }

    func insert() {
        guard work == nil, state == nil, !isStopped else { return }
        run(.start)
    }

    func eject() {
        isStopped = true
        work?.cancel()
        hold?.cancel()
        forgetPrepared()
        dropClip()
        try? FileManager.default.removeItem(at: folder)
    }

    func retry() {
        error = nil
        run(failedStep)
    }

    func move(_ direction: DiscMenu.Clip.Direction) {
        guard let clip, buttonsShown, !isPressed, playing == nil else { return }
        let next = clip.next(from: selected, direction)
        guard next != selected else { return }
        selected = next
        if clip.buttons[next - 1].auto { press() }
    }

    /// Select: presses the button, or skips past a logo or a warning.
    func press() {
        guard let clip, playing == nil, work == nil, !isPressed else {
            Self.logger.notice("press ignored: busy \(self.work != nil), pressed \(self.isPressed)")
            return
        }
        Self.logger.notice("press on button \(self.selected) of \(clip.id)")
        if clip.buttons.isEmpty {
            run(.finished(button: nil))
        } else if buttonsShown, clip.buttons.indices.contains(selected - 1) {
            isPressed = true
            run(.press(button: selected), lasting: Self.pressedLook)
        }
    }

    /// The remote's Back: the menu before this one. False when there is none,
    /// which leaves the disc.
    func back() -> Bool {
        guard playing == nil, error == nil else { return false }
        // From a logo or a transition, the menu it left.
        let showsMenu = clip?.buttons.isEmpty == false
        guard let earlier = showsMenu ? history.last : menu else { return false }
        work?.cancel()
        work = nil
        isPressed = false
        run(.back(to: earlier.state), selecting: earlier.selected)
        return true
    }

    /// The view shows the first picture of `player`.
    func pictureShown(by player: AVPlayer) {
        if player === video { isPictureShown = true }
    }

    /// The title played to its end, or the viewer left it for the menu.
    func titleClosed(_ id: Playing.ID, ended: Bool) {
        guard playing?.id == id else { return }
        playing = nil
        run(ended ? .finished(button: nil) : .menu)
    }

    /// The disc's own highlight for `button`, from 1; nil unless it is lit.
    func highlight(_ button: Int) -> UIImage? {
        guard let clip, isPictureShown, button == selected, clip.buttons.indices.contains(button - 1) else { return nil }
        let source = isPressed ? clip.buttons[button - 1].pressedImage : clip.buttons[button - 1].selectedImage
        if let known = images[source] { return known }
        let image = DiscMenu.Button.png(source).flatMap(UIImage.init(data:))
        images[source] = image
        return image
    }

    // MARK: - The disc

    /// `shortest` keeps the pressed look up; `button` is highlighted in the next menu.
    private func run(_ step: DiscMenuStep, lasting shortest: Duration = .zero, selecting button: Int? = nil) {
        guard work == nil, !isStopped else { return }
        hold?.cancel()
        failedStep = step
        let early = prepared?.step == step ? prepared?.answer : nil
        if early == nil { forgetPrepared() }
        let started = ContinuousClock.now
        work = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let (next, file) = if let answer = try? await early?.value { answer } else { try await self.ask(step) }
                let left = shortest - (ContinuousClock.now - started)
                if left > .zero { try? await Task.sleep(for: left) }
                guard !Task.isCancelled else { return }
                self.work = nil
                self.show(next, file: file, selecting: button)
            } catch {
                guard !Task.isCancelled else { return }
                self.work = nil
                self.isPressed = false
                self.video.pause()
                self.error = error
            }
        }
    }

    private func ask(_ step: DiscMenuStep) async throws -> (DiscMenu, URL?) {
        let next = try await service.step(fileID, step, state)
        let file = if let clip = next.clip { try await load(clip.id) } else { URL?.none }
        return (next, file)
    }

    private func prepare(_ step: DiscMenuStep) {
        guard prepared?.step != step, work == nil, !isStopped else { return }
        forgetPrepared()
        prepared = (step, Task { try await self.ask(step) })
    }

    private func forgetPrepared() {
        prepared?.answer.cancel()
        prepared = nil
    }

    private func remember(_ clip: DiscMenu.Clip, state: String) {
        guard !clip.buttons.isEmpty else { return }
        if let known = history.firstIndex(where: { $0.clipID == clip.id }) {
            history.removeSubrange(known...)
        } else if let menu, menu.clipID != clip.id {
            history.append(menu)
        }
        menu = Shown(state: state, clipID: clip.id, selected: selected)
    }

    private func show(_ next: DiscMenu, file: URL?, selecting button: Int?) {
        forgetPrepared()
        if clip?.buttons.isEmpty == false { menu?.selected = selected }
        state = next.state
        isPressed = false
        if let title = next.title, let id = Int(title.fileId) {
            dropClip()
            playing = Playing(title: title, fileID: id)
        } else if let clip = next.clip, let file {
            play(clip, file: file, selecting: button)
            remember(clip, state: next.state)
        } else {
            isStopped = true
        }
    }

    private func load(_ id: String) async throws -> URL {
        let file = folder.appendingPathComponent(id + ".mp4")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let data = try await service.clip(fileID, id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return file
    }

    // MARK: - The clip

    private func play(_ next: DiscMenu.Clip, file: URL, selecting button: Int?) {
        let loops = next.id == clip?.id && video.currentItem != nil
        if next.id != clip?.id { images = [:] }
        clip = next
        selected = button.flatMap { next.buttons.indices.contains($0 - 1) ? $0 : nil } ?? next.selected
        clipStarted = .now
        buttonsShown = next.buttonsFrom <= 0
        if loops {
            video.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            stopObserving()
            video.pause()
            let item = AVPlayerItem(url: file)
            endObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.clipEnded() }
            }
            isPictureShown = false
            video = AVPlayer(playerItem: item)
            video.actionAtItemEnd = .pause
            video.automaticallyWaitsToMinimizeStalling = false
            video.preventsDisplaySleepDuringVideoPlayback = true
            timeObserver = video.addPeriodicTimeObserver(
                forInterval: CMTime(value: 1, timescale: 10), queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated { self?.clipReached(time.seconds) }
            }
        }
        video.play()
        // Without buttons there is only one way on.
        if next.buttons.isEmpty { prepare(.finished(button: nil)) }
    }

    private func clipReached(_ seconds: Double) {
        guard let clip else { return }
        if !buttonsShown, seconds >= clip.buttonsFrom { buttonsShown = true }
        if clip.holdSeconds >= 0, !clip.buttons.isEmpty, let length = video.currentItem?.duration.seconds,
           length.isFinite, seconds >= length - Self.prepareBefore {
            prepare(.finished(button: selected > 0 ? selected : nil))
        }
    }

    private func clipEnded() {
        guard let clip, playing == nil else { return }
        buttonsShown = true
        guard clip.holdSeconds >= 0 else { return }
        let wait = max(.seconds(clip.holdSeconds), Self.shortestClip - (ContinuousClock.now - clipStarted))
        hold?.cancel()
        hold = Task { [weak self] in
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard let self, !Task.isCancelled else { return }
            self.run(.finished(button: self.selected > 0 ? self.selected : nil))
        }
    }

    private func dropClip() {
        hold?.cancel()
        stopObserving()
        video.pause()
        video.replaceCurrentItem(with: nil)
        clip = nil
        images = [:]
        buttonsShown = false
    }

    private func stopObserving() {
        if let timeObserver { video.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
    }
}
#endif
