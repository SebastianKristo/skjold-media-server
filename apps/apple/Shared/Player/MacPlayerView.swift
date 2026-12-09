#if os(macOS)
import AppKit
import AVKit
import SwiftUI

// Spilleren på Mac ligger inne i hovedvinduet, som på web (web/src/player/PlayerHost.tsx og PlayerPage.tsx). Eierens
// ønske 4.12.2026: episoder og filmer skal ikke spilles i et eget, nytt vindu.
//
// `MacPlayerHost` eier avspillingen: én PlayerController med én AVPlayer, som lever til den stoppes. `MacPlayerOverlay`
// ligger over hele skallet (MacShell.swift) og viser den i én av to former:
// • Stor: dekker toppfeltet, sidepanelet og innholdet. Trafikklysene står igjen oppe til venstre; MacWindowChrome
//   flytter dem ned midt i spillerens toppfelt, og toppfeltet gir plass til dem.
// • Mini: ⌄, Esc og lenkene i tittelen krymper spilleren til et kort nede i hjørnet, og avspillingen fortsetter.
//   Det er det samme bildet (det samme AVPlayerLayer-et får bare en ny størrelse; det blir aldri to lag på samme
//   spiller). Klikk på kortet åpner den store spilleren igjen. ✕ stopper og lagrer posisjonen.
// • Fullskjerm (knappen, F eller dobbeltklikk): hovedvinduet går til fullskjerm. Har spilleren tatt vinduet til
//   fullskjerm, går det ut igjen når spilleren krymper eller lukkes. Var vinduet i fullskjerm fra før, blir det der.
//
// Den store spilleren har egne kontroller over et vanlig AVPlayerLayer (ingen AVPlayerView-kontroller):
// Topp: et tynt mørkt felt med ⌄ (minimer) og fullskjerm.
// Bunn: en tidslinje i hele bredden (gull for avspilt, bufret, intro / sammendrag i blåfiolett, rulletekst i rosa)
// over et mørkt felt (som `.pbar` på web, uten glass): titler + tid, transport i midten (forrige, −10 s, spill / pause, +30 s, neste, stopp), og
// Mer / Avspillingsinnstillinger / volum til høyre. Innstillingene glir opp over feltet.

/// Avspillingen i Mac-appen: hva som spilles, og om spilleren er stor eller mini.
@MainActor
@Observable
final class MacPlayerHost {
    static let shared = MacPlayerHost()

    enum Mode { case full, mini }

    /// Én avspilling: forespørselen den startet med og kontrolleren som spiller.
    struct Session: Identifiable {
        let id: UUID
        let request: PlayRequest
        let controller: PlayerController
    }

    private(set) var session: Session?
    private(set) var mode: Mode = .full
    /// Hovedvinduet (settes av MacWebShell): fullskjerm, tastaturfokus og bilde-i-bilde.
    @ObservationIgnored weak var window: NSWindow?
    /// Spilleren satte vinduet i fullskjerm, og tar det ut igjen når den krymper eller lukkes.
    @ObservationIgnored private(set) var fullScreenByPlayer = false

    /// Den store spilleren vises over skallet.
    var isFull: Bool { session != nil && mode == .full }

    /// Starter en avspilling i den store spilleren. Spilles den samme tittelen allerede (og det ikke er bedt om en ny
    /// startposisjon), åpnes den bare stor igjen – som på web.
    func open(_ request: PlayRequest, model: AppModel) {
        MacThemeMusic.shared.release(fade: false)
        if let session, session.controller.itemId == request.itemId,
           request.startPosition == nil || (request.partyCode != nil && request.partyCode == session.request.partyCode) {
            StartupLog.step("Spilleren viser \(request.itemId) igjen")
            expand()
            return
        }
        if let old = session {
            // Bare én avspilling: den forrige stoppes og lagrer posisjonen.
            session = nil
            old.controller.stop()
        }
        StartupLog.step("Spilleren åpnes i hovedvinduet for \(request.itemId)")
        let controller = PlayerController(model: model, request: request)
        controller.onRequestDismiss = { [weak self, weak controller] in
            guard let self, let controller, self.session?.controller === controller else { return }
            self.close()
        }
        session = Session(id: request.nonce, request: request, controller: controller)
        mode = .full
        controller.start()
        releaseKeyboardFocus()
    }

    /// ⌄, Esc eller en lenke i tittelen: minispilleren nede i hjørnet. Avspillingen fortsetter, og posisjonen lagres
    /// med en gang (som web).
    func minimize() {
        guard let session, mode == .full else { return }
        leaveFullScreen()
        mode = .mini
        session.controller.reportProgressNow()
    }

