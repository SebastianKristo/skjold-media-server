#if os(iOS)
import AVKit
import SwiftUI
import UIKit

// Custom full-screen player for iPhone / iPad.
// Top: ⌄ (minimer: lukker vinduet uten å stoppe, MiniPlayer.swift), title + "S3 • E1 • Serie • 39 minutter", AirPlay,
// Bilde-i-bilde, lukk (✕ stopper).
// Middle: forrige / spill-pause / neste in round buttons.
// Bottom: undertekster + innstillinger, amber timeline with elapsed / remaining time, ⌄ to minimize (sveip ned på
// videoen gjør det samme).
// "Hopp over intro" / "Hopp over rulleteksten" as a white capsule above the timeline.
// «Spillekø» (bare episoder): sveip opp eller trykk «Spillekø» → rad med episodekort nederst (PlayQueuePanel.swift);
// sveip ned, trykk på videoen eller pila skjuler den. Mens den er åpen skjules kontrollene ikke automatisk.
// «Neste episode» (som Plex): det lille kortet kommer når rulleteksten starter («Spill av» / «Lukk», ingen nedtelling),
// og de siste ~10 sekundene tar helsiden «Etter avspilling» over med nedtellingen (PostPlayView.swift). Statuslinjen
// synes mens den er åpen; sveip ned lukker siden, ✕ lukker spilleren.

// MARK: - Video surface

/// Ikke `final`: minispillerens lille bilde bygger på den (MiniPlayer.swift).
class PlayerLayerUIView: UIView {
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

    /// Minispilleren: bilde-i-bilde følger det laget som vises nå (ikke mens bilde-i-bilde pågår).
    func reattach(_ layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if let controller {
            if controller.playerLayer === layer || controller.isPictureInPictureActive { return }
            controller.delegate = nil
            self.controller = nil
        }
        attach(layer)
    }

    var isAvailable: Bool { controller != nil }
    /// Bilde-i-bilde kan starte nå (ikke under AirPlay, før videoen er klar osv.).
    var isPossible: Bool { controller?.isPictureInPicturePossible == true }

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
    /// Spillervinduet er lukket uten å stoppe – minispilleren i appen viser avspillingen (MiniPlayer.swift).
    private(set) var isMinimized = false
    /// Helsiden etter avspilling er åpen – da synes statuslinjen (som hos Plex).
    private var showsStatusBar = false

