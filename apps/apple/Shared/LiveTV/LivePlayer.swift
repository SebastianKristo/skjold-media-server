#if os(iOS) || os(tvOS)
import AVFoundation
import SwiftUI
import UIKit

// Direkte-TV-spilleren på iPhone, iPad og Apple TV – som web (web/src/player/LivePlayer.tsx):
// • Kanaler med H.264 + AAC spilles direkte via Skjold (`direct: true` → `directPlay.url`; AVPlayer klarer HLS, MPEG-TS
//   og AES-128 selv). Feiler det, eller kommer det ikke bilde innen 8 s, spør spilleren på nytt med `direct: false` og
//   grunnen (`fallbackReason`), og Jellyfin åpner strømmen.
// • Ingen tidslinje å spole i: «DIREKTE»-merke, pause og «Til direkte», programmets fremdrift.
// • Kanal opp/ned: sveip opp/ned på telefonen og iPad, opp/ned på fjernkontrollen (Apple TV).
// • Infolinjen: kanallogo, programmet, tiden og neste program. «Ta opp» og «Nå på TV» (kanallisten) i kontrollene.

/// Strømmen og kanalbyttet. Én spiller per kanal; den gamle stoppes (og Jellyfin-økten lukkes) før neste åpnes.
@MainActor
@Observable
final class LivePlayerModel {
    private(set) var channels: [LiveChannel]
    private(set) var channelId: String
    private(set) var player: AVPlayer?
    private(set) var loading = true
    private(set) var error: String?
    private(set) var playing = false
    /// Pauset: man ser etter sendingen («Til direkte» vises, merket blir grått).
    private(set) var behind = false
    /// «Ta opp» i spilleren: merket settes med en gang (programId → "program"/"series").
    var recordingMarks: [String: String] = [:]

    private let api: APIClient
    private let quality: String
    @ObservationIgnored private var sessionId: String?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    static let stoppedMessage = "Sendingen stoppet. Kanalen kan være sperret utenfor sitt land, eller ikke sende akkurat nå."
    /// Direkte via Skjold: kommer det ikke bilde innen så lenge, åpner Jellyfin strømmen i stedet.
    static let directPictureSeconds: Double = 8

    init(api: APIClient, quality: String, channelId: String, channels: [LiveChannel]) {
        self.api = api
        self.quality = quality
        self.channelId = channelId
        self.channels = channels
    }

    var channel: LiveChannel? { channels.first { $0.id == channelId } }

    var current: LiveProgram? {
        guard var program = channel?.now else { return nil }
        if let mark = recordingMarks[program.id] { program.recording = mark }
        return program
    }

    var next: LiveProgram? { channel?.next }