    /// Minispilleren → den store spilleren igjen (samme avspilling, ingenting starter på nytt).
    func expand() {
        guard session != nil else { return }
        mode = .full
        releaseKeyboardFocus()
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// ■ / ✕, slutten av avspillingen eller utlogging: stopper, lagrer posisjonen og fjerner spilleren.
    func close() {
        guard let session else { return }
        leaveFullScreen()
        self.session = nil
        mode = .full
        session.controller.stop()
    }

    func toggleFullScreen() {
        guard let window = window ?? NSApp.keyWindow else { return }
        let entering = !window.styleMask.contains(.fullScreen)
        fullScreenByPlayer = entering
        window.toggleFullScreen(nil)
    }

    /// Vinduet gikk ut av fullskjerm (knappen, menyen eller den grønne knappen).
    func windowLeftFullScreen() {
        fullScreenByPlayer = false
    }

    private func leaveFullScreen() {
        defer { fullScreenByPlayer = false }
        guard fullScreenByPlayer, let window, window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
    }

    /// Ingen tekstfelt i skallet (søket) skal ta mellomrom og piltaster fra spilleren.
    private func releaseKeyboardFocus() {
        window?.makeFirstResponder(nil)
    }
}

/// Ligger over hele skallet (MacWebShell): den store spilleren, eller minispilleren nede i hjørnet. Tomme flater
/// tar ikke imot klikk, så siden bak virker som vanlig mens minispilleren vises.
struct MacPlayerOverlay: View {
    var isFullScreen: Bool
    private var host: MacPlayerHost { MacPlayerHost.shared }