    init(controller: PlayerController) {
        self.controller = controller
        super.init(rootView: AnyView(EmptyView()))
        modalPresentationStyle = .fullScreen
        view.backgroundColor = .black
        controller.usesPostPlay = true
        rootView = AnyView(
            CustomPlayerView(controller: controller, pip: pip,
                             onClose: { [weak self] in self?.close() },
                             onMinimize: { [weak self] in self?.minimize() })
                .environment(controller.model)
        )
        pip.onWillStart = { [weak self] in
            guard let self else { return }
            self.isInPictureInPicture = true
            self.controller.postPlaySuspended = true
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
            self.controller.postPlaySuspended = false
            PlayerPresenter.shared.activeCustomPlayer = nil
        }
        pip.onDidStopWithoutRestore = { [weak self] in
            guard let self else { return }
            self.isInPictureInPicture = false
            guard !self.isMinimized else { return }
            self.controller.postPlaySuspended = false
            if self.presentingViewController == nil { self.controller.stop() }
            PlayerPresenter.shared.activeCustomPlayer = nil
        }
        controller.onRequestDismiss = { [weak self] in self?.close() }
        controller.onPostPlayChange = { [weak self] open in
            guard let self else { return }
            self.showsStatusBar = open
            UIView.animate(withDuration: 0.3) { self.setNeedsStatusBarAppearanceUpdate() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Piltastene (iPad med tastatur)

    /// ← / → = 10 s, ⇧← / ⇧→ = 1 minutt. Som UIKeyCommand med `wantsPriorityOverSystemBehavior`, ellers tar iPadOS
    /// piltastene til fokus og tastaturnavigasjon før spilleren får dem. SwiftUI-snarveiene (mellomrom, Esc, C, Q)
    /// kommer fra `super.keyCommands` og beholdes.
    override var keyCommands: [UIKeyCommand]? {
        let arrows: [(String, UIKeyModifierFlags, String)] = [
            (UIKeyCommand.inputLeftArrow, [], "Tilbake 10 sekunder"),
            (UIKeyCommand.inputRightArrow, [], "Frem 10 sekunder"),
            (UIKeyCommand.inputLeftArrow, .shift, "Tilbake 1 minutt"),
            (UIKeyCommand.inputRightArrow, .shift, "Frem 1 minutt"),
        ]
        let mine = arrows.map { input, flags, title in
            let command = UIKeyCommand(title: title, action: #selector(keyboardSkip(_:)), input: input, modifierFlags: flags)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return mine + (super.keyCommands ?? [])
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Uten noe som har fokus kommer tastetrykkene ikke fram til spilleren.
        becomeFirstResponder()
    }

    @objc private func keyboardSkip(_ sender: UIKeyCommand) {
        let step: Double = sender.modifierFlags.contains(.shift) ? 60 : 10
        let seconds = sender.input == UIKeyCommand.inputLeftArrow ? -step : step
        if let skip = controller.onKeyboardSkip {
            skip(seconds)
        } else {
            let target = min(max(0, controller.currentTime + seconds), max(controller.totalDuration - 1, 0))
            controller.seek(to: target)
        }
    }

    override var prefersStatusBarHidden: Bool { !showsStatusBar }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    /// Stopper avspillingen (posisjonen rapporteres) og lukker vinduet – også når spilleren er minimert.
    func close() {
        controller.stop()
        isMinimized = false
        MiniPlayer.shared.release(self)
        if PlayerPresenter.shared.activeCustomPlayer === self { PlayerPresenter.shared.activeCustomPlayer = nil }
        if presentingViewController != nil { dismiss(animated: true) }
    }

    /// ⌄ / sveip ned: lukker vinduet, men avspillingen fortsetter i minispilleren (MiniPlayer.swift). Helsiden etter
    /// avspilling vises ikke mens den er minimert (som i bilde-i-bilde): kortet og nedtellingen går videre til neste.
    func minimize() {
        guard !isMinimized, presentingViewController != nil else { return }
        if controller.postPlay != nil { controller.closePostPlay() }
        isMinimized = true
        controller.postPlaySuspended = true
        PlayerPresenter.shared.activeCustomPlayer = self
        MiniPlayer.shared.show(self)
        dismiss(animated: true)
    }

    /// Fra minispilleren: viser vinduet i full skjerm igjen, uten avbrudd i avspillingen.
    func restoreFromMini() {
        isMinimized = false
        controller.postPlaySuspended = isInPictureInPicture
        if PlayerPresenter.shared.activeCustomPlayer === self, !isInPictureInPicture {
            PlayerPresenter.shared.activeCustomPlayer = nil
        }
        guard presentingViewController == nil, let top = PlayerPresenter.topViewController() else { return }
        top.present(self, animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentingViewController == nil && !isInPictureInPicture && !isMinimized {
            controller.stop()
        }
    }
}

// MARK: - SwiftUI player

struct CustomPlayerView: View {
    let controller: PlayerController
    let pip: PictureInPictureHolder
    let onClose: () -> Void
    /// Lukker vinduet uten å stoppe (minispilleren tar over). nil = ikke mulig (f.eks. forhåndsvisninger).
    var onMinimize: (() -> Void)?

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubTime: Double?
    /// Tiden under musepekeren eller Apple Pencil over tidslinjen (iPad): forhåndsbildet vises uten å spole.
    @State private var hoverTime: Double?
    @State private var sheetPage: PlayerSheetPage?
    @State private var queueOpen = false
    /// Hvor langt «Spillekø» er dratt ned (følger fingeren før den lukkes).
    @State private var queueDrag: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Double-tap the left / right side to skip 15 s (each extra tap adds 15 s, like YouTube)
    @State private var lastTapSide = 0
    @State private var lastTapTime = Date.distantPast
    @State private var pendingTap: Task<Void, Never>?
    @State private var streakSide = 0
    @State private var streakUntil = Date.distantPast
    @State private var streakTarget: Double?
    @State private var seekFeedback: SeekFeedback?
    @State private var feedbackTask: Task<Void, Never>?
    private static let doubleTapSkip: Double = 15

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

            // Tap to show / hide the controls; double-tap the left or right side to skip 15 s.
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { value in
                        handleTap(at: value.location, width: geo.size.width)
                    })
                    // Sveip opp = «Spillekø», sveip ned = skjul den.
                    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded(handleSwipe))
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
            // iPad: beveges musepekeren eller Apple Pencil over bildet, kommer kontrollene frem (og skjules igjen etter 4 s)
            .onContinuousHover { phase in
                guard case .active = phase, !queueOpen, sheetPage == nil else { return }
                if !controlsVisible { withAnimation(.easeOut(duration: 0.2)) { showControls(autoHide: true) } } else if hoverTime == nil { scheduleHide() }
            }

            if let feedback = seekFeedback {
                SeekFeedbackView(feedback: feedback)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if controlsVisible && !queueOpen {
                controls
                    .transition(.opacity)
            }

            skipButton

            nextEpisodeCard

            if queueOpen {
                // Som Plex: bildet forsvinner bak svart, kontrollene skjules og køen står nederst. Trykk i det svarte lukker.
                Color.black.opacity(0.96)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeQueue() }
                    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded(handleSwipe))
                    .transition(.opacity)
                    .zIndex(4)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    PlayQueuePanel(controller: controller, cardWidth: sizeClass == .regular ? 157 : 150,
                                   gutter: sizeClass == .regular ? 24 : 20, plexStyle: true) { item in
                        if item.id != controller.itemId { controller.playFromQueue(item) }
                        closeQueue()
                    } onClose: {
                        closeQueue()
                    }
                    .offset(y: queueDrag)
                    .simultaneousGesture(queueDismissDrag)
                    .accessibilityAction(.escape) { closeQueue() }
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .zIndex(5)
            }

            // «Etter avspilling»: helsiden over alt annet (videoen står på pause bak).
            if let content = controller.postPlay {
                postPlayPage(content)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            }

            // «Undertekster» / «Innstillinger»: black card at the bottom centre
            if let page = sheetPage {
                PlayerSheetCard(controller: controller, root: page) { sheetPage = nil }
                    .environment(controller.model)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .background { keyboardShortcuts }
        // The «Undertekster» / «Innstillinger» card springs up from the bottom.
        .animation(Motion.respecting(Motion.entrance, reduceMotion: reduceMotion), value: sheetPage)
        .animation(Motion.respecting(Motion.entrance, reduceMotion: reduceMotion), value: queueOpen)
        .animation(Motion.respecting(Motion.entrance, reduceMotion: reduceMotion), value: controller.postPlay != nil)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        // Sveip opp fra kanten åpner «Spillekø» før hjem-indikatoren tar den (et nytt sveip går hjem som vanlig).
        .defersSystemGestures(on: controller.queue.isEmpty ? [] : .bottom)
        .animation(.easeInOut(duration: 0.25), value: controlsVisible)
        .animation(.easeInOut(duration: 0.3), value: controller.isExternalPlaybackActive)
        .onAppear {
            scheduleHide()
            // Piltastene tas i CustomPlayerHostingController (de må gå foran iPadOS sin tastaturnavigasjon).
            controller.onKeyboardSkip = { seconds in
                guard controller.postPlay == nil else { return }
                skip(seconds)
            }
        }
        // Lukkingen bryter ringen spiller → lukning → visning → spiller.
        .onDisappear { controller.onKeyboardSkip = nil }
        .onChange(of: controller.isExternalPlaybackActive) { _, external in
            if external { showControls(autoHide: false) } else { scheduleHide() }
        }
        .onChange(of: controller.isPaused) { _, paused in
            if paused { showControls(autoHide: false) } else { scheduleHide() }
        }
        .onChange(of: sheetPage) { _, page in
            if page == nil { scheduleHide() } else { hideTask?.cancel() }
            if page != nil, queueOpen { queueOpen = false }
        }
        .onChange(of: controller.queue.isEmpty) { _, empty in
            if empty, queueOpen { closeQueue() }
        }
        .onChange(of: controller.postPlay != nil) { _, open in
            // Helsiden tar over: lukk køen og arkene, så spilleren er ryddig når siden sveipes bort.
            if open {
                sheetPage = nil
                if queueOpen { closeQueue() }
            }
        }
    }

    /// Helsiden «Etter avspilling» (PostPlayView.swift). AnyView: hold de generiske typene grunne.
    private func postPlayPage(_ content: PostPlayContent) -> AnyView {
        AnyView(
            PostPlayView(content: content,
                         onReplay: { controller.replayFromPostPlay() },
                         onPlayNext: { controller.playNextFromPostPlay() },
                         onPlay: { controller.playFromPostPlay($0) },
                         onDismiss: {
                             controller.closePostPlay()
                             showControls(autoHide: false)
                         },
                         onClosePlayer: onClose)
        )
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
                // «Spillekø» tar plassen nederst – da vises bare tittelen øverst.
                if !queueOpen {
                    transport
                    Spacer()
                    bottomBar
                }
            }
            .padding(.horizontal, sizeClass == .regular ? 40 : 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 16) {
            if onMinimize != nil {
                // ⌄ oppe til venstre: lukk vinduet, men la avspillingen gå videre i minispilleren
                iconButton("chevron.down", label: "Minimer spilleren", action: minimize)
                    .accessibilityHint("Avspillingen fortsetter i minispilleren")
            }
            VStack(alignment: .leading, spacing: 6) {
                headlineView
                    .font(.system(size: sizeClass == .regular ? 26 : 20, weight: .bold))
                    .lineLimit(2)
                if let item = controller.currentItemSummary, item.type == .episode {
                    // «S3 • E9 • Doc • 43 minutter»: sesong, episode og serie er lenker (PlayerTitleLinks.swift).
                    linkedDetailLine(item)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                } else if let line = controller.detailLine, !line.isEmpty {
                    Text(line)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                // «Se sammen»: the room, who is watching and how in sync we are.
                if let sync = controller.partySync {
                    PartyPlayerChip(sync: sync, controller: controller) {
                        onClose()
                        PartySession.shared.show()
                    }
                    .padding(.top, 4)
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

    /// Filmnavnet er en lenke til filmen, episodenavnet en lenke til episoden (serien og koden står i linja under).
    @ViewBuilder
    private var headlineView: some View {
        if let item = controller.currentItemSummary, item.type != .episode {
            PlayerTitleLinkButton(link: PlayerTitleLinks(item: item).title, action: openFromTitle)
        } else if let item = controller.currentItemSummary, !controller.headline.isEmpty {
            PlayerTitleLinkButton(link: PlayerTitleLink(label: controller.headline, itemId: item.id,
                                                        target: "episoden \(controller.headline)"),
                                  action: openFromTitle)
        } else {
            Text(controller.headline.isEmpty ? controller.title : controller.headline)
        }
    }

    private func linkedDetailLine(_ item: ItemSummary) -> some View {
        let links = PlayerTitleLinks(item: item)
        let minutes = item.runtime.map { "\(Int(($0 / 60).rounded())) minutter" }
        let parts: [AnyView] = [
            links.season.map { AnyView(PlayerTitleLinkButton(link: $0, action: openFromTitle)) },
            links.episode.map { AnyView(PlayerTitleLinkButton(link: $0, action: openFromTitle)) },
            item.showTitle == nil ? nil : AnyView(PlayerTitleLinkButton(link: links.title, action: openFromTitle)),
            minutes.map { AnyView(Text($0)) },
        ].compactMap { $0 }
        return HStack(spacing: 6) {
            ForEach(parts.indices, id: \.self) { index in
                if index > 0 { Text("•").accessibilityHidden(true) }
                parts[index]
            }
        }
    }

    /// Trykk på serie, sesong, episode eller film i tittelen: spilleren krymper til minispilleren og fortsetter (eller
    /// til bilde-i-bilde der det ikke går; ellers lukkes den og posisjonen lagres). Siden åpnes i fanen bak spilleren.
    private func openFromTitle(_ id: String) {
        if let onMinimize {
            onMinimize()
        } else if pip.isPossible {
            pip.start()
        } else {
            onClose()
        }
        controller.model.openItem(id)
    }

    /// ⌄ eller sveip ned: minispilleren tar over; uten den lukkes spilleren som før.
    private func minimize() {
        if let onMinimize { onMinimize() } else { onClose() }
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
                if !controller.queue.isEmpty { queueButton }
                Spacer()
                iconButton("captions.bubble", label: "Undertekster") { sheetPage = .subtitles }
                iconButton("gearshape.fill", label: "Innstillinger") { sheetPage = .settings }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                timeline
            }
            Button(action: minimize) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 60, height: 28)
                    .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .accessibilityLabel(onMinimize == nil ? "Lukk spilleren" : "Minimer spilleren")
        }
    }

    /// Liten glasskapsel «⌃ Spillekø» nederst til venstre (det samme som å sveipe opp).
    private var queueButton: some View {
        Button(action: openQueue) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .bold))
                Text("Spillekø")
                    .font(.sora(15, .semibold, relativeTo: .subheadline))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .skjoldGlass(.clear, in: Capsule(), tint: Color.black.opacity(0.35), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Viser episodene som kommer")
    }

    private var timeline: some View {
        let duration = max(controller.totalDuration, 1)
        let time = scrubTime ?? controller.currentTime
        return HStack(spacing: 18) {
            Text(Format.clock(time))
                .monospacedDigit()
                .frame(minWidth: 56, alignment: .leading)
            PlayerScrubber(value: min(max(time / duration, 0), 1), segments: controller.timelineSegments, duration: duration) { fraction in
                scrubTime = fraction * duration
                hideTask?.cancel()
            } onEnded: { fraction in
                controller.seek(to: fraction * duration)
                scrubTime = nil
                scheduleHide()
            } onHover: { fraction in
                // Musepeker eller Apple Pencil over tidslinjen: vis bildet der, uten å spole
                if let fraction {
                    hoverTime = fraction * duration
                    hideTask?.cancel()
                } else {
                    hoverTime = nil
                    scheduleHide()
                }
            }
            .overlay(alignment: .topLeading) {
                if let preview = scrubTime ?? hoverTime {
                    GeometryReader { geo in
                        let trickplay = controller.info?.trickplay
                        let thumbWidth: CGFloat = sizeClass == .regular ? 240 : 170
                        let boxWidth: CGFloat = trickplay == nil ? 86 : thumbWidth
                        let thumbHeight: CGFloat = trickplay.map { thumbWidth * $0.height / max($0.width, 1) } ?? 0
                        let x = geo.size.width * min(max(preview / duration, 0), 1)
                        VStack(spacing: 6) {
                            if let trickplay {
                                TrickplayThumbnail(trickplay: trickplay, time: preview, width: thumbWidth)
                            }
                            Text(Format.clock(preview))
                                .font(.system(size: 15, weight: .semibold))
                                .monospacedDigit()
                                .padding(.horizontal, trickplay == nil ? 8 : 0)
                        }
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.75)))
                        .fixedSize()
                        .position(x: min(max(x, boxWidth / 2 + 6), geo.size.width - boxWidth / 2 - 6),
                                  y: -thumbHeight / 2 - 30)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityHidden(true)
                }
            }
            Text("-" + Format.clock(max(0, duration - time)))
                .monospacedDigit()
                .frame(minWidth: 64, alignment: .trailing)
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
    }

    /// «Neste episode» nederst til høyre (NextEpisodeCard): nedtelling, eller bare «Spill av neste» etter tre på rad.
    @ViewBuilder
    private var nextEpisodeCard: some View {
        ZStack {
            if controller.nextEpisode != nil, !queueOpen, controller.postPlay == nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        NextEpisodeCard(controller: controller, compact: sizeClass != .regular)
                    }
                }
                .padding(.horizontal, sizeClass == .regular ? 40 : 20)
                .padding(.bottom, controlsVisible ? 150 : 40)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: controlsVisible)
            }
        }
        .animation(Motion.respecting(Motion.entrance, reduceMotion: reduceMotion), value: controller.nextEpisode?.id)
    }

    /// White capsule: skip intro / recap («Neste episode» has its own card).
    @ViewBuilder
    private var skipButton: some View {
        let title: String? = {
            if controller.nextEpisode != nil { return nil }
            if controller.activeSkipSegment != nil { return controller.skipTitle }
            return nil
        }()
        // A container that is always there, so the capsule's arrival and departure are animated (spring slide from the
        // right; fade only with Reduce Motion) and the countdown digits roll.
        ZStack {
        if let title, !queueOpen {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        controller.skipActiveSegment()
                    } label: {
                        Text(title)
                            .contentTransition(.numericText(countsDown: true))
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
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
            .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: controlsVisible)
        }
        }
        .animation(Motion.respecting(Motion.entrance, reduceMotion: reduceMotion), value: title)
    }

    // MARK: Hardware keyboard (iPad)

    /// Space = spill/pause, ← / → = 10 s (i CustomPlayerHostingController), ⇧← / ⇧→ = 60 s, Esc = lukk (først spillekøen), C = undertekster, Q = spillekø.
    private var keyboardShortcuts: some View {
        ZStack {
            Button("Spill av / pause") {
                // Helsiden etter avspilling: videoen står på pause bak og skal ikke spille videre i det skjulte.
                guard controller.postPlay == nil else { return }
                controller.togglePlayPause()
                showControls(autoHide: true)
            }
            .keyboardShortcut(.space, modifiers: [])
            // ← / → og ⇧← / ⇧→ ligger i CustomPlayerHostingController.keyCommands: SwiftUI-snarveier på piltastene
            // taper mot iPadOS sin tastaturnavigasjon (fokus), så de virket ikke.
            Button("Lukk") {
                if controller.postPlay != nil {
                    controller.closePostPlay()
                } else if queueOpen {
                    closeQueue()
                } else {
                    onClose()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
            Button("Undertekster") { sheetPage = .subtitles }.keyboardShortcut("c", modifiers: [])
            Button("Spillekø") {
                if queueOpen { closeQueue() } else { openQueue() }
            }
            .keyboardShortcut("q", modifiers: [])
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
        .skjoldPlainButton()
        .accessibilityLabel(label)
    }

    private func roundButton(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .bold))
                // Spill av ⇄ pause morphs instead of popping.
                .contentTransition(.symbolEffect(.replace))
                .animation(Motion.quick, value: symbol)
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .skjoldGlass(.clear, in: Circle(), tint: Color.black.opacity(0.45), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }

    // MARK: Double-tap to skip

    private func handleTap(at point: CGPoint, width: CGFloat) {
        // Et trykk i spilleren betyr at noen ser på («Neste episode»-telleren starter på null).
        controller.noteUserActivity()
        // Trykk utenfor «Spillekø» skjuler den (ingen spoling mens den er åpen).
        if queueOpen {
            closeQueue()
            return
        }
        let side = point.x < width * 0.35 ? -1 : (point.x > width * 0.65 ? 1 : 0)
        let now = Date()
        let inStreak = side != 0 && side == streakSide && now < streakUntil
        let isDouble = side != 0 && side == lastTapSide && now.timeIntervalSince(lastTapTime) < 0.35
        lastTapSide = side
        lastTapTime = now
        if inStreak || isDouble {
            pendingTap?.cancel()
            pendingTap = nil
            doubleTapSkip(side: side, continuing: inStreak)
            return
        }
        // A single tap toggles the controls – on the sides only after the double-tap window has passed.
        pendingTap?.cancel()
        pendingTap = Task { @MainActor in
            if side != 0 { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            toggleControls()
        }
    }

    private func doubleTapSkip(side: Int, continuing: Bool) {
        let base = continuing ? (streakTarget ?? controller.currentTime) : controller.currentTime
        let target = min(max(0, base + Self.doubleTapSkip * Double(side)), max(controller.totalDuration - 1, 0))
        controller.seek(to: target)
        streakTarget = target
        streakSide = side
        streakUntil = Date().addingTimeInterval(0.8)
        let seconds = continuing && seekFeedback?.forward == (side > 0) ? (seekFeedback?.seconds ?? 0) + Int(Self.doubleTapSkip) : Int(Self.doubleTapSkip)
        withAnimation(.easeOut(duration: 0.15)) { seekFeedback = SeekFeedback(forward: side > 0, seconds: seconds) }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { seekFeedback = nil }
            streakTarget = nil
        }
    }

    // MARK: Spillekø

    private func openQueue() {
        guard !controller.queue.isEmpty else { return }
        sheetPage = nil
        queueDrag = 0
        queueOpen = true
        showControls(autoHide: false)
    }

    private func closeQueue() {
        queueOpen = false
        queueDrag = 0
        scheduleHide()
    }

    /// Bare tydelig loddrette sveip teller (vannrette drag er dobbelttrykk-sonene og rullingen i køen).
    /// Sveip opp = «Spillekø»; sveip ned = skjul køen, eller minimer spilleren når køen ikke er åpen.
    private func handleSwipe(_ value: DragGesture.Value) {
        let dy = value.translation.height, dx = value.translation.width
        guard abs(dy) > abs(dx) * 1.4, abs(dy) > 50 else { return }
        if dy < 0, !queueOpen {
            openQueue()
        } else if dy > 0, queueOpen {
            closeQueue()
        } else if dy > 0, sheetPage == nil, controller.postPlay == nil, onMinimize != nil, dy > 90 {
            minimize()
        }
    }

    /// Dra «Spillekø» ned: panelet følger fingeren og lukkes etter et stykke (eller et raskt kast).
    private var queueDismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dy = value.translation.height
                guard dy > 0, abs(dy) > abs(value.translation.width) else { return }
                queueDrag = dy
            }
            .onEnded { value in
                let dy = value.translation.height
                let vertical = abs(dy) > abs(value.translation.width)
                if vertical, dy > 70 || value.predictedEndTranslation.height > 180 {
                    closeQueue()
                } else {
                    withAnimation(Motion.standard) { queueDrag = 0 }
                }
            }
    }

    // MARK: Auto-hide

    private func toggleControls() {
        if queueOpen { return }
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
            guard !Task.isCancelled, !controller.isPaused, sheetPage == nil, !queueOpen, scrubTime == nil, hoverTime == nil,
                  !controller.isExternalPlaybackActive else { return }
            controlsVisible = false
        }
    }
}