    func start() {
        open(channelId)
        // Nå/neste oppdateres jevnlig (nytt program begynner)
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                if self?.channels.isEmpty == false { try? await Task.sleep(for: .seconds(60)) }
                guard let api = self?.api else { return }
                if let list = try? await api.liveChannels(), !list.isEmpty { self?.channels = list }
            }
        }
    }

    func stop() {
        openTask?.cancel()
        refreshTask?.cancel()
        player?.pause()
        player = nil
        endSession()
    }

    /// Neste (+1) eller forrige (−1) kanal, rundt i listen.
    func zap(_ step: Int) {
        guard channels.count > 1 else { return }
        let count = channels.count
        let index = channels.firstIndex { $0.id == channelId } ?? 0
        open(channels[((index + step) % count + count) % count].id)
    }

    func open(_ id: String) {
        openTask?.cancel()
        player?.pause()
        player = nil
        endSession()
        channelId = id
        loading = true
        error = nil
        behind = false
        playing = false
        openTask = Task { [weak self] in await self?.run(id) }
    }

    func togglePlay() {
        guard let player else { return }
        if player.timeControlStatus == .paused {
            player.play()
            playing = true
        } else {
            player.pause()
            playing = false
            behind = true
        }
    }

    /// Tilbake til direktepunktet etter pause.
    func goLive() {
        guard let player else { return }
        if let range = player.currentItem?.seekableTimeRanges.last?.timeRangeValue {
            let end = CMTimeGetSeconds(range.end)
            if end.isFinite { player.seek(to: CMTime(seconds: max(0, end - 3), preferredTimescale: 600)) }
        }
        player.play()
        behind = false
        playing = true
    }

    // MARK: Strømmen

    private func run(_ id: String) async {
        do {
            let first = try await api.livePlayback(channelId: id, quality: quality, direct: true)
            guard !Task.isCancelled else { return discard(first) }
            attach(first)
            if first.isDirect, let reason = await waitForPicture(seconds: Self.directPictureSeconds) {
                guard !Task.isCancelled else { return }
                // Direkte via Skjold feilet: Jellyfin
                player?.pause()
                player = nil
                let second = try await api.livePlayback(channelId: id, quality: quality, direct: false, fallbackReason: reason)
                guard !Task.isCancelled else { return discard(second) }
                attach(second)
                // Jellyfin starter ffmpeg – første segment kan ta litt tid
                if await waitForPicture(seconds: 90) != nil {
                    if !Task.isCancelled { fail(Self.stoppedMessage) }
                    return
                }
            } else if !first.isDirect, await waitForPicture(seconds: 90) != nil {
                if !Task.isCancelled { fail(Self.stoppedMessage) }
                return
            }
            // Følger avspillingen: venter på data, spiller, eller stoppet sendingen?
            while !Task.isCancelled, let player {
                if player.currentItem?.status == .failed {
                    fail(Self.stoppedMessage)
                    return
                }
                loading = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                playing = player.timeControlStatus != .paused
                try? await Task.sleep(for: .milliseconds(400))
            }
        } catch {
            if !Task.isCancelled, !(error is CancellationError) { fail(error.localizedDescription) }
        }
    }

    private func fail(_ message: String) {
        error = message
        loading = false
        player?.pause()
    }

    private func attach(_ playback: LivePlayback) {
        sessionId = playback.sessionId
        guard let url = api.mediaURL(playback.url) else {
            fail("Ugyldig adresse til strømmen.")
            return
        }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        player.play()
        self.player = player
    }

    private func discard(_ playback: LivePlayback) {
        if let sid = playback.sessionId {
            let api = self.api
            Task { try? await api.stopHLS(sid) }
        }
    }

    private func endSession() {
        guard let sid = sessionId else { return }
        sessionId = nil
        let api = self.api
        Task { try? await api.stopHLS(sid) }
    }

    /// nil når bildet kom; ellers grunnen (spilleren feilet, eller ikke noe bilde i tide).
    private func waitForPicture(seconds: Double) async -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if Task.isCancelled { return nil }
            guard let item = player?.currentItem else { return "ingen spiller" }
            if item.status == .failed {
                return "AVPlayer: \(item.error?.localizedDescription ?? "ukjent feil")"
            }
            if item.status == .readyToPlay, item.presentationSize != .zero {
                loading = false
                playing = true
                return nil
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return "ingen bilde etter \(Int(seconds)) s"
    }
}

// MARK: - Bildeflaten

final class LiveVideoUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// AVPlayerLayer uten systemets kontroller – Skjold tegner sine egne over.
struct LiveVideoSurface: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> LiveVideoUIView {
        let view = LiveVideoUIView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: LiveVideoUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

// MARK: - Spilleren

/// Spilleren i full skjerm. Åpnes med `.fullScreenCover(item:)` og en `LivePlayRequest`.
struct LivePlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var player: LivePlayerModel
    @State private var controls = true
    @State private var guide = false
    @State private var recordSheet = false
    @State private var hideTask: Task<Void, Never>?
    @State private var now = Date()
    #if os(tvOS)
    @FocusState private var focus: LiveFocus?
    #endif

    init(channelId: String, channels: [LiveChannel], api: APIClient, quality: String) {
        _player = State(initialValue: LivePlayerModel(api: api, quality: quality, channelId: channelId, channels: channels))
    }

    private var showChrome: Bool { (controls || player.behind || player.error != nil) && !guideCovers }