    var body: some View {
        ZStack {
            // Står alltid her, så `onDisappear` under kommer også når det ikke spilles noe.
            Color.clear.frame(width: 0, height: 0)
            if let session = host.session {
                MacPlayerScreen(host: host, controller: session.controller, isFullScreen: isFullScreen)
                    .id(session.id)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        // Skallet forsvinner (utlogget, byttet server): avspillingen stoppes og posisjonen lagres.
        .onDisappear { host.close() }
    }
}

struct MacPlayerScreen: View {
    @Environment(AppModel.self) private var model
    let host: MacPlayerHost
    let controller: PlayerController
    var isFullScreen: Bool

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var settingsOpen = false
    /// «Spillekø»: raden med episodene som kommer (PlayQueuePanel.swift), over verktøylinja.
    @State private var queueOpen = false
    @State private var moreOpen = false
    @State private var showSearch = false
    @State private var scrubbing = false
    @State private var volume: Double = 1
    @State private var muted = false
    @State private var pip = MacPictureInPicture()
    @State private var miniHover = false

    static let barHeight: CGFloat = 90
    static let timelineHeight: CGFloat = 14
    /// Toppfeltet i den store spilleren. Trafikklysene står midt i det (MacWindowChrome i MacShell.swift).
    static let topBarHeight: CGFloat = 44
    /// Minispilleren: bredden på kortet (bildet er 16:9 over tittelfeltet).
    static let miniWidth: CGFloat = 340
    static let miniRadius: CGFloat = 16

    private var mini: Bool { host.mode == .mini }

    var body: some View {
        VStack(spacing: 0) {
            stage
            if mini {
                miniBar
                    .transition(.opacity)
            }
        }
        .frame(width: mini ? Self.miniWidth : nil)
        .clipShape(RoundedRectangle(cornerRadius: mini ? Self.miniRadius : 0, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: mini ? Self.miniRadius : 0, style: .continuous)
                .strokeBorder(Color.white.opacity(mini ? 0.12 : 0), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(mini ? 0.45 : 0), radius: mini ? 18 : 0, y: mini ? 6 : 0)
        .padding(mini ? 20 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .ignoresSafeArea()
        .animation(.spring(response: 0.36, dampingFraction: 0.9), value: mini)
        .animation(.easeInOut(duration: 0.22), value: controlsVisible)
        .animation(.spring(duration: 0.3), value: settingsOpen)
        .animation(.spring(duration: 0.3), value: queueOpen)
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .sheet(isPresented: $showSearch) {
            NavigationStack { SubtitleSearchView(controller: controller) }
                .frame(minWidth: 480, minHeight: 540)
                .environment(model)
                .tint(Theme.accent)
        }
        .onAppear {
            volume = Double(controller.player.volume)
            muted = controller.player.isMuted
            pip.window = host.window
            // Tilbake fra bilde-i-bilde: den store spilleren igjen.
            pip.onRestore = { [host] in host.expand() }
            scheduleHide()
        }
        .onChange(of: controller.isPaused) { _, paused in
            if paused { showControls() } else { scheduleHide() }
        }
        .onChange(of: settingsOpen) { _, open in
            if open { queueOpen = false; hideTask?.cancel() } else { scheduleHide() }
        }
        .onChange(of: queueOpen) { _, open in
            if open { settingsOpen = false; hideTask?.cancel() } else { scheduleHide() }
        }
        .onChange(of: controller.queue.isEmpty) { _, empty in
            if empty { queueOpen = false }
        }
        .onChange(of: mini) { _, isMini in
            if isMini {
                // Krymper: panelene lukkes, og kontrollene er klare når spilleren åpnes igjen.
                settingsOpen = false
                queueOpen = false
                moreOpen = false
                hideTask?.cancel()
                controlsVisible = true
                miniHover = false
            } else {
                poke()
            }
        }
        .onDisappear {
            hideTask?.cancel()
            pip.stop()
        }
    }

    // MARK: Layers

    /// Bildet og det som ligger over det. `MacPlayerSurface` står på samme plass i begge formene, så det er det samme
    /// laget (og den samme bilde-i-bilde-kontrolleren) som bare får ny størrelse.
    private var stage: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MacPlayerSurface(player: controller.player) { layer in pip.attach(layer) }
                .allowsHitTesting(false)
                .ignoresSafeArea()
            if controller.isExternalPlaybackActive {
                externalPlayback(controller)
            }
            if !mini {
                SubtitleOverlayView(controller: controller)
                    .padding(.bottom, controlsVisible ? Self.barHeight : 0)
                    .animation(.easeInOut(duration: 0.25), value: controlsVisible)
            }
            if controller.isLoading && controller.errorMessage == nil {
                ProgressView()
                    .controlSize(mini ? .small : .large)
                    .tint(.white)
            }
            if mini {
                miniStageOverlay
            } else {
                clickCatcher(controller)
                skipAndNext(controller)
                if controlsVisible || settingsOpen || queueOpen {
                    controls(controller)
                        .transition(.opacity)
                }
                // Tastatursnarveiene gjelder bare mens spilleren er stor.
                keyboardShortcuts(controller)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: mini ? nil : CGFloat.infinity)
        .frame(height: mini ? Self.miniWidth * 9 / 16 : nil)
        .onContinuousHover { phase in
            guard !mini else { return }
            switch phase {
            case .active: poke()
            case .ended: if !controller.isPaused && !settingsOpen { withAnimation { controlsVisible = false } }
            }
        }
    }

    /// Click = spill / pause (or close the open panel), double-click = full screen.
    private func clickCatcher(_ controller: PlayerController) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { toggleFullScreen() }
            .onTapGesture {
                if settingsOpen || moreOpen || queueOpen {
                    settingsOpen = false
                    moreOpen = false
                    queueOpen = false
                } else {
                    controller.togglePlayPause()
                    poke()
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    private func controls(_ controller: PlayerController) -> some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            if settingsOpen {
                MacPlaybackSettingsPanel(controller: controller)
                    .environment(model)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if queueOpen {
                PlayQueuePanel(controller: controller, cardWidth: 240, gutter: 20) { item in
                    controller.playFromQueue(item)
                    queueOpen = false
                } onClose: {
                    queueOpen = false
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bottomBar(controller)
        }
        .ignoresSafeArea()
    }

    /// ⌄ (minimer, avspillingen fortsetter) til venstre, fullskjerm til høyre. Gir plass til trafikklysene, som
    /// MacWindowChrome flytter ned midt i feltet mens den store spilleren vises.
    private var topBar: some View {
        HStack {
            barButton("chevron.down", label: "Minimer spilleren", help: "Minimer – avspillingen fortsetter (Esc)", size: 15) {
                host.minimize()
            }
            Spacer()
            // «Se sammen»: the room, who is watching and how in sync we are.
            if let sync = controller.partySync {
                PartyPlayerChip(sync: sync, controller: controller) {
                    host.minimize()
                    PartySession.shared.show()
                }
            }
            barButton(isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                      label: isFullScreen ? "Avslutt fullskjerm" : "Fullskjerm",
                      help: isFullScreen ? "Avslutt fullskjerm (F)" : "Fullskjerm (F)", size: 13) { toggleFullScreen() }
        }
        .padding(.leading, isFullScreen ? 12 : 80)
        .padding(.trailing, 12)
        .frame(height: Self.topBarHeight)
        .frame(maxWidth: .infinity)
        // Dra i feltet for å flytte vinduet (som toppfeltet i skallet).
        .background { if !isFullScreen { MacWindowDragArea() } }
        // `.player__top` på web: mørk flate uten glass (Mac følger webklienten, 9.12.2026)
        .background(Color(.sRGB, red: 14 / 255, green: 14 / 255, blue: 15 / 255, opacity: 0.72))
    }

    private func bottomBar(_ controller: PlayerController) -> some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                MacTimeline(
                    duration: controller.totalDuration,
                    time: controller.currentTime,
                    buffered: bufferedEnd(controller),
                    segments: controller.timelineSegments,
                    trickplay: controller.info?.trickplay,
                    onScrubbing: { active in
                        scrubbing = active
                        if active { hideTask?.cancel() } else { scheduleHide() }
                    },
                    onSeek: { controller.seek(to: $0) }
                )
            }
            .frame(height: Self.timelineHeight)
            .zIndex(1)

            ZStack {
                HStack(spacing: 16) {
                    info(controller)
                    Spacer(minLength: 16)
                    extras(controller)
                }
                transport(controller)
            }
            .padding(.horizontal, 20)
            .frame(height: Self.barHeight)
            .frame(maxWidth: .infinity)
            .background(MacPlayerBarBackground())
        }
    }

    /// Show title / «S1 · E5 — Episodetittel» / «36:23 / 42:36». Serie/film, «S1», «E5» og episodenavnet er lenker
    /// (PlayerTitleLinks.swift): understrek og pekerhånd når pekeren er over, og et klikk åpner siden bak spilleren.
    private func info(_ controller: PlayerController) -> some View {
        let links = controller.currentItemSummary.map(PlayerTitleLinks.init(item:))
        return VStack(alignment: .leading, spacing: 3) {
            Group {
                if let links {
                    PlayerTitleLinkButton(link: links.title, action: openFromTitle)
                } else {
                    Text(controller.title)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            if let item = controller.currentItemSummary, item.type == .episode, let links, links.season != nil || links.episode != nil {
                HStack(spacing: 0) {
                    if let season = links.season { PlayerTitleLinkButton(link: season, action: openFromTitle) }
                    if links.season != nil && links.episode != nil { Text(" · ") }
                    if let episode = links.episode { PlayerTitleLinkButton(link: episode, action: openFromTitle) }
                    if let name = links.name {
                        Text(" — ")
                        PlayerTitleLinkButton(link: name, action: openFromTitle)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
            } else if let line = episodeLine(controller) {
                Text(line)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text("\(Format.clock(controller.currentTime)) / \(Format.clock(controller.totalDuration))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .lineLimit(1)
        .frame(maxWidth: 300, alignment: .leading)
    }

    private func transport(_ controller: PlayerController) -> some View {
        HStack(spacing: 14) {
            barButton("backward.end.fill", label: "Forrige episode", size: 13) { controller.playPreviousEpisode() }
                .disabled(controller.previousEpisode == nil)
                .opacity(controller.previousEpisode == nil ? 0.3 : 1)
            barButton("gobackward.10", label: "Tilbake 10 sekunder", size: 16) { controller.skip(by: -10); poke() }
            Button {
                controller.togglePlayPause()
                poke()
            } label: {
                Image(systemName: controller.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .animation(Motion.quick, value: controller.isPaused)
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Color.black.opacity(0.55)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    .contentShape(Circle())
            }
            .skjoldPlainButton()
            .accessibilityLabel(controller.isPaused ? "Spill av" : "Pause")
            .help(controller.isPaused ? "Spill av (mellomrom)" : "Pause (mellomrom)")
            barButton("goforward.30", label: "Frem 30 sekunder", size: 16) { controller.skip(by: 30); poke() }
            barButton("forward.end.fill", label: "Neste episode", size: 13) { controller.playNextEpisode() }
                .disabled(!controller.hasNextEpisode)
                .opacity(controller.hasNextEpisode ? 1 : 0.3)
            barButton("stop.fill", label: "Stopp", size: 13) { host.close() }
        }
    }

    private func extras(_ controller: PlayerController) -> some View {
        HStack(spacing: 6) {
            if !controller.queue.isEmpty {
                barButton("rectangle.stack", label: "Spillekø", size: 14, active: queueOpen) { queueOpen.toggle() }
            }
            barButton("ellipsis", label: "Mer", size: 15, rotated: true) { moreOpen.toggle() }
                .popover(isPresented: $moreOpen, arrowEdge: .top) {
                    MacPlayerMoreMenu(controller: controller, pip: pip) { action in
                        moreOpen = false
                        if action == .search { showSearch = true }
                    }
                    .presentationBackground(WebUI.surfacePop)
                }
            barButton("slider.horizontal.3", label: "Avspillingsinnstillinger", size: 14, active: settingsOpen) {
                settingsOpen.toggle()
            }
            HStack(spacing: 4) {
                Slider(value: $volume, in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 80)
                    .accessibilityLabel("Volum")
                    .onChange(of: volume) { _, value in
                        controller.player.volume = Float(value)
                        if value > 0, muted { muted = false; controller.player.isMuted = false }
                    }
                barButton(volumeSymbol, label: muted ? "Slå på lyd" : "Demp", size: 14) {
                    muted.toggle()
                    controller.player.isMuted = muted
                }
            }
        }
    }

    /// «Hopp over intro» (`.skip-pill` på web: mørk kapsel uten glass) og «Neste episode»-kortet nede til høyre.
    private func skipAndNext(_ controller: PlayerController) -> some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                Spacer()
                if controller.nextEpisode != nil {
                    nextEpisodeCard(controller)
                } else if controller.activeSkipSegment != nil {
                    Button {
                        controller.skipActiveSegment()
                    } label: {
                        Label(controller.skipTitle, systemImage: "forward.fill")
                            .font(.headline)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Color(.sRGB, red: 40 / 255, green: 40 / 255, blue: 46 / 255, opacity: 0.7)))
                            .overlay(Capsule().strokeBorder(WebUI.lineStrong, lineWidth: 1))
                            .shadow(color: .black.opacity(0.55), radius: 24, y: 18)
                    }
                    .skjoldPlainButton()
                    .keyboardShortcut("s", modifiers: [])
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .padding(.trailing, 28)
            .padding(.bottom, controlsVisible && !settingsOpen ? Self.barHeight + Self.timelineHeight + 16 : 28)
            // «Hopp over intro» and the next-episode card slide in from the right on a soft spring.
            .animation(Motion.respecting(Motion.entrance, reduceMotion: Motion.prefersReducedMotion), value: controller.activeSkipSegment?.id)
            .animation(Motion.respecting(Motion.entrance, reduceMotion: Motion.prefersReducedMotion), value: controller.nextEpisode?.id)
            .animation(.easeInOut(duration: 0.25), value: controlsVisible)
        }
        .ignoresSafeArea()
        .opacity(settingsOpen ? 0 : 1)
    }

    /// «Spilles på …» while AirPlay plays the video on a TV (in the mini player: just the icon).
    private func externalPlayback(_ controller: PlayerController) -> some View {
        VStack(spacing: mini ? 8 : 16) {
            Image(systemName: "airplayvideo")
                .font(.system(size: mini ? 26 : 56))
                .foregroundStyle(Theme.accent)
                .frame(width: mini ? 54 : 112, height: mini ? 54 : 112)
                .background(Circle().fill(Color.black.opacity(0.55)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            if !mini {
                Text("Spilles på \(controller.externalDeviceName ?? "AirPlay-enhet")")
                    .font(.title3.weight(.semibold))
                Text("Undertekster vises på TV-en.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .allowsHitTesting(false)
    }

    /// «Neste episode»: bilde, «S1 · E4 · Tittel», «Spill av om 10» med fyll og «Lukk» (NextEpisodeCard.swift).
    private func nextEpisodeCard(_ controller: PlayerController) -> some View {
        NextEpisodeCard(controller: controller)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
    }

    // MARK: Minispilleren

    /// Over det lille bildet: et klikk åpner den store spilleren igjen. Pekeren over viser et utvid-merke.
    private var miniStageOverlay: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(miniHover ? 0.25 : 0)
            if miniHover {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.black.opacity(0.55)))
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { host.expand() }
        .onHover { miniHover = $0 }
        .animation(Motion.quick, value: miniHover)
        .help("Åpne spilleren")
        .accessibilityElement()
        .accessibilityLabel("Åpne spilleren")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { host.expand() }
    }

    /// Tittelfeltet under det lille bildet: fremdrift, tittel og linjen under (klikk åpner spilleren), spill / pause
    /// og ✕ (stopp og lukk, posisjonen lagres).
    private var miniBar: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                MacMiniProgress(fraction: controller.totalDuration > 0
                                ? min(max(controller.currentTime / controller.totalDuration, 0), 1) : 0)
            }
            HStack(spacing: 10) {
                Button { host.expand() } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        miniTitles
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .help("Åpne spilleren")
                .accessibilityLabel("Åpne spilleren")
                HStack(spacing: 6) {
                    miniButton(controller.isPaused ? "play.fill" : "pause.fill",
                               label: controller.isPaused ? "Spill av" : "Pause", size: 14) {
                        controller.togglePlayPause()
                    }
                    miniButton("xmark", label: "Stopp og lukk", size: 12) { host.close() }
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
        }
        .foregroundStyle(.white)
        // `.player--mini` på web: koksgrå gradient uten glass
        .background(LinearGradient(colors: [Color(.sRGB, red: 34 / 255, green: 34 / 255, blue: 37 / 255, opacity: 0.97),
                                            Color(.sRGB, red: 18 / 255, green: 18 / 255, blue: 19 / 255, opacity: 0.98)],
                                   startPoint: .top, endPoint: .bottom))
    }

    /// «Serie» / «S1 · E2 — Episode» for episoder, filmnavnet og tiden ellers.
    private var miniTitles: some View {
        let item = controller.currentItemSummary
        let title = item?.showTitle ?? (controller.title.isEmpty ? (item?.title ?? "Laster …") : controller.title)
        let line = controller.errorMessage
            ?? episodeLine(controller)
            ?? "\(Format.clock(controller.currentTime)) / \(Format.clock(controller.totalDuration))"
        return VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(line)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.white.opacity(0.65))
        }
        .lineLimit(1)
    }

    private func miniButton(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(WebUI.fill))
                .overlay(Circle().strokeBorder(WebUI.line, lineWidth: 1))
                .contentShape(Circle())
        }
        .skjoldPlainButton()
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: Keyboard

    /// Mellomrom = spill / pause, ← / → = 10 s, ⇧← / ⇧→ = 60 s, F = fullskjerm, M = demp, ⇧N / ⇧P = neste / forrige, Q = spillekø,
    /// Esc = lukk panelet, avslutt fullskjerm spilleren satte på, eller krymp til minispilleren.
    private func keyboardShortcuts(_ controller: PlayerController) -> some View {
        ZStack {
            Button("Spill av / pause") { controller.togglePlayPause(); poke() }.keyboardShortcut(.space, modifiers: [])
            Button("Tilbake 10 sekunder") { controller.skip(by: -10); poke() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Frem 10 sekunder") { controller.skip(by: 10); poke() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Tilbake 1 minutt") { controller.skip(by: -60); poke() }.keyboardShortcut(.leftArrow, modifiers: .shift)
            Button("Frem 1 minutt") { controller.skip(by: 60); poke() }.keyboardShortcut(.rightArrow, modifiers: .shift)
            Button("Fullskjerm") { toggleFullScreen() }.keyboardShortcut("f", modifiers: [])
            Button("Demp") { muted.toggle(); controller.player.isMuted = muted }.keyboardShortcut("m", modifiers: [])
            Button("Neste episode") { controller.playNextEpisode() }.keyboardShortcut("n", modifiers: .shift)
            Button("Forrige episode") { controller.playPreviousEpisode() }.keyboardShortcut("p", modifiers: .shift)
            Button("Spillekø") {
                if !controller.queue.isEmpty { queueOpen.toggle() }
            }
            .keyboardShortcut("q", modifiers: [])
            Button("Minimer") {
                if queueOpen {
                    queueOpen = false
                } else if settingsOpen {
                    settingsOpen = false
                } else if isFullScreen && host.fullScreenByPlayer {
                    toggleFullScreen()
                } else {
                    host.minimize()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: Pieces

    private func barButton(_ symbol: String, label: String, help: String? = nil, size: CGFloat, active: Bool = false,
                           rotated: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .rotationEffect(.degrees(rotated ? 90 : 0))
                .foregroundStyle(active ? Theme.accent : Color.white.opacity(0.88))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .accessibilityLabel(label)
        .help(help ?? label)
    }

    private var volumeSymbol: String {
        if muted || volume == 0 { return "speaker.slash.fill" }
        return volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
    }

    private func episodeLine(_ controller: PlayerController) -> String? {
        guard let item = controller.currentItemSummary, item.type == .episode else { return nil }
        let code = [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }].compactMap { $0 }.joined(separator: " · ")
        return [code.isEmpty ? nil : code, item.episodeName].compactMap { $0 }.joined(separator: " — ")
    }

    /// Klikk på serie, sesong, episode eller film i tittelen: siden åpnes i hovedvinduet bak spilleren, og spilleren
    /// krymper til minispilleren nede i hjørnet (avspillingen fortsetter, som på web).
    private func openFromTitle(_ id: String) {
        model.openItem(id)
        host.minimize()
    }

    private func bufferedEnd(_ controller: PlayerController) -> Double {
        guard let item = controller.player.currentItem else { return 0 }
        let now = controller.currentTime
        var end = 0.0
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds, stop = range.end.seconds
            if start.isFinite, stop.isFinite, start <= now + 1, stop >= now { end = max(end, stop) }
        }
        return end
    }

    private func toggleFullScreen() {
        host.toggleFullScreen()
    }

    // MARK: Auto-hide

    private func poke() {
        if !controlsVisible { controlsVisible = true }
        scheduleHide()
    }

    private func showControls() {
        controlsVisible = true
        hideTask?.cancel()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !mini, !controller.isPaused, !settingsOpen, !queueOpen, !moreOpen, !scrubbing,
                  !controller.isExternalPlaybackActive else { return }
            controlsVisible = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}

/// Den tynne fremdriftsstreken øverst i minispilleren (gull på mørkt).
private struct MacMiniProgress: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.16))
                Rectangle().fill(Theme.accent).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(fraction * 100)) prosent")
    }
}

// MARK: - Timeline

/// Thin full-width timeline: dark grey track, buffered (dark gold), played (Skjold gold), intro / recap (blue-violet) and
/// credits (rose) drawn over the fill – faded where already played. Hover / drag shows the trickplay picture and time.
struct MacTimeline: View {
    let duration: Double
    let time: Double
    let buffered: Double
    let segments: [MediaSegment]
    let trickplay: Trickplay?
    var onScrubbing: (Bool) -> Void
    var onSeek: (Double) -> Void

    @State private var hover: Double?
    @State private var drag: Double?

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

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let total = max(duration, 1)
            let shown = drag ?? time
            let thick = hover != nil || drag != nil
            let x = { (t: Double) in width * CGFloat(min(max(t / total, 0), 1)) }
            ZStack(alignment: .bottomLeading) {
                Color.clear
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color(white: 0.23))
                    Rectangle().fill(Color(red: 0.42, green: 0.35, blue: 0.21)).frame(width: x(buffered))
                    Rectangle().fill(Theme.accent).frame(width: x(shown))
                    if let hover, drag == nil {
                        Rectangle().fill(Color.white.opacity(0.18)).frame(width: x(hover))
                    }
                    ForEach(zones) { segment in
                        zone(segment, x: x, shown: shown)
                    }
                }
                .frame(height: thick ? 8 : 4)
                .animation(.easeOut(duration: 0.12), value: thick)

                if thick {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                        .offset(x: x(shown) - 7, y: 3)
                        .allowsHitTesting(false)
                }

                if let tip = drag ?? hover {
                    tooltip(tip)
                        .fixedSize()
                        .position(x: min(max(x(tip), tooltipWidth / 2 + 6), width - tooltipWidth / 2 - 6),
                                  y: -tooltipHeight / 2 - 4)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): hover = Double(min(max(point.x / width, 0), 1)) * total
                case .ended: hover = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if drag == nil { onScrubbing(true) }
                        drag = Double(min(max(g.location.x / width, 0), 1)) * total
                    }
                    .onEnded { g in
                        let target = Double(min(max(g.location.x / width, 0), 1)) * total
                        drag = nil
                        onScrubbing(false)
                        onSeek(target)
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Tidslinje")
        .accessibilityValue("\(Format.clock(time)) av \(Format.clock(duration))")
        .accessibilityAdjustableAction { direction in
            onSeek(min(max(time + (direction == .increment ? 10 : -10), 0), duration))
        }
    }

    private var zones: [MediaSegment] {
        segments.filter { $0.end > $0.start && ($0.type == .intro || $0.type == .recap || $0.type == .credits || $0.type == .commercial) }
    }

    private func zone(_ segment: MediaSegment, x: (Double) -> CGFloat, shown: Double) -> some View {
        let color = Self.zoneColor(segment.type)
        let left = x(segment.start)
        let span = max(1, x(segment.end) - left)
        let played = CGFloat(min(max((shown - segment.start) / max(segment.end - segment.start, 0.001), 0), 1))
        return HStack(spacing: 0) {
            Rectangle().fill(color.opacity(0.42)).frame(width: span * played)
            Rectangle().fill(color.opacity(0.85))
        }
        .frame(width: span)
        .offset(x: left)
        .allowsHitTesting(false)
    }

    private var thumbWidth: CGFloat { 200 }
    private var tooltipWidth: CGFloat { trickplay == nil ? 130 : thumbWidth + 10 }
    private var tooltipHeight: CGFloat {
        guard let trickplay else { return 28 }
        return thumbWidth * CGFloat(trickplay.height / max(trickplay.width, 1)) + 36
    }

    private func tooltip(_ t: Double) -> some View {
        let segment = zones.first { t >= $0.start && t < $0.end }
        return VStack(spacing: 6) {
            if let trickplay {
                TrickplayThumbnail(trickplay: trickplay, time: t, width: thumbWidth)
            }
            HStack(spacing: 8) {
                if let segment {
                    HStack(spacing: 5) {
                        Circle().frame(width: 7, height: 7)
                        Text(Self.zoneName(segment.type))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Self.zoneColor(segment.type))
                }
                Text(Format.clock(t))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            .padding(.bottom, trickplay == nil ? 0 : 2)
        }
        .padding(5)
        .padding(.horizontal, trickplay == nil ? 4 : 0)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.85)))
    }

    static func zoneName(_ type: SegmentType) -> String {
        switch type {
        case .intro: "Intro"
        case .recap: "Sammendrag"
        case .credits: "Rulletekst"
        case .preview: "Forhåndsvisning"
        case .commercial: "Reklame"
        }
    }
}

// MARK: - Avspillingsinnstillinger

/// Full-width translucent grey panel above the bottom bar: a centred uppercase title and a two-column form
/// (grey uppercase labels right-aligned, gold values left-aligned; ▾ marks a choice).
struct MacPlaybackSettingsPanel: View {
    @Environment(AppModel.self) private var model
    let controller: PlayerController