struct SeekFeedback: Equatable {
    var forward: Bool
    var seconds: Int
}

/// Half-moon on the tapped side with «15 s» / «30 s» – the double-tap skip feedback.
private struct SeekFeedbackView: View {
    let feedback: SeekFeedback

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * 0.4
            HStack(spacing: 0) {
                if feedback.forward { Spacer(minLength: 0) }
                ZStack {
                    Ellipse()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: w * 2, height: geo.size.height * 1.3)
                        .offset(x: feedback.forward ? w * 0.5 : -w * 0.5)
                    VStack(spacing: 8) {
                        Image(systemName: feedback.forward ? "goforward" : "gobackward")
                            .font(.system(size: 34, weight: .semibold))
                        Text("\(feedback.forward ? "+" : "−")\(feedback.seconds) s")
                            .font(.system(size: 17, weight: .bold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 6)
                }
                .frame(width: w, height: geo.size.height)
                .clipped()
                if !feedback.forward { Spacer(minLength: 0) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(feedback.forward ? "Spoler \(feedback.seconds) sekunder frem" : "Spoler \(feedback.seconds) sekunder tilbake")
    }
}

/// Amber progress track with a white knob; drag anywhere to scrub. Intro (og sammendrag) vises som lilla og rulletekst
/// som rosa soner på sporet, som på web og Mac (eierens ønske 1.12.2026).
struct PlayerScrubber: View {
    let value: Double
    /// Segmentene i tittelen og lengden i sekunder (for å plassere sonene)
    var segments: [MediaSegment] = []
    var duration: Double = 0
    var onChanged: (Double) -> Void
    var onEnded: (Double) -> Void
    /// Musepeker eller Apple Pencil over sporet (iPad): brøkdelen der, nil når den forlater sporet.
    var onHover: ((Double?) -> Void)? = nil
    @State private var dragging = false
    @State private var hoverX: CGFloat?

    static let introColor = Color(red: 139 / 255, green: 128 / 255, blue: 245 / 255)
    static let creditsColor = Color(red: 240 / 255, green: 110 / 255, blue: 136 / 255)
    /// Reklamepauser i opptak (samme blågrønne som web)
    static let commercialColor = Color(red: 38 / 255, green: 186 / 255, blue: 170 / 255)
    static func zoneColor(_ type: SegmentType) -> Color {
        switch type {
        case .credits: creditsColor
        case .commercial: commercialColor
        default: introColor
        }
    }

    private var zones: [MediaSegment] {
        guard duration > 0 else { return [] }
        return segments.filter { $0.end > $0.start && ($0.type == .intro || $0.type == .recap || $0.type == .credits || $0.type == .commercial) }
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = width * value
            let h: CGFloat = dragging || hoverX != nil ? 8 : 6
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28)).frame(height: h)
                Capsule().fill(Theme.accent).frame(width: max(0, x), height: h)
                ForEach(zones) { segment in
                    let a = width * CGFloat(min(max(segment.start / duration, 0), 1))
                    let b = width * CGFloat(min(max(segment.end / duration, 0), 1))
                    Capsule()
                        .fill(Self.zoneColor(segment.type))
                        .frame(width: max(3, b - a), height: h)
                        .offset(x: a)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if let hoverX, !dragging {
                    // Strek der pekeren er, som på web og Mac
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 2, height: h + 10)
                        .offset(x: min(max(hoverX - 1, 0), width - 2))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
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
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let px = min(max(point.x, 0), width)
                    hoverX = px
                    onHover?(px / width)
                case .ended:
                    hoverX = nil
                    onHover?(nil)
                }
            }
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
