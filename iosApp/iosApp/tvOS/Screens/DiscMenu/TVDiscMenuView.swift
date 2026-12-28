#if os(tvOS)
import AVFoundation
import SwiftUI

/// The menus of a DVD image as a DVD player shows them: the disc's video with
/// its own highlights, driven by the remote. The disc's titles play in the
/// ordinary player, inside this same cover, and come back here.
struct TVDiscMenuView: View {
    let onClose: () -> Void

    @State private var disc: TVDiscPlayer
    @FocusState private var isFocused: Bool

    init(fileID: Int, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _disc = State(initialValue: TVDiscPlayer(fileID: fileID))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let playing = disc.playing {
                player(playing)
            } else if let error = disc.error {
                ErrorView(state: ErrorState(error), onRetry: { disc.retry() }, onGoBack: onClose)
                    .onExitCommand(perform: onClose)
            } else {
                screen
            }
        }
        .onAppear { disc.insert() }
        .onDisappear { disc.eject() }
        .onChange(of: disc.isStopped) { _, stopped in
            if stopped { onClose() }
        }
    }

    private func player(_ playing: TVDiscPlayer.Playing) -> some View {
        let title = playing.title
        return PlayerView(
            contentId: title.contentId,
            preferredFileId: playing.fileID,
            pinsVersion: true,
            preferredAudioTrackIndex: title.audioTrackIndex,
            preferredSubtitleTrackIndex: title.subtitleTrackIndex,
            startFromBeginning: title.startsOver,
            resumePositionOverride: title.startSeconds > 0 ? title.startSeconds : nil,
            onPlaybackEnded: { disc.titleClosed(playing.id, ended: true) },
            onDismissRequested: { disc.titleClosed(playing.id, ended: false) }
        )
        .id(playing.id)
    }

    /// One control, not one per button: the disc decides where each arrow
    /// leads, which need not be the nearest button.
    private var screen: some View {
        ZStack {
            if let clip = disc.clip {
                TVDiscVideo(player: disc.video, onPicture: disc.pictureShown(by:))
                    .overlay { highlight(clip) }
                    .aspectRatio(clip.aspectRatio, contentMode: .fit)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .focusable(true, interactions: .activate)
        .focused($isFocused)
        .focusEffectDisabled()
        .defaultFocus($isFocused, true)
        .onAppear { isFocused = true }
        .onMoveCommand { direction in
            switch direction {
            case .up: disc.move(.up)
            case .down: disc.move(.down)
            case .left: disc.move(.left)
            case .right: disc.move(.right)
            @unknown default: break
            }
        }
        // Not a tap gesture: a finger that moves on the clickpad cancels a tap.
        .background { TVSelectPressView { disc.press() } }
        .accessibilityAction { disc.press() }
        .onPlayPauseCommand { disc.press() }
        .onExitCommand { if !disc.back() { onClose() } }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("discMenu")
        .accessibilityLabel(DiscMenuLabel.text)
        .accessibilityValue(disc.buttonsShown && disc.selected > 0 ? String(disc.selected) : "")
        .accessibilityAddTraits(.isButton)
        // The picture and its arrows are the disc's, whatever the language.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func highlight(_ clip: DiscMenu.Clip) -> some View {
        GeometryReader { proxy in
            if disc.buttonsShown, clip.buttons.indices.contains(disc.selected - 1),
               let image = disc.highlight(disc.selected) {
                let button = clip.buttons[disc.selected - 1]
                let scale = CGSize(width: proxy.size.width / CGFloat(max(clip.width, 1)),
                                   height: proxy.size.height / CGFloat(max(clip.height, 1)))
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: CGFloat(button.width) * scale.width, height: CGFloat(button.height) * scale.height)
                    .offset(x: CGFloat(button.x) * scale.width, y: CGFloat(button.y) * scale.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum DiscMenuLabel {
    /// Not in the shared translation catalog yet.
    static let text = "Disc Menu" // i18n-ignore: not in the shared catalog yet
}

/// Reports the click itself, as it goes down.
private struct TVSelectPressView: UIViewRepresentable {
    let onPress: () -> Void

    final class Surface: UIView, UIGestureRecognizerDelegate {
        var onPress: () -> Void = {}
        private lazy var recognizer: UILongPressGestureRecognizer = {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
            press.minimumPressDuration = 0
            press.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            press.allowedTouchTypes = []
            press.delegate = self
            return press
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }

        @objc private func pressed(_ recognizer: UIGestureRecognizer) {
            if recognizer.state == .began { onPress() }
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
            true
        }
    }

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) { view.onPress = onPress }
}

/// Fills its frame, which has the disc's shape: the picture's pixels are not
/// square. The last picture of one player stays until the next has one.
private struct TVDiscVideo: UIViewRepresentable {
    let player: AVPlayer
    let onPicture: (AVPlayer) -> Void

    final class Surface: UIView {
        private var layers: [AVPlayerLayer] = []
        private var ready: NSKeyValueObservation?

        func show(_ player: AVPlayer, onPicture: @escaping (AVPlayer) -> Void) {
            guard layers.last?.player !== player else { return }
            let next = AVPlayerLayer(player: player)
            next.videoGravity = .resize
            next.frame = bounds
            layer.addSublayer(next)
            layers.append(next)
            ready = next.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] shown, _ in
                guard shown.isReadyForDisplay else { return }
                DispatchQueue.main.async {
                    self?.keepOnly(next)
                    onPicture(player)
                }
            }
        }

        private func keepOnly(_ shown: AVPlayerLayer) {
            guard layers.last === shown else { return }
            for old in layers.dropLast() {
                old.removeFromSuperlayer()
                old.player = nil
            }
            layers = [shown]
        }

        func clear() {
            ready = nil
            for old in layers { old.player = nil }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for old in layers { old.frame = bounds }
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) { view.show(player, onPicture: onPicture) }

    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.clear() }
}
#endif
