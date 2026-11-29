#if os(iOS)
import AVKit
import SwiftUI
import UIKit

// Custom full-screen player for iPhone / iPad.
// Top: title + "S3 • E1 • Serie • 39 minutter", AirPlay, Bilde-i-bilde, lukk.
// Middle: forrige / spill-pause / neste in round buttons.
// Bottom: undertekster + innstillinger, amber timeline with elapsed / remaining time, chevron to close.
// "Hopp over intro" / "Hopp over rulleteksten" as a white capsule above the timeline.

// MARK: - Video surface

final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    var onLayer: (AVPlayerLayer) -> Void

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        onLayer(view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

/// System AirPlay route picker.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Picture in Picture

@MainActor
final class PictureInPictureHolder: NSObject, AVPictureInPictureControllerDelegate {
    private(set) var controller: AVPictureInPictureController?
    var onWillStart: (() -> Void)?
    var onRestore: ((@escaping (Bool) -> Void) -> Void)?
    var onDidStopWithoutRestore: (() -> Void)?
    private var restoring = false

    func attach(_ layer: AVPlayerLayer) {
        guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let pip = AVPictureInPictureController(playerLayer: layer)
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = true
        controller = pip
    }

    var isAvailable: Bool { controller != nil }

    func start() { controller?.startPictureInPicture() }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MainActor.assumeIsolated { onWillStart?() }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            restoring = true
            if let onRestore { onRestore(completionHandler) } else { completionHandler(true) }
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            if !restoring { onDidStopWithoutRestore?() }
            restoring = false
        }
    }
}

// MARK: - Hosting controller

/// Presents `CustomPlayerView` full screen and keeps the playback alive during Picture in Picture.
final class CustomPlayerHostingController: UIHostingController<AnyView> {
    let controller: PlayerController
    let pip = PictureInPictureHolder()
    private var isInPictureInPicture = false

    init(controller: PlayerController) {
        self.controller = controller
        super.init(rootView: AnyView(EmptyView()))
        modalPresentationStyle = .fullScreen
        view.backgroundColor = .black
        rootView = AnyView(
            CustomPlayerView(controller: controller, pip: pip) { [weak self] in self?.close() }
                .environment(controller.model)
        )
        pip.onWillStart = { [weak self] in
            guard let self else { return }
            self.isInPictureInPicture = true
            PlayerPresenter.shared.activeCustomPlayer = self
            self.dismiss(animated: true)
        }
        pip.onRestore = { [weak self] completion in
            guard let self else { return completion(false) }
            if self.presentingViewController == nil, let top = PlayerPresenter.topViewController() {
                top.present(self, animated: true) { completion(true) }
            } else {
                completion(true)
            }
            self.isInPictureInPicture = false
            PlayerPresenter.shared.activeCustomPlayer = nil
        }
        pip.onDidStopWithoutRestore = { [weak self] in
            guard let self else { return }
            self.isInPictureInPicture = false
            if self.presentingViewController == nil { self.controller.stop() }
            PlayerPresenter.shared.activeCustomPlayer = nil
        }
        controller.onRequestDismiss = { [weak self] in self?.close() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    func close() {
        controller.stop()
        if presentingViewController != nil { dismiss(animated: true) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentingViewController == nil && !isInPictureInPicture {
            controller.stop()
        }
    }
}

// MARK: - SwiftUI player

struct CustomPlayerView: View {
    let controller: PlayerController
    let pip: PictureInPictureHolder
    let onClose: () -> Void

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubTime: Double?
    @State private var showOptions = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerSurface(player: controller.player) { layer in pip.attach(layer) }
                .ignoresSafeArea()

            if controller.isExternalPlaybackActive {
                // AirPlay: the TV shows the video (and the HLS subtitles); the phone is the remote.
                ExternalPlaybackView(controller: controller)
                    .transition(.opacity)
            }

            SubtitleOverlayView(controller: controller)

            // Tap anywhere to show / hide the controls.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }
                .ignoresSafeArea()

            if controlsVisible {
                controls
                    .transition(.opacity)
            }

            skipButton
        }
        .background { keyboardShortcuts }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .animation(.easeInOut(duration: 0.22), value: controlsVisible)
        .animation(.easeInOut(duration: 0.3), value: controller.isExternalPlaybackActive)
        .onAppear { scheduleHide() }
        .onChange(of: controller.isExternalPlaybackActive) { _, external in
            if external { showControls(autoHide: false) } else { scheduleHide() }
        }
        .onChange(of: controller.isPaused) { _, paused in
            if paused { showControls(autoHide: false) } else { scheduleHide() }
        }
        .sheet(isPresented: $showOptions, onDismiss: scheduleHide) {
            NavigationStack {
                PlayerOptionsView(controller: controller) { showOptions = false }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .environment(controller.model)
            .tint(Theme.accent)
        }
    }

    // MARK: Controls

    private var controls: some View {
        ZStack {
            // Soft scrims so white controls stay readable on bright video.
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom).frame(height: 160)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).frame(height: 220)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                transport
                Spacer()
                bottomBar
            }
            .padding(.horizontal, sizeClass == .regular ? 40 : 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(controller.headline.isEmpty ? controller.title : controller.headline)
                    .font(.system(size: sizeClass == .regular ? 26 : 20, weight: .bold))
                    .lineLimit(2)
                if let line = controller.detailLine, !line.isEmpty {
                    Text(line)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            Spacer(minLength: 12)
            HStack(spacing: sizeClass == .regular ? 34 : 22) {
                AirPlayButton()
                    .frame(width: 30, height: 30)
                    .accessibilityLabel("AirPlay")
                if CastManager.shared.isSupported {
                    // Chromecast: picking a device hands playback over to the TV at the current position.
                    CastButton()
                        .frame(width: 30, height: 30)
                }
                if AVPictureInPictureController.isPictureInPictureSupported() {
                    iconButton("pip.enter", label: "Bilde-i-bilde") { pip.start() }
                }
                iconButton("xmark", label: "Lukk", action: onClose)
            }
        }
    }

    private var transport: some View {
        HStack(spacing: sizeClass == .regular ? 52 : 36) {
            roundButton("backward.end.fill", size: 58, label: "Til start") {
                controller.seek(to: 0)
                scheduleHide()
            }
            roundButton(controller.isPaused ? "play.fill" : "pause.fill", size: 74, label: controller.isPaused ? "Spill av" : "Pause") {
                controller.togglePlayPause()
            }
            roundButton("forward.end.fill", size: 58, label: "Neste episode") {
                controller.playNextEpisode()
            }
            .disabled(!controller.hasNextEpisode)
            .opacity(controller.hasNextEpisode ? 1 : 0.45)
        }
        .overlay {
            if controller.isLoading { ProgressView().controlSize(.large).tint(.white).offset(y: 70) }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 30) {
                Spacer()
                iconButton("captions.bubble", label: "Undertekster og lyd") { showOptions = true }
                iconButton("gearshape.fill", label: "Innstillinger") { showOptions = true }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                timeline
            }
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 60, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lukk spilleren")
        }
    }