    /// På Apple TV dekker kanallisten kontrollene (fokus skal bare være ett sted).
    private var guideCovers: Bool {
        #if os(tvOS)
        guide
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LiveVideoSurface(player: player.player)
                .ignoresSafeArea()
            AnyView(input)
            if player.loading && player.error == nil {
                AnyView(spinner).allowsHitTesting(false)
            }
            AnyView(chrome)
                .opacity(showChrome ? 1 : 0)
                .allowsHitTesting(showChrome)
                .disabled(!showChrome)
                .animation(.easeInOut(duration: 0.25), value: showChrome)
            if guide {
                AnyView(guidePanel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let error = player.error {
                AnyView(errorCard(error))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: guide)
        .preferredColorScheme(.dark)
        #if os(iOS)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        #endif
        .task {
            player.start()
            poke()
            #if os(tvOS)
            // Fokus på ⏯ (ikke forrige kanal) når spilleren åpnes
            try? await Task.sleep(for: .milliseconds(200))
            if showChrome { focus = .control("play") }
            #endif
        }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onDisappear {
            hideTask?.cancel()
            player.stop()
        }
        // Når bildet kommer (ny kanal): infolinjen vises noen sekunder, som på en TV-boks
        .onChange(of: player.loading) { _, loading in
            if !loading, player.error == nil { poke() }
        }
        .sheet(isPresented: $recordSheet) {
            if let program = player.current {
                LiveRecordSheet(program: program) { changed in
                    if let mark = changed.recording { player.recordingMarks[changed.id] = mark }
                }
                .environment(model)
            }
        }
        #if os(tvOS)
        .onPlayPauseCommand {
            player.togglePlay()
            poke()
        }
        .onExitCommand {
            if guide {
                guide = false
                focus = .catcher
            } else if controls, player.error == nil, !player.behind {
                hideChrome()
            } else {
                dismiss()
            }
        }
        .onChange(of: showChrome) { _, shown in
            focus = shown ? .control("play") : .catcher
        }
        #endif
    }

    // MARK: Inndata

    @ViewBuilder
    private var input: some View {
        #if os(iOS)
        // Trykk viser/skjuler kontrollene; sveip opp/ned bytter kanal (opp = neste, som ↑ på web)
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onTapGesture {
                if guide { guide = false } else if controls { hideChrome() } else { poke() }
            }
            .gesture(
                DragGesture(minimumDistance: 24).onEnded { value in
                    let dy = value.translation.height
                    guard abs(dy) > 60, abs(dy) > abs(value.translation.width) * 1.4 else { return }
                    player.zap(dy < 0 ? 1 : -1)
                    poke()
                }
            )
        #else
        // Apple TV: en usynlig, fokuserbar flate tar fjernkontrollen når kontrollene er skjult.
        // Opp/ned bytter kanal, klikk (eller venstre/høyre) viser kontrollene.
        Button { poke() } label: {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(LiveInvisibleButtonStyle())
        .focused($focus, equals: .catcher)
        .disabled(showChrome || guide)
        .onMoveCommand { direction in
            switch direction {
            case .up: player.zap(1)
            case .down: player.zap(-1)
            default: poke()
            }
        }
        .defaultFocus($focus, .catcher)
        .ignoresSafeArea()
        #endif
    }

    private func poke() {
        controls = true
        hideTask?.cancel()
        // Testkroken `-SkjoldOpen livetv:spill`: kontrollene blir stående, så skjermbildet viser dem
        if LaunchHook.liveTVRequest == "spill" { return }
        hideTask = Task {
            #if os(tvOS)
            try? await Task.sleep(for: .seconds(5))
            #else
            try? await Task.sleep(for: .seconds(3))
            #endif
            guard !Task.isCancelled, !recordSheet else { return }
            controls = false
        }
    }

    private func hideChrome() {
        hideTask?.cancel()
        controls = false
    }

    // MARK: Mål

    #if os(tvOS)
    private let chipHeight: CGFloat = 60
    private let titleSize: CGFloat = 46
    private let lineSize: CGFloat = 27
    private let margin: CGFloat = 80
    #else
    private var chipHeight: CGFloat { PhoneMetrics.regular ? 34 : 28 }
    private var titleSize: CGFloat { PhoneMetrics.regular ? 26 : 21 }
    private var lineSize: CGFloat { PhoneMetrics.regular ? 15 : 13.5 }
    private var margin: CGFloat { PhoneMetrics.regular ? 32 : 18 }
    #endif

    // MARK: Kontrollene

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .background {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.7), location: 0),
                .init(color: .clear, location: 0.25),
                .init(color: .clear, location: 0.55),
                .init(color: .black.opacity(0.85), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        #if os(tvOS)
        .onMoveCommand { direction in
            switch direction {
            case .up: player.zap(1)
            case .down: player.zap(-1)
            default: break
            }
            poke()
        }
        #endif
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            #if os(iOS)
            GlassIconButton(systemImage: "chevron.down", label: "Lukk direkte-TV", size: 42) { dismiss() }
            #endif
            if let channel = player.channel {
                LiveChannelChip(chip: channel.chip, height: chipHeight)
                Text(channel.numberedName)
                    .font(.sora(lineSize + 3, .semibold))
                    .lineLimit(1)
            } else {
                Text("Direkte-TV").font(.sora(lineSize + 3, .semibold))
            }
            LiveBadge(behind: player.behind, size: lineSize * 0.75)
            if let geo = player.channel?.geoLabel { LivePill(text: geo, size: lineSize * 0.75) }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, margin)
        .padding(.top, 12)
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Programmets fremdrift – ikke en tidslinje man kan spole i
            LiveProgressBar(value: player.current?.progress(at: now) ?? 0, height: chipHeight > 40 ? 6 : 4)
                .accessibilityLabel("Programmets fremdrift")
            #if os(tvOS)
            HStack(alignment: .bottom, spacing: 30) {
                info
                Spacer(minLength: 8)
                buttons
            }
            #else
            // Smal skjerm (iPhone på høykant): knappene under teksten
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 20) {
                    info
                    Spacer(minLength: 8)
                    buttons
                }
                VStack(alignment: .leading, spacing: 14) {
                    info
                    buttons
                }
            }
            #endif
        }
        .foregroundStyle(.white)
        .padding(.horizontal, margin)
        .padding(.bottom, margin * 0.6)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(player.current?.title ?? player.channel?.name ?? "")
                .font(.sora(titleSize, .semibold))
                .lineLimit(2)
            Text(currentLine)
                .font(.system(size: lineSize, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            if let next = player.next {
                Text("Neste \(LiveTime.clock(next.start)): \(next.title)")
                    .font(.system(size: lineSize, weight: .regular))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
    }

    private var currentLine: String {
        guard let current = player.current else { return "Ingen programinformasjon" }
        return [current.span, current.episodeTitle].compactMap { $0 }.joined(separator: " · ")
    }

    private var canRecord: Bool {
        guard let current = player.current else { return false }
        return model.canRecordLiveTV && current.canRecord(isKid: model.user?.isKid == true)
    }

    @ViewBuilder
    private var buttons: some View {
        let many = player.channels.count > 1
        GlassGroup(spacing: 14) {
            HStack(spacing: 12) {
                control("prev", "chevron.down", "Forrige kanal", enabled: many) { player.zap(-1) }
                control("play", player.playing ? "pause.fill" : "play.fill", player.playing ? "Pause" : "Spill av", big: true) {
                    player.togglePlay()
                }
                control("next", "chevron.up", "Neste kanal", enabled: many) { player.zap(1) }
                if player.behind {
                    liveButton
                }
                if canRecord {
                    control("rec", player.current?.recording != nil ? "record.circle.fill" : "record.circle",
                            player.current?.recording != nil ? "Tas opp" : "Ta opp",
                            tint: player.current?.recording != nil ? LiveColor.live : nil) { recordSheet = true }
                }
                control("guide", "list.bullet", "Nå på TV") {
                    guide.toggle()
                    #if os(tvOS)
                    if guide { focus = .channel(player.channelId) }
                    #endif
                }
            }
        }
    }

    @ViewBuilder
    private var liveButton: some View {
        #if os(tvOS)
        Button { player.goLive(); poke() } label: {
            Text("Til direkte").font(.system(size: 26, weight: .semibold))
        }
        .buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 24))
        .focused($focus, equals: .control("live"))
        #else
        Button { player.goLive(); poke() } label: {
            Text("Til direkte")
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .skjoldGlass(in: Capsule(), tint: LiveColor.live.opacity(0.85), interactive: true)
        }
        .skjoldPlainButton()
        .accessibilityHint("Hopp til direktesendingen")
        #endif
    }

    @ViewBuilder
    private func control(_ key: String, _ symbol: String, _ label: String, big: Bool = false, enabled: Bool = true,
                         tint: Color? = nil, action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        Button {
            action()
            poke()
        } label: {
            if let tint {
                Image(systemName: symbol).foregroundStyle(tint)
            } else {
                Image(systemName: symbol)
            }
        }
        .buttonStyle(TVCircleButtonStyle(size: big ? 88 : 70))
        .focused($focus, equals: .control(key))
        .disabled(!enabled)
        .accessibilityLabel(label)
        #else
        Button {
            action()
            poke()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: (big ? 54 : 42) * 0.4, weight: .semibold))
                .foregroundStyle(tint ?? Color.white)
                .frame(width: big ? 54 : 42, height: big ? 54 : 42)
                .contentShape(Circle())
                .skjoldGlass(.clear, in: Circle(), interactive: true)
        }
        .skjoldPlainButton()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
        #endif
    }

    // MARK: Lasting og feil

    private var spinner: some View {
        VStack(spacing: 14) {
            ProgressView()
                .largeControlSize()
                .tint(.white)
            Text(player.channel.map { "Åpner \($0.name)" } ?? "Åpner kanalen")
                .font(.system(size: lineSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kan ikke vise kanalen")
                .font(.sora(titleSize * 0.85, .semibold))
            Text(message)
                .font(.system(size: lineSize))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                #if os(tvOS)
                Button("Tilbake") { dismiss() }.buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 24))
                if player.channels.count > 1 {
                    Button("Neste kanal") { player.zap(1) }.buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 24))
                }
                #else
                Button("Tilbake") { dismiss() }.skjoldSecondaryButton()
                if player.channels.count > 1 {
                    Button("Neste kanal") { player.zap(1) }.skjoldSecondaryButton()
                }
                #endif
            }
        }
        .foregroundStyle(.white)
        .padding(margin * 0.8)
        .frame(maxWidth: chipHeight > 40 ? 900 : 420, alignment: .leading)
        .skjoldGlass(cornerRadius: 24)
        .padding(margin)
    }

    // MARK: Nå på TV (kanallisten)

    private var guidePanel: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Nå på TV").font(.sora(lineSize + 4, .semibold))
                    Spacer()
                    #if os(iOS)
                    GlassIconButton(systemImage: "xmark", label: "Lukk kanallisten", size: 34) { guide = false }
                    #endif
                }
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(player.channels) { channel in
                                guideRow(channel).id(channel.id)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .onAppear { proxy.scrollTo(player.channelId, anchor: .center) }
                }
            }
            .foregroundStyle(.white)
            .padding(chipHeight > 40 ? 30 : 16)
            .frame(width: chipHeight > 40 ? 620 : 340)
            .frame(maxHeight: .infinity)
            .skjoldGlass(cornerRadius: chipHeight > 40 ? 36 : 24)
            .padding(chipHeight > 40 ? 40 : 12)
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func guideRow(_ channel: LiveChannel) -> some View {
        let isCurrent = channel.id == player.channelId
        return Button {
            player.open(channel.id)
            #if os(tvOS)
            guide = false
            #endif
        } label: {
            HStack(spacing: 12) {
                Text(channel.number.map(String.init) ?? "")
                    .font(.system(size: lineSize * 0.85, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: lineSize * 1.6, alignment: .trailing)
                LiveChannelChip(chip: channel.chip, height: chipHeight * 0.9)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.now?.title ?? channel.name)
                        .font(.system(size: lineSize, weight: .semibold))
                        .lineLimit(1)
                    Text(channel.now.map { "\(channel.name) · \($0.span)" } ?? channel.name)
                        .font(.system(size: lineSize * 0.85))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    LiveProgressBar(value: channel.now?.progress(at: now) ?? 0, height: 3)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isCurrent ? Color.white.opacity(0.14) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        #if os(tvOS)
        .buttonStyle(LiveRowButtonStyle())
        .focused($focus, equals: .channel(channel.id))
        #else
        .skjoldPlainButton()
        #endif
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// Fokusmålene i spilleren på Apple TV.
enum LiveFocus: Hashable {
    case catcher
    case control(String)
    case channel(String)
}

/// Knapp uten egen tegning (flaten som tar fjernkontrollen i spilleren).
struct LiveInvisibleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
    }
}

/// Rad i en liste på TV: hvit med svart tekst i fokus, ellers som den er.
struct LiveRowButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let cornerRadius: CGFloat
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isFocused ? Color.white : Color.clear)
                }
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.03 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 14, y: 8)
                .animation(.spring(duration: 0.22), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}
#endif