    private static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    var body: some View {
        VStack(spacing: 16) {
            Text("AVSPILLINGSINNSTILLINGER")
                .font(.system(size: 13, weight: .heavy))
                .tracking(1.2)
                .foregroundStyle(.white)
            VStack(spacing: 8) {
                if !controller.isOffline {
                    row("Kvalitet") {
                        choice(qualityLabel) {
                            ForEach(model.qualities) { quality in
                                option(quality.label, selected: controller.quality == quality.id) { controller.selectQuality(quality.id) }
                            }
                        }
                    }
                }
                row("Avspillingshastighet") {
                    choice(controller.playbackRate == 1 ? "1× (normal)" : Format.rate(controller.playbackRate)) {
                        ForEach(Self.rates, id: \.self) { rate in
                            option(rate == 1 ? "1× (normal)" : Format.rate(rate), selected: controller.playbackRate == rate) {
                                controller.setPlaybackRate(rate)
                            }
                        }
                    }
                }
                row("Lydspor", disabled: controller.audioTracks.isEmpty || controller.isOffline) {
                    if controller.audioTracks.isEmpty {
                        value("Ingen lydspor")
                    } else {
                        choice(audioLabel) {
                            ForEach(controller.audioTracks) { track in
                                option(track.displayName, selected: controller.selectedAudioIndex == track.index) { controller.selectAudio(track.index) }
                            }
                        }
                        .disabled(controller.isOffline)
                    }
                }
                row("Undertekster") {
                    choice(controller.selectedSubtitle?.displayName ?? "Av") {
                        option("Av", selected: controller.selectedSubtitle == nil) { controller.selectSubtitle(nil) }
                        ForEach(controller.subtitleTracks) { track in
                            option(track.displayName, selected: controller.selectedSubtitle?.id == track.id) { controller.selectSubtitle(track) }
                        }
                    }
                }
                row("Forskyvning", disabled: !textSubtitle) {
                    HStack(spacing: 4) {
                        step("−1", -1)
                        step("−0,1", -0.1)
                        Button { controller.resetSubtitleOffset() } label: {
                            Text(Format.offset(textSubtitle ? controller.subtitleOffset : 0))
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                                .frame(minWidth: 62)
                        }
                        .skjoldPlainButton()
                        .help("Nullstill")
                        step("+0,1", 0.1)
                        step("+1", 1)
                    }
                    .disabled(!textSubtitle)
                }
                if controller.timelineSegments.contains(where: { $0.type == .commercial }) {
                    row("Reklame") {
                        Toggle(isOn: autoSkipCommercials) {
                            Text("Hopp automatisk over reklame")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.accent)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                if controller.currentItemSummary?.type == .episode {
                    row("Automatisk avspilling") {
                        Toggle(isOn: autoPlayNext) {
                            Text("Neste episode")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.accent)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            if controller.selectedSubtitle == nil {
                Text("Slå på undertekster for å endre forskyvningen.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.top, 20)
        .padding(.bottom, 22)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        // Menyflaten i spilleren på web (`--surface-pop` med `--line-strong` øverst), uten glass
        .background(WebUI.surfacePop)
        .overlay(alignment: .top) { Rectangle().fill(WebUI.lineStrong).frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }

    private var textSubtitle: Bool { controller.selectedSubtitle?.textBased == true }

    private var autoSkipCommercials: Binding<Bool> {
        Binding(
            get: { model.preferences.autoSkipCommercials },
            set: { on in model.updatePreferences { $0.autoSkipCommercials = on } }
        )
    }

    private var autoPlayNext: Binding<Bool> {
        Binding(
            get: { model.preferences.autoPlayNext },
            set: { on in model.updatePreferences { $0.autoPlayNext = on } }
        )
    }

    private var qualityLabel: String {
        model.qualities.first(where: { $0.id == controller.quality })?.label ?? "Opprinnelig"
    }

    private var audioLabel: String {
        controller.audioTracks.first(where: { $0.index == controller.selectedAudioIndex })?.displayName
            ?? controller.audioTracks.first?.displayName ?? ""
    }

    private func row<Content: View>(_ label: String, disabled: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 18) {
            Text(label.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 26)
        .opacity(disabled ? 0.38 : 1)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.accent)
    }

    /// Gold value with a small ▾ that opens a menu of choices.
    private func choice<Items: View>(_ current: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 5) {
                Text(current)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .heavy))
            }
            .foregroundStyle(Theme.accent)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private func option(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private func step(_ title: String, _ delta: Double) -> some View {
        Button { controller.adjustSubtitleOffset(by: delta) } label: {
            Text(title)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(minWidth: 34, minHeight: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.12)))
        }
        .skjoldPlainButton()
        .accessibilityLabel("\(title) sekund")
    }
}

// MARK: - «Mer»

enum MacPlayerMoreAction { case close, search }

/// The ⋮ menu: AirPlay, Bilde i bilde, Søk etter undertekster, Lagre forskyvning and Avspillingsinfo.
struct MacPlayerMoreMenu: View {
    let controller: PlayerController
    let pip: MacPictureInPicture
    let onAction: (MacPlayerMoreAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                MacAirPlayButton(player: controller.player)
                    .frame(width: 22, height: 22)
                Text("AirPlay")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .help("Spill av på en Apple TV eller AirPlay-TV")
            if pip.isSupported {
                item("pip.enter", "Bilde i bilde") {
                    pip.toggle()
                    onAction(.close)
                }
            }
            Divider().padding(.vertical, 4)
            if !controller.isOffline {
                item("magnifyingglass", "Søk etter undertekster …") { onAction(.search) }
            }
            if controller.selectedSubtitle?.textBased == true, !controller.isOffline, controller.subtitleOffset != 0 {
                item("square.and.arrow.down", "Lagre forskyvning på serveren") {
                    controller.saveSubtitleOffset()
                    onAction(.close)
                }
            }
            if controller.info != nil || controller.isOffline {
                Divider().padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text("AVSPILLINGSINFO")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(controller.isOffline ? "Nedlastet fil" : (controller.info?.methodLabel ?? ""))
                        .font(.callout)
                    ForEach(controller.info?.transcodeReasons ?? [], id: \.self) { reason in
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            }
        }
        .padding(8)
        .frame(width: 280)
    }

    private func item(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 22)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
    }
}

// MARK: - AppKit bridges

/// System AirPlay route picker for this player's video.
struct MacAirPlayButton: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = false
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Layer-backed view whose backing layer is the AVPlayerLayer (no system controls).
final class MacPlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override func makeBackingLayer() -> CALayer {
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
        return playerLayer
    }

    /// Bildet tar aldri imot klikk: klikk og dobbeltklikk går til SwiftUI-lagene over (spill / pause, fullskjerm,
    /// og «åpne spilleren» i minispilleren).
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct MacPlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    var onLayer: (AVPlayerLayer) -> Void

    func makeNSView(context: Context) -> MacPlayerLayerView {
        let view = MacPlayerLayerView()
        view.playerLayer.player = player
        onLayer(view.playerLayer)
        return view
    }

    func updateNSView(_ view: MacPlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

/// Bilde-i-bilde for the player layer (AVPlayerView's own button is gone with the system controls).
@MainActor
final class MacPictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    private var controller: AVPictureInPictureController?
    /// Hovedvinduet, så det kommer fram igjen når bildet går tilbake fra bilde-i-bilde.
    weak var window: NSWindow?
    /// Tilbake fra bilde-i-bilde: den store spilleren vises igjen (MacPlayerHost.expand).
    var onRestore: (@MainActor () -> Void)?

    var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    var isPossible: Bool { controller?.isPictureInPicturePossible == true }
    var isActive: Bool { controller?.isPictureInPictureActive == true }

    func attach(_ layer: AVPlayerLayer) {
        guard controller == nil, isSupported else { return }
        controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() } else { controller.startPictureInPicture() }
    }

    func start() { controller?.startPictureInPicture() }

    /// Spilleren lukkes: bilde-i-bilde stopper også.
    func stop() {
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            window?.makeKeyAndOrderFront(nil)
            onRestore?()
        }
        completionHandler(true)
    }
}

/// Gir SwiftUI vinduet visningen ligger i (MacWebShell: hovedvinduet til spilleren og lenkene i tittelen).
struct MacWindowReader: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
/// `.pbar` på web: koksgrå med en myk gradient – lysere øverst mot tidslinjen, mørkere nederst – og en tynn lys linje
/// øverst. Ingen glass (Mac følger webklienten, eierens beslutning 9.12.2026).
private struct MacPlayerBarBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: Color(.sRGB, red: 44 / 255, green: 44 / 255, blue: 46 / 255, opacity: 0.94), location: 0),
                .init(color: Color(.sRGB, red: 30 / 255, green: 30 / 255, blue: 31 / 255, opacity: 0.94), location: 0.55),
                .init(color: Color(.sRGB, red: 22 / 255, green: 22 / 255, blue: 23 / 255, opacity: 0.96), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0)],
                           center: .topLeading, startRadius: 0, endRadius: 420)
        }
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
    }
}
#endif