    private var timeline: some View {
        let duration = max(controller.totalDuration, 1)
        let time = scrubTime ?? controller.currentTime
        return HStack(spacing: 18) {
            Text(Format.clock(time))
                .monospacedDigit()
                .frame(minWidth: 56, alignment: .leading)
            PlayerScrubber(value: min(max(time / duration, 0), 1)) { fraction in
                scrubTime = fraction * duration
                hideTask?.cancel()
            } onEnded: { fraction in
                controller.seek(to: fraction * duration)
                scrubTime = nil
                scheduleHide()
            }
            .overlay(alignment: .topLeading) {
                if let scrub = scrubTime, let trickplay = controller.info?.trickplay {
                    GeometryReader { geo in
                        let thumbWidth: CGFloat = sizeClass == .regular ? 240 : 170
                        let x = geo.size.width * min(max(scrub / duration, 0), 1)
                        VStack(spacing: 6) {
                            TrickplayThumbnail(trickplay: trickplay, time: scrub, width: thumbWidth)
                            Text(Format.clock(scrub))
                                .font(.system(size: 15, weight: .semibold))
                                .monospacedDigit()
                        }
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.75)))
                        .fixedSize()
                        .position(x: min(max(x, thumbWidth / 2 + 6), geo.size.width - thumbWidth / 2 - 6),
                                  y: -(thumbWidth * trickplay.height / max(trickplay.width, 1)) / 2 - 30)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            Text("-" + Format.clock(max(0, duration - time)))
                .monospacedDigit()
                .frame(minWidth: 64, alignment: .trailing)
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
    }

    /// White capsule: skip intro / recap, or skip the credits to the next episode.
    @ViewBuilder
    private var skipButton: some View {
        let title: String? = {
            if controller.nextEpisode != nil {
                if let n = controller.nextCountdown { return "Neste episode om \(n)" }
                return "Hopp over rulleteksten"
            }
            if controller.activeSkipSegment != nil { return controller.skipTitle }
            return nil
        }()
        if let title {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        if controller.nextEpisode != nil { controller.playNextEpisode() } else { controller.skipActiveSegment() }
                    } label: {
                        Text(title)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 14)
                            .background(Capsule().fill(Color.white))
                            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityHint("Hopper fremover i episoden")
                }
            }
            .padding(.horizontal, sizeClass == .regular ? 40 : 20)
            .padding(.bottom, controlsVisible ? 150 : 40)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
            .animation(.spring(duration: 0.35), value: controlsVisible)
        }
    }

    // MARK: Hardware keyboard (iPad)

    /// Space = spill/pause, ← / → = 10 s, ⇧← / ⇧→ = 60 s, Esc = lukk, C = undertekster.
    private var keyboardShortcuts: some View {
        ZStack {
            Button("Spill av / pause") {
                controller.togglePlayPause()
                showControls(autoHide: true)
            }
            .keyboardShortcut(.space, modifiers: [])
            Button("Tilbake 10 sekunder") { skip(-10) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Frem 10 sekunder") { skip(10) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Tilbake 1 minutt") { skip(-60) }.keyboardShortcut(.leftArrow, modifiers: .shift)
            Button("Frem 1 minutt") { skip(60) }.keyboardShortcut(.rightArrow, modifiers: .shift)
            Button("Lukk") { onClose() }.keyboardShortcut(.escape, modifiers: [])
            Button("Undertekster") { showOptions = true }.keyboardShortcut("c", modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func skip(_ seconds: Double) {
        let target = min(max(0, controller.currentTime + seconds), max(controller.totalDuration - 1, 0))
        controller.seek(to: target)
        showControls(autoHide: true)
    }

    // MARK: Pieces

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            scheduleHide()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func roundButton(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .skjoldGlass(.clear, in: Circle(), tint: Color.black.opacity(0.45), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }

    // MARK: Auto-hide

    private func toggleControls() {
        if controlsVisible { controlsVisible = false; hideTask?.cancel() } else { showControls(autoHide: true) }
    }

    private func showControls(autoHide: Bool) {
        controlsVisible = true
        if autoHide { scheduleHide() } else { hideTask?.cancel() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, !controller.isPaused, !showOptions, scrubTime == nil, !controller.isExternalPlaybackActive else { return }
            controlsVisible = false
        }
    }
}

/// One trickplay thumbnail cropped out of its sheet.
struct TrickplayThumbnail: View {
    @Environment(AppModel.self) private var model
    let trickplay: Trickplay
    let time: Double
    let width: CGFloat

    @State private var sheet: PlatformImage?
    @State private var loadedPath: String?

    var body: some View {
        let pos = trickplay.position(at: time)
        let path = trickplay.sheetPath(pos.sheet)
        let height = width * CGFloat(trickplay.height / max(trickplay.width, 1))
        ZStack(alignment: .topLeading) {
            Color.black
            if let sheet, loadedPath == path {
                Image(platformImage: sheet)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: width * CGFloat(trickplay.columns), height: height * CGFloat(trickplay.rows))
                    .offset(x: -width * CGFloat(pos.column), y: -height * CGFloat(pos.row))
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: path) {
            guard let url = model.api.url(path) else { return }
            if let image = await ImagePipeline.shared.image(for: url) {
                sheet = image
                loadedPath = path
            }
        }
    }
}

/// Amber progress track with a white knob; drag anywhere to scrub.
struct PlayerScrubber: View {
    let value: Double
    var onChanged: (Double) -> Void
    var onEnded: (Double) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = width * value
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28)).frame(height: dragging ? 8 : 6)
                Capsule().fill(Theme.accent).frame(width: max(0, x), height: dragging ? 8 : 6)
                Circle()
                    .fill(Color.white)
                    .frame(width: dragging ? 30 : 26, height: dragging ? 30 : 26)
                    .shadow(color: .black.opacity(0.3), radius: 4)
                    .offset(x: min(max(x - 13, -2), width - 24))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        onChanged(min(max(g.location.x / width, 0), 1))
                    }
                    .onEnded { g in
                        dragging = false
                        onEnded(min(max(g.location.x / width, 0), 1))
                    }
            )
            .animation(.easeOut(duration: 0.15), value: dragging)
        }
        .frame(height: 34)
        .accessibilityElement()
        .accessibilityLabel("Tidslinje")
        .accessibilityValue("\(Int(value * 100)) prosent")
        .accessibilityAdjustableAction { direction in
            let step = 0.02
            onEnded(min(max(value + (direction == .increment ? step : -step), 0), 1))
        }
    }
}
#endif
