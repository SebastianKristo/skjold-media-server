import Foundation
import AVFoundation
import CoreMedia
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Platform-independent playback logic around AVPlayer:
/// POST /playback with a device profile, resume, intro/recap skip, credits → next episode countdown,
/// side-loaded WebVTT subtitles rendered by our own overlay (with offset), audio/quality switching
/// (re-requests playback at the current position), progress reports every 10 s + pause/stop,
/// offline playback of downloaded files.
/// AirPlay: external playback is allowed; while it is active the stream is requested as HLS with the subtitles inside
/// (`castTarget: "airplay"`, `subtitleDelivery: "hls"`) because the TV can't see our overlay, and up-next keeps going
/// on the TV (the AVPlayer item is replaced, the route stays). iPhone/iPad publish Now Playing + remote commands.
@MainActor
@Observable
final class PlayerController {
    // MARK: Observable state

    private(set) var title = ""
    private(set) var subtitleLine: String?
    private(set) var isLoading = true
    private(set) var errorMessage: String?
    private(set) var statusMessage: String?
    private(set) var isPaused = true
    private(set) var isOffline = false
    private(set) var info: PlaybackInfo?
    private(set) var audioTracks: [AudioTrack] = []
    private(set) var subtitleTracks: [SubtitleTrack] = []
    private(set) var selectedAudioIndex: Int?
    private(set) var selectedSubtitle: SubtitleTrack?
    private(set) var quality: String
    private(set) var subtitleOffset: Double = 0
    private(set) var currentSubtitleText: String?
    private(set) var activeSkipSegment: MediaSegment?
    /// Set while inside the credits and a next episode exists.
    private(set) var nextEpisode: ItemSummary?
    /// Seconds until autoplay of `nextEpisode` (nil = no autoplay).
    private(set) var nextCountdown: Int?
    /// Tre episoder har startet av seg selv på rad: kortet viser bare «Spill av neste», og videoen stopper på slutten
    /// (se AutoNextChain).
    private(set) var nextWaitsForUser = false
    /// iPhone/iPad (som Plex): helsiden «Etter avspilling» (PostPlayView.swift) er åpen – «Nettopp avspilt», «Neste»
    /// med nedtelling og «På dekk». nil når den er lukket.
    private(set) var postPlay: PostPlayContent?
    /// Big title in the custom player (episode title / movie title) and the line under it
    /// ("S3 • E1 • Serie • 39 minutter").
    private(set) var headline = ""
    private(set) var detailLine: String?
    /// AirPlay (or another external screen) is playing the video – show «Spilles på …» instead of the picture.
    private(set) var isExternalPlaybackActive = false
    /// Name of the AirPlay receiver, e.g. «Stue» (nil when unknown).
    private(set) var externalDeviceName: String?

    /// The controller that is playing right now (Chromecast hand-over takes over from it).
    static weak var active: PlayerController?

    /// Artwork for «Spilles på …», lock screen and Cast hand-over (episode still / backdrop).
    var artworkPath: String? {
        guard let summary else { return nil }
        return summary.type == .episode ? (summary.thumbUrl ?? summary.backdropUrl ?? summary.posterUrl) : (summary.backdropUrl ?? summary.posterUrl)
    }
    var posterPath: String? { summary?.posterUrl ?? summary?.thumbUrl }
    var currentItemSummary: ItemSummary? { summary }

    /// Total length in seconds (0 until known).
    var totalDuration: Double { duration }
    /// True when a following episode is known (enables the "next" transport button). In «Se sammen» only the host
    /// moves on – members follow.
    var hasNextEpisode: Bool { nextCandidate != nil && partySync?.follower != true }
    /// Intro / recap / credits – coloured stretches on the timeline (the same data the skip button uses).
    var timelineSegments: [MediaSegment] { segments }
    /// The episode before this one in the same season («Forrige»; nil for movies, the first episode and offline files).
    private(set) var previousEpisode: ItemSummary?
    /// «Spillekø»: denne episoden, resten av sesongen og neste sesong (tom for filmer). Lastes når episoden starter;
    /// når vi går videre til en episode som står i køen, kuttes den fra den episoden med en gang (ingen blinking).
    private(set) var queue: [ItemSummary] = []
    /// «Avspillingshastighet» (0,5–2). Kept across episodes and stream reloads via `AVPlayer.defaultRate`.
    private(set) var playbackRate: Float = 1
    /// «Se sammen»: the room this player follows (nil = playing on its own). See Party/PartyPlayerSync.swift.
    private(set) var partySync: PartyPlayerSync?

    // MARK: Hooks for the platform UI

    /// Called (main actor) whenever skip / next / track state changes – used to rebuild
    /// AVPlayerViewController contextual actions and transport bar menus.
    @ObservationIgnored var onStateChange: (() -> Void)?
    /// The player should close (finished and nothing to autoplay).
    @ObservationIgnored var onRequestDismiss: (() -> Void)?
    /// Helsiden etter avspilling åpnes / lukkes (iPhone/iPad viser statuslinjen mens den er åpen).
    @ObservationIgnored var onPostPlayChange: ((Bool) -> Void)?
    /// ← / → på tastaturet (iPad): spilleren spoler og viser kontrollene (CustomPlayerView). Settes av spillervisningen.
    @ObservationIgnored var onKeyboardSkip: ((Double) -> Void)?
    /// iPhone/iPad slår på helsiden etter avspilling (eierens ønske 1.12.2026, som Plex): kortet «Neste episode» kommer
    /// uten nedtelling når rulleteksten starter, og de siste ~10 sekundene tar helsiden over med nedtellingen.
    /// Mac og Apple TV lar den være av og beholder kortet med nedtelling.
    @ObservationIgnored var usesPostPlay = false
    /// Bilde-i-bilde: helsiden synes ikke, så kortet og nedtellingen virker som før så lenge det varer.
    @ObservationIgnored var postPlaySuspended = false

    // MARK: Internals

    let model: AppModel
    let player = AVPlayer()
    private let request: PlayRequest
    @ObservationIgnored private(set) var itemId: String
    @ObservationIgnored private var detail: ItemDetail?
    @ObservationIgnored private var summary: ItemSummary?
    #if !os(tvOS)
    @ObservationIgnored private var offlineEntry: OfflineEntry?
    #endif
    @ObservationIgnored private var segments: [MediaSegment] = []
    @ObservationIgnored private var cues: [SubtitleCue] = []
    @ObservationIgnored private var duration: Double = 0
    @ObservationIgnored private(set) var currentTime: Double = 0
    @ObservationIgnored private var pendingSeek: Double?
    /// Startposisjonen elementet ble spolt til før det ble lagt i spilleren (kontrolleres når det er klart).
    @ObservationIgnored private var startSeek: Double?
    /// Nytt element som ikke har startet ennå – første `play` skjer når det er klart (og TV-en har byttet modus).
    @ObservationIgnored private var awaitingFirstPlay = false
    /// Apple TV: skjermmodusen byttes mens elementet laster; avspillingen venter på byttet.
    @ObservationIgnored private var displayHold = false
    @ObservationIgnored private var startAfterDisplay = false
    @ObservationIgnored private var displayTask: Task<Void, Never>?
    /// Neste episode er hentet på forhånd (detaljen ligger klar når den starter).
    @ObservationIgnored private var nextPrefetched = false
    @ObservationIgnored private var trickplayPrefetched = false
    // Seeking («chase seek», Apple QA1820): one AVPlayer seek at a time, the newest target wins. Every seek makes
    // AVPlayer cancel its segment request and ask for a new one – over HLS from the server (Jellyfin restarts the
    // transcoder for a far segment) a burst of seeks from scrubbing / double-taps queued up restarts.
    @ObservationIgnored private var seekInFlight = false
    @ObservationIgnored private var chaseTarget: Double?
    @ObservationIgnored private var playAfterSeek = false
    /// Øker for hver spoling og hvert nytt element – svar fra eldre spolinger ignoreres.
    @ObservationIgnored private var seekGeneration = 0
    /// Målet og nøyaktigheten til spolingen som pågår / venter.
    @ObservationIgnored private var inFlightTarget: Double?
    @ObservationIgnored private var chasePrecision: SeekPrecision = .fast
    /// Target of a seek that has not finished yet – shown on the timeline (and reported) instead of the old position.
    @ObservationIgnored private(set) var seekTarget: Double?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var rateObservation: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    @ObservationIgnored private var lastReport = Date.distantPast
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var hasReportedStart = false
    @ObservationIgnored private var autoSkipped: Set<String> = []
    /// Tittelen er sett ferdig (≥ 90 % eller rulleteksten har startet) – brukes av «Slett etter sett».
    @ObservationIgnored private var reachedEnd = false
    @ObservationIgnored private var countdownRemaining: Double?
    @ObservationIgnored private var autoplayCancelled = false
    /// «Lukk» på kortet: skjult til rulleteksten er forbi (eller episoden er ferdig).
    @ObservationIgnored private var nextDismissed = false
    /// Når kortet «Neste episode» kom (Apple TV ignorerer «Spill av» det første sekundet).
    @ObservationIgnored private var nextOfferedAt: Date?
    @ObservationIgnored private var nextCandidate: ItemSummary?
    /// Omtalen av neste episode (hentes sammen med forhåndslastingen; helsiden viser den).
    @ObservationIgnored private var nextOverview: String?
    /// Nedtellingen på helsiden etter avspilling.
    @ObservationIgnored private var postPlayTask: Task<Void, Never>?
    /// Helsiden ble sveipet bort: den kommer ikke igjen før filen er ferdig (eller brukeren spoler tilbake).
    @ObservationIgnored private var postPlayClosed = false
    /// «På dekk» (Fortsett å se + neste episoder fra Hjem); nil til den er hentet.
    @ObservationIgnored private var onDeckItems: [ItemSummary]?
    @ObservationIgnored private var onDeckTask: Task<Void, Never>?
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var lastSignature = ""
    @ObservationIgnored private var started = false
    @ObservationIgnored private var externalObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastNowPlayingUpdate = Date.distantPast
    @ObservationIgnored private var seekStartedAt: Date?
    /// How long the last seek took (an HLS transcode may restart) – «Se sammen» aims that far ahead.
    @ObservationIgnored private(set) var lastSeekDuration: Double = 0.2
    #if os(iOS)
    @ObservationIgnored private let nowPlaying = NowPlayingBridge()
    #endif
    #if os(tvOS)
    /// «Tilpass innhold»: TV-en bytter til filmens bildefrekvens og HDR-format (DisplayModeMatcher.swift).
    @ObservationIgnored private let displayMatcher = DisplayModeMatcher()
    #endif

    // Reserveplan og ny tilkobling. To slags feil skilles: en strøm som aldri startet passet ikke enheten (prøv en
    // tryggere avspillingsmåte), mens en strøm som har spilt og så faller ut har mistet forbindelsen (be om den samme
    // måten igjen fra samme sted – ikke en dårligere).
    /// 0 = vanlig, 1 = HLS i stedet for direkte fil (`noDirectPlay`), 2 = full omkoding (`forceTranscode`).
    @ObservationIgnored private var fallbackLevel = 0
    /// Elementet har spilt (ikke bare lastet) siden det ble valgt.
    @ObservationIgnored private var itemHasPlayed = false
    @ObservationIgnored private var reconnectAttempts = 0
    @ObservationIgnored private var lastRecovery = Date.distantPast
    /// Startposisjonen til gjeldende AVPlayerItem (brukes når strømmen feiler før den har spilt).
    @ObservationIgnored private var itemStartPosition: Double = 0
    /// Gir opp en strøm som ikke er klar etter `startDeadline` sekunder (og prøver neste avspillingsmåte).
    @ObservationIgnored private var startWatchdog: Task<Void, Never>?
    @ObservationIgnored private var failureObserver: NSObjectProtocol?
    /// Elementet som sist feilet – status `.failed` og «failed to play to end» kan komme for samme feil.
    @ObservationIgnored private weak var failedItem: AVPlayerItem?
    @ObservationIgnored private var backgroundObserver: NSObjectProtocol?
    private static let startDeadline: Double = 45
    private static let reconnectDelays: [Double] = [1, 3, 8]

    init(model: AppModel, request: PlayRequest) {
        self.model = model
        self.request = request
        self.itemId = request.itemId
        self.quality = model.preferredQuality
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        // Brukeren startet noe selv fra appen: telleren for «Neste episode» begynner på null.
        model.autoNext.userActed()
        Self.active = self
        configureExternalPlayback()
        #if os(iOS)
        nowPlaying.attach(self)
        #endif
        observeAppLifecycle()
        if let code = request.partyCode, PartySession.shared.code == code {
            let sync = PartyPlayerSync(code: code, controller: self)
            partySync = sync
            sync.start()
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.begin(itemId: self.request.itemId, startPosition: self.request.startPosition)
        }
    }

    /// Stops playback, reports the final position and releases the server session.
    func stop() {
        guard !stopped else { return }
        report(event: "stop", paused: true)
        stopped = true
        partySync?.stop()
        if Self.active === self { Self.active = nil }
        #if os(iOS)
        nowPlaying.detach()
        #endif
        externalObservation?.invalidate()
        externalObservation = nil
        loadTask?.cancel()
        subtitleTask?.cancel()
        displayTask?.cancel()
        postPlayTask?.cancel()
        onDeckTask?.cancel()
        stopRemoteSession()
        removeItemObservers()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        rateObservation?.invalidate()
        rateObservation = nil
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        #if os(tvOS)
        displayMatcher.reset()
        #endif
    }

    private func resetPerItemState() {
        subtitleTask?.cancel()
        cues = []
        currentSubtitleText = nil
        selectedSubtitle = nil
        subtitleOffset = 0
        activeSkipSegment = nil
        nextEpisode = nil
        nextCountdown = nil
        countdownRemaining = nil
        autoplayCancelled = false
        nextDismissed = false
        nextWaitsForUser = false
        nextOfferedAt = nil
        closePostPlayState()
        postPlayClosed = false
        nextOverview = nil
        onDeckTask?.cancel()
        onDeckTask = nil
        onDeckItems = nil
        autoSkipped = []
        reachedEnd = false
        hasReportedStart = false
        nextCandidate = nil
        previousEpisode = nil
        segments = []
        duration = 0
        currentTime = 0
        errorMessage = nil
        info = nil
        detail = nil
        summary = nil
        #if !os(tvOS)
        offlineEntry = nil
        #endif
        isOffline = false
        fallbackLevel = 0
        itemHasPlayed = false
        reconnectAttempts = 0
        nextPrefetched = false
        trickplayPrefetched = false
    }

    private func begin(itemId: String, startPosition: Double?) async {
        resetPerItemState()
        self.itemId = itemId
        trimQueue(to: itemId)
        isLoading = true
        notifyIfChanged()

        #if !os(tvOS)
        if let entry = model.downloads.completedEntry(forItem: itemId), let file = entry.localFileURL {
            startOffline(entry: entry, file: file, startPosition: startPosition)
            return
        }
        #endif

        do {
            let requestedAudio = itemId == request.itemId ? request.audioIndex : nil
            quality = model.preferredQuality
            // Detaljsiden (eller forhåndslastingen av neste episode) har som regel nettopp hentet elementet – da kan
            // avspillingen bestilles med en gang i stedet for etter en ny runde mot serveren.
            if let recent = model.api.recentItem(itemId) {
                useDetail(recent)
                let source = chosenSource(in: recent)
                selectedAudioIndex = Self.audioChoice(requested: requestedAudio, in: source, preferences: model.preferences)
                let start = startPosition ?? (recent.userData.isResumable ? recent.userData.position : 0)
                let playback = try await requestPlayback(start: start, burnSubtitleId: nil, mediaSourceId: source?.id)
                guard !Task.isCancelled else { return }
                apply(playback, startAt: start, initialSelection: true)
                return
            }
            // Ingen fersk detalj: be om elementet og avspillingen samtidig. Serveren finner startposisjonen selv
            // (`resume`, docs/API.md «Playback») og lydsporet etter innstillingene.
            selectedAudioIndex = requestedAudio
            let wantedSource = itemId == request.itemId ? request.mediaSourceId : nil
            let api = model.api
            async let detailCall = api.item(itemId)
            async let playbackCall = requestPlayback(start: startPosition ?? 0, burnSubtitleId: nil, mediaSourceId: wantedSource,
                                                     resumeOnServer: startPosition == nil)
            let (detail, first) = try await (detailCall, playbackCall)
            guard !Task.isCancelled else {
                stopSession(of: first)
                return
            }
            useDetail(detail)
            let source = chosenSource(in: detail)
            // Startposisjonen fra serveren; en eldre server (uten `resume`) eller en posisjon under 30 s gir 0 – da
            // gjelder appens egen regel som før.
            let start = startPosition ?? (first.startPosition > 0 ? first.startPosition
                : (detail.userData.isResumable ? detail.userData.position : 0))
            var playback = first
            let wantedAudio = Self.audioChoice(requested: requestedAudio, in: source, preferences: model.preferences)
            if let wantedAudio, wantedAudio != first.selectedAudioIndex {
                // Serveren valgte et annet lydspor enn appen ville (språkkodene sammenlignes litt ulikt): be på nytt.
                stopSession(of: first)
                selectedAudioIndex = wantedAudio
                playback = try await requestPlayback(start: start, burnSubtitleId: nil, mediaSourceId: first.mediaSourceId)
                guard !Task.isCancelled else { return }
            }
            apply(playback, startAt: start, initialSelection: true)
        } catch is CancellationError {
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            notifyIfChanged()
        }
    }

    private func useDetail(_ detail: ItemDetail) {
        self.detail = detail
        self.summary = detail.summary
        applyTitles(detail.summary)
        loadEpisodeLists(for: detail.summary)
    }

    /// Lydsporet valgt på detaljsiden (hvis det finnes i kilden), ellers etter innstillingene.
    nonisolated static func audioChoice(requested: Int?, in source: MediaSource?, preferences: Preferences) -> Int? {
        let tracks = source?.audioTracks ?? []
        if let requested, tracks.contains(where: { $0.index == requested }) { return requested }
        return chooseAudio(tracks, preferences: preferences)
    }

    /// Avslutter en HLS-økt vi ikke bruker likevel (serveren rydder den ellers bort etter 60 s).
    private func stopSession(of playback: PlaybackInfo) {
        guard playback.isHls, !playback.sessionId.isEmpty else { return }
        let api = model.api
        let sessionId = playback.sessionId
        Task { try? await api.stopHLS(sessionId) }
    }

    /// The version picked on the detail page (only for the item that was asked for), else the first one.
    private func chosenSource(in detail: ItemDetail) -> MediaSource? {
        if itemId == request.itemId, let wanted = request.mediaSourceId,
           let match = detail.mediaSources.first(where: { $0.id == wanted }) {
            return match
        }
        return detail.mediaSources.first
    }

    /// `resumeOnServer`: serveren regner ut startposisjonen fra den lagrede posisjonen (`resume: true`, uten
    /// `startPosition`) – brukes når appen ber om avspillingen før den har elementet.
    private func requestPlayback(start: Double, burnSubtitleId: String?, mediaSourceId: String?,
                                 resumeOnServer: Bool = false) async throws -> PlaybackInfo {
        var body = PlaybackRequest(mediaSourceId: mediaSourceId, quality: quality, startPosition: start,
                                   audioIndex: selectedAudioIndex, subtitleId: burnSubtitleId,
                                   burnSubtitles: burnSubtitleId != nil, device: DeviceProfile.current())
        body.resume = resumeOnServer ? true : nil
        if fallbackLevel >= 1 { body.noDirectPlay = true }
        if fallbackLevel >= 2 { body.forceTranscode = true }
        if isExternalPlaybackActive {
            // AirPlay: HLS (AVPlayer on Apple TV handles it best, no auth headers) with the subtitles inside the stream.
            body.castTarget = "airplay"
            body.subtitleDelivery = "hls"
            body.sameNetwork = model.serverInfo?.isRemote == false ? true : nil
            if body.subtitleId == nil, let selected = selectedSubtitle { body.subtitleId = selected.id }
        }
        return try await model.api.playback(itemId, body)
    }

    private func apply(_ playback: PlaybackInfo, startAt start: Double, initialSelection: Bool) {
        info = playback
        let source = detail.flatMap { chosenSource(in: $0) }
        duration = playback.duration > 0 ? playback.duration : (source?.duration ?? 0)
        segments = playback.segments.isEmpty ? (detail?.segments ?? []) : playback.segments
        audioTracks = playback.audioTracks.isEmpty ? (source?.audioTracks ?? []) : playback.audioTracks
        subtitleTracks = playback.subtitleTracks.isEmpty ? (source?.subtitleTracks ?? []) : playback.subtitleTracks
        if let selected = playback.selectedAudioIndex { selectedAudioIndex = selected }
        quality = playback.quality
        nextCandidate = playback.nextEpisode

        // Lokal forbindelse (ServerRoutes): strømmen får adressen ruten har nå, og AVPlayer beholder den til neste
        // avspilling. Bytter ruten underveis, gjelder det bare nye forespørsler; feiler strømmen, ber recover() om en
        // ny avspilling, og da brukes den nye ruten.
        guard let url = model.api.mediaURL(playback.url) else {
            errorMessage = APIError.invalidURL.localizedDescription
            isLoading = false
            notifyIfChanged()
            return
        }
        let asset = AVURLAsset(url: url)
        #if os(tvOS)
        // «Tilpass innhold»: TV-en bytter modus mens strømmen laster, ikke før den begynner å laste.
        let holdForDisplay = displayMatcher.isEnabled
        replaceItem(asset: asset, start: start, holdForDisplay: holdForDisplay)
        if holdForDisplay { matchDisplay(for: playback, asset: asset) }
        #else
        replaceItem(asset: asset, start: start)
        #endif

        if playback.subtitleBurnedIn, let burnedId = playback.selectedSubtitleId {
            // Image subtitle burned into the video by the server – nothing to render.
            selectedSubtitle = subtitleTracks.first { $0.id == burnedId }
            cues = []
            currentSubtitleText = nil
        } else if initialSelection, itemId == request.itemId, let choice = request.subtitleChoice {
            // Chosen on the detail page ("" = off).
            if !choice.isEmpty, let track = subtitleTracks.first(where: { $0.id == choice }) {
                selectSubtitle(track)
            }
        } else if initialSelection {
            let audioLanguage = audioTracks.first(where: { $0.index == selectedAudioIndex })?.language
                ?? audioTracks.first(where: { $0.default })?.language
            let serverPick = playback.selectedSubtitleId.flatMap { id in subtitleTracks.first { $0.id == id && $0.textBased } }
            if let pick = serverPick ?? Self.chooseSubtitle(subtitleTracks, preferences: model.preferences, audioLanguage: audioLanguage) {
                selectSubtitle(pick)
            }
        }
        // A reload (AirPlay on/off, audio, quality) keeps `selectedSubtitle`; HLS renditions are selected at readyToPlay.
        updateNowPlaying(force: true)
        notifyIfChanged()
    }

    #if !os(tvOS)
    private func startOffline(entry: OfflineEntry, file: URL, startPosition: Double?) {
        isOffline = true
        offlineEntry = entry
        detail = entry.detail
        let item = entry.detail?.summary ?? entry.item
        summary = item
        applyTitles(item)
        let start = startPosition ?? (item.userData.isResumable ? item.userData.position : 0)
        duration = entry.detail?.mediaSources.first?.duration ?? item.runtime ?? 0
        segments = entry.detail?.segments ?? []
        audioTracks = []
        subtitleTracks = entry.subtitles.map(\.track)
        nextCandidate = model.downloads.nextOfflineEpisode(after: item)?.item
        replaceItem(asset: AVURLAsset(url: file), start: start)
        let audioLanguage = entry.detail?.mediaSources.first?.audioTracks.first?.language
        if let pick = Self.chooseSubtitle(subtitleTracks, preferences: model.preferences, audioLanguage: audioLanguage) {
            selectSubtitle(pick)
        }
        notifyIfChanged()
    }
    #endif

    private func applyTitles(_ item: ItemSummary) {
        let minutes = item.runtime.map { "\(Int(($0 / 60).rounded())) minutter" }
        if item.type == .episode {
            title = item.showTitle ?? item.title
            let code = Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber)
            // Generisk navn («Episode 3») gjentas ikke etter koden
            subtitleLine = [code, item.episodeName].compactMap { $0 }.joined(separator: " · ")
            headline = item.title
            let parts: [String?] = [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }, item.showTitle, minutes]
            detailLine = parts.compactMap { $0 }.joined(separator: " • ")
        } else {
            title = item.title
            subtitleLine = item.year.map(String.init)
            headline = item.title
            detailLine = [item.year.map(String.init), item.officialRating, minutes].compactMap { $0 }.joined(separator: " • ")
        }
    }

    // MARK: AVPlayer item

    private func replaceItem(asset: AVURLAsset, start: Double, holdForDisplay: Bool = false) {
        removeItemObservers()
        let item = AVPlayerItem(asset: asset)
        #if os(iOS) || os(tvOS)
        item.externalMetadata = makeExternalMetadata()
        loadArtwork(into: item)
        #endif
        // HLS: begynn med varianten i master-spillelisten i stedet for å måle båndbredden først.
        item.startsOnFirstEligibleVariant = true
        pendingSeek = nil
        itemStartPosition = start
        seekGeneration += 1
        seekInFlight = false
        seekStartedAt = nil
        chaseTarget = nil
        inFlightTarget = nil
        seekTarget = nil
        playAfterSeek = false
        awaitingFirstPlay = true
        displayHold = holdForDisplay
        startAfterDisplay = false
        if start > 1 {
            // Gjenoppta: spol elementet før det legges i spilleren, så første forespørsel gjelder startposisjonen.
            // Ellers henter AVPlayer begynnelsen først og spoler etterpå – over HLS starter serveren da omkodingen
            // to ganger (fra 0 og så fra posisjonen). Uten fullføringsblokk: AVPlayerItem tar bare imot en når det er klart.
            item.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: SeekPrecision.resume.before,
                      toleranceAfter: SeekPrecision.resume.after, completionHandler: nil)
            startSeek = start
            seekTarget = start
            currentTime = start
        } else {
            startSeek = nil
        }

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.itemStatusChanged() }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.itemDidEnd()
            }
        }
        // Strømmen faller ut midt i avspillingen (nett, serveren startet på nytt, økten ryddet bort mens appen sov).
        failureObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                                 object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let failed = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.handlePlaybackFailure(error, item: failed) }
        }
        player.replaceCurrentItem(with: item)
        armStartWatchdog(for: item)

        if timeObserver == nil {
            let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                let seconds = time.seconds
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.tick(seconds)
                }
            }
        }
        if rateObservation == nil {
            rateObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
                let paused = player.timeControlStatus == .paused
                Task { @MainActor in self?.playbackStateChanged(paused: paused) }
            }
        }
    }

    private func removeItemObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        startWatchdog?.cancel()
        startWatchdog = nil
    }

    private func itemStatusChanged() {
        guard let item = player.currentItem, !stopped else { return }
        switch item.status {
        case .readyToPlay:
            isLoading = false
            startWatchdog?.cancel()
            startWatchdog = nil
            if duration <= 0, item.duration.seconds.isFinite { duration = item.duration.seconds }
            applyLegibleSelection()
            updateNowPlaying(force: true)
            if let target = pendingSeek {
                // A seek the user (or «Se sammen») made while the item was still loading
                pendingSeek = nil
                startSeek = nil
                seekTarget = target
                chaseTarget = target
                playAfterSeek = awaitingFirstPlay
                if !seekInFlight { performChaseSeek() }
            } else if let wanted = startSeek {
                startSeek = nil
                let now = item.currentTime().seconds
                if now.isFinite, abs(now - wanted) <= 10 {
                    seekTarget = nil
                    startPlayback()
                } else {
                    // Den tidlige spolingen ble ikke fulgt: spol nå, som før.
                    seekTarget = wanted
                    chaseTarget = wanted
                    chasePrecision = .resume
                    playAfterSeek = true
                    if !seekInFlight { performChaseSeek() }
                }
            } else if awaitingFirstPlay {
                startPlayback()
            }
            notifyIfChanged()
        case .failed:
            handlePlaybackFailure(item.error, item: item)
        default:
            break
        }
    }

    private func playbackStateChanged(paused: Bool) {
        guard !stopped, paused != isPaused else { return }
        isPaused = paused
        partySync?.localPlayStateChanged(paused: paused)
        updateNowPlaying(force: true)
        if !paused { itemHasPlayed = true }
        if paused {
            report(event: "progress", paused: true)
        } else if !hasReportedStart {
            hasReportedStart = true
            report(event: "start", paused: false)
            prefetchTrickplay()
        }
        notifyIfChanged()
    }

    private func itemDidEnd() {
        report(event: "stop", paused: true)
        if partySync?.follower == true, nextCandidate != nil {
            // «Se sammen»: the host moves the room on; this player follows.
            flash("Venter på at verten går videre …")
            return
        }
        // iPhone/iPad: helsiden etter avspilling (også for filmer og siste episode) – den teller ned eller venter.
        if postPlayActive {
            if postPlay == nil { openPostPlay() }
            return
        }
        // Etter tre episoder på rad av seg selv (AutoNextChain.limit) stopper vi her og venter på «Spill av neste».
        if nextCandidate != nil, model.preferences.autoPlayNext, !autoplayCancelled, !nextWaitsForUser, !model.autoNext.reachedLimit {
            autoAdvance()
        } else if nextCandidate != nil {
            // Kortet blir stående på slutten (også etter «Lukk»), så neste episode er ett trykk unna.
            nextDismissed = false
            updateNextEpisode(max(currentTime, duration), elapsed: 0)
            notifyIfChanged()
        } else {
            onRequestDismiss?()
        }
    }

    // MARK: Periodic tick

    private func tick(_ reported: Double) {
        guard reported.isFinite, !stopped else { return }
        let now = Date()
        let delta = now.timeIntervalSince(lastTick)
        lastTick = now
        // While a seek runs AVPlayer still reports the old position – keep the target so the knob doesn't jump back
        let time = seekTarget ?? reported
        currentTime = time

        if !cues.isEmpty {
            updateSubtitleText()
        }
        updateSkipSegment(time)
        if !reachedEnd, duration > 0 {
            let creditsStart = segments.filter { $0.type == .credits }.map(\.start).max()
            reachedEnd = time >= duration * 0.9 || (creditsStart.map { time >= $0 } ?? false)
        }
        updateNextEpisode(time, elapsed: isPaused ? 0 : min(delta, 1))
        if postPlayActive, onDeckItems == nil, onDeckTask == nil, duration > 0, time >= duration - 90 {
            // «På dekk» hentes litt før slutten, så helsiden er klar når den kommer.
            loadOnDeck()
        }

        if !isPaused, now.timeIntervalSince(lastReport) >= 10 {
            report(event: "progress", paused: false)
        }
        updateNowPlaying(force: false)
        notifyIfChanged()
    }

    private func updateSubtitleText() {
        // On AirPlay the TV shows the subtitles from the HLS stream; our overlay would only be on the phone.
        guard !isExternalPlaybackActive else {
            if currentSubtitleText != nil { currentSubtitleText = nil }
            return
        }
        let text = WebVTTParser.text(at: currentTime - subtitleOffset, in: cues)
        if text != currentSubtitleText { currentSubtitleText = text }
    }

    /// «Hopp over» for en segmenttype: "auto" / "ask" / "off" (brukerens valg, likt i alle klientene).
    private func skipMode(_ type: SegmentType) -> String {
        let p = model.preferences
        switch type {
        case .intro: return p.skipIntro
        case .recap: return p.skipRecap
        case .commercial: return p.skipCommercials
        default: return "off"
        }
    }

    private func updateSkipSegment(_ time: Double) {
        let segment = segments.first {
            ($0.type == .intro || $0.type == .recap || $0.type == .commercial) && skipMode($0.type) != "off"
                && time >= $0.start && time < $0.end - 0.5
        }
        let auto = segment.map { skipMode($0.type) == "auto" } ?? false
        if let segment, auto, !autoSkipped.contains(segment.id), partySync?.follower != true {
            autoSkipped.insert(segment.id)
            skipSegment(to: segment.end)
            flash(segment.type == .intro ? "Intro hoppet over" : segment.type == .commercial ? "Reklame hoppet over" : "Sammendrag hoppet over")
            if activeSkipSegment != nil { activeSkipSegment = nil }
            return
        }
        if segment?.id != activeSkipSegment?.id { activeSkipSegment = segment }
    }

    private func updateNextEpisode(_ time: Double, elapsed: Double) {
        guard let next = nextCandidate, duration > 0, partySync?.follower != true else {
            clearNextOffer()
            return
        }
        // «Rulletekst» = Av: rulleteksten spilles, og neste episode vises først de siste 30 sekundene.
        let creditsMode = model.preferences.skipCredits
        let credits = creditsMode == "off" ? nil : segments.filter { $0.type == .credits }.max { $0.start < $1.start }
        let creditsStart = credits?.start ?? max(duration - 30, duration * 0.96)
        if !nextPrefetched, !isOffline, time >= min(creditsStart, duration - 120) - 60 {
            // Hent neste episode litt før rulleteksten, så den kan bestilles med en gang den skal starte.
            nextPrefetched = true
            let api = model.api
            let current = itemId
            Task { [weak self] in
                let detail = try? await api.item(next.id)
                guard let self, self.itemId == current else { return }
                self.nextOverview = detail?.summary.overview
            }
        }
        guard time >= creditsStart else {
            clearNextOffer()
            autoplayCancelled = false
            nextDismissed = false
            return
        }
        guard !nextDismissed else {
            clearNextOffer()
            return
        }
        if postPlayActive {
            // iPhone/iPad: kortet kommer når rulleteksten starter, uten nedtelling («Spill av» / «Lukk»). De siste
            // ~10 sekundene tar helsiden over (og teller ned).
            guard postPlay == nil else { return }
            // «Rulletekst» = Hopp automatisk: rett videre (ikke etter tre på rad, og ikke når brukeren har sagt nei).
            if credits != nil, creditsMode == "auto", model.preferences.autoPlayNext, !autoplayCancelled,
               !model.autoNext.reachedLimit {
                autoAdvance()
                return
            }
            if nextEpisode == nil {
                nextEpisode = next
                nextOfferedAt = Date()
            }
            if time < duration - Self.postPlayLead - 1 { postPlayClosed = false }
            if time >= duration - Self.postPlayLead, !postPlayClosed { openPostPlay() }
            return
        }
        if nextEpisode == nil {
            nextEpisode = next
            nextOfferedAt = Date()
            // Kortet bestemmer seg når det kommer: nedtelling, eller bare «Spill av neste» etter tre på rad.
            let auto = model.preferences.autoPlayNext && !autoplayCancelled
            nextWaitsForUser = auto && model.autoNext.reachedLimit
            if auto, !nextWaitsForUser {
                // «Rulletekst» = Hopp automatisk: rett videre til neste episode når rulleteksten starter.
                countdownRemaining = credits != nil && creditsMode == "auto" ? 0 : Double(AutoNextChain.countdown)
            }
        }
        if var remaining = countdownRemaining {
            remaining -= elapsed
            countdownRemaining = remaining
            let shown = max(0, Int(remaining.rounded(.up)))
            if nextCountdown != shown { nextCountdown = shown }
            if remaining <= 0 { autoAdvance() }
        }
    }

    private func clearNextOffer() {
        if nextEpisode != nil { nextEpisode = nil }
        if nextCountdown != nil { nextCountdown = nil }
        if nextWaitsForUser { nextWaitsForUser = false }
        countdownRemaining = nil
        nextOfferedAt = nil
    }

    // MARK: User actions

    var skipTitle: String {
        switch activeSkipSegment?.type {
        case .recap: "Hopp over sammendrag"
        case .commercial: "Hopp over reklame"
        default: "Hopp over intro"
        }
    }

    /// Knappen på kortet: «Spill av om 10», «Spill av neste» (etter tre på rad) eller «Spill av nå».
    var nextEpisodeTitle: String {
        if postPlayActive { return "Spill av" }
        if let nextCountdown { return "Spill av om \(nextCountdown)" }
        return nextWaitsForUser ? "Spill av neste" : "Spill av nå"
    }

    /// Hvor langt nedtellingen har kommet (0…1) – fyllet i knappen. nil uten nedtelling.
    var nextCountdownProgress: Double? {
        guard let nextCountdown else { return nil }
        let total = Double(AutoNextChain.countdown)
        return min(1, max(0, (total - Double(nextCountdown)) / total))
    }

    /// Brukeren gjorde noe i spilleren (trykk, tast, knapp på fjernkontrollen): telleren for «Neste episode» nullstilles.
    /// Å bare bevege musen teller ikke.
    func noteUserActivity() {
        model.autoNext.userActed()
    }

    func skipActiveSegment() {
        guard let segment = activeSkipSegment else { return }
        noteUserActivity()
        autoSkipped.insert(segment.id)
        skipSegment(to: segment.end)
        activeSkipSegment = nil
        notifyIfChanged()
    }

    /// The user's (or the host's) seek – in «Se sammen» it goes to the room, or is refused in a «Verten velger» room.
    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        noteUserActivity()
        if let partySync, !partySync.allowsSeek(to: seconds) { return }
        performSeek(to: seconds, precision: .fast)
    }

    /// Hopper over intro / sammendrag: lander aldri før slutten (et nøkkelbilde like etter er greit).
    private func skipSegment(to end: Double) {
        guard end.isFinite else { return }
        if let partySync, !partySync.allowsSeek(to: end) { return }
        performSeek(to: end, precision: .forward)
    }

    /// «Se sammen» follows the room's timeline (not sent back to the room) – exact, the room compares positions.
    func partySeek(to seconds: Double) {
        guard seconds.isFinite else { return }
        performSeek(to: seconds, precision: .exact)
    }

    /// A seek is running or waiting for the item to load.
    var isSeeking: Bool { seekInFlight || pendingSeek != nil || startSeek != nil }

    /// Hvor nøyaktig en spoling må treffe. Litt slingringsmonn lar AVPlayer lande på et nøkkelbilde i nærheten i stedet
    /// for å dekode seg frem til eksakt tid (over HLS: fra starten av segmentet) – merkbart raskere, særlig for 4K.
    enum SeekPrecision {
        /// Brukerens spoling (tidslinje, ±10 s, tastatur, låseskjerm): innen ett sekund.
        case fast
        /// «Hopp over intro»: aldri før slutten av introen, gjerne litt etter.
        case forward
        /// «Se sammen»: eksakt, rommet sammenligner posisjoner.
        case exact
        /// Gjenoppta: gjerne inntil tre sekunder før (litt kontekst), aldri etter.
        case resume

        var before: CMTime {
            switch self {
            case .fast: CMTime(seconds: 1, preferredTimescale: 600)
            case .forward, .exact: .zero
            case .resume: CMTime(seconds: 3, preferredTimescale: 600)
            }
        }

        var after: CMTime {
            switch self {
            case .fast: CMTime(seconds: 1, preferredTimescale: 600)
            case .forward: CMTime(seconds: 2, preferredTimescale: 600)
            case .exact: CMTime(seconds: 0.5, preferredTimescale: 600)
            case .resume: .zero
            }
        }
    }

    private func performSeek(to seconds: Double, precision: SeekPrecision) {
        let target = duration > 1 ? min(max(0, seconds), duration - 0.5) : max(0, seconds)
        seekTarget = target
        currentTime = target
        guard let item = player.currentItem, item.status == .readyToPlay else {
            // Still loading (start, quality / audio switch): seek there when ready instead of to the start position
            pendingSeek = target
            chasePrecision = precision
            notifyIfChanged()
            return
        }
        chaseTarget = target
        chasePrecision = precision
        if !seekInFlight {
            performChaseSeek()
        } else if let running = inFlightTarget, abs(running - target) > 30 {
            // Langt unna spolingen som pågår (dra langt på tidslinjen etter et slipp): ikke vent på et mål vi ikke vil
            // ha lenger. AVPlayer avbryter den gamle (og serveren slipper å omkode et segment ingen skal se).
            performChaseSeek()
        }
    }

    /// Seeks to `chaseTarget`; when a newer target arrived meanwhile, seeks again once this seek has finished.
    private func performChaseSeek() {
        guard let target = chaseTarget else {
            seekInFlight = false
            inFlightTarget = nil
            return
        }
        chaseTarget = nil
        seekInFlight = true
        inFlightTarget = target
        if seekStartedAt == nil { seekStartedAt = Date() }
        seekGeneration += 1
        let generation = seekGeneration
        let precision = chasePrecision
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: precision.before, toleranceAfter: precision.after) { [weak self] _ in
            Task { @MainActor in
                guard let self, generation == self.seekGeneration else { return }
                if self.chaseTarget != nil {
                    self.performChaseSeek()
                    return
                }
                self.seekInFlight = false
                self.inFlightTarget = nil
                self.seekTarget = nil
                if let started = self.seekStartedAt {
                    self.lastSeekDuration = min(5, max(0.1, Date().timeIntervalSince(started)))
                    self.seekStartedAt = nil
                }
                if self.playAfterSeek {
                    self.playAfterSeek = false
                    self.startPlayback()
                }
                self.updateNowPlaying(force: true)
            }
        }
    }

    /// Første start av et nytt element. Direkte fil / remux / nedlastet: spill med en gang det er klart – AVPlayer
    /// venter ellers til den mener bufferen holder til slutten, og går tilbake til å vente hvis den går tom. Omkoding
    /// får vente som vanlig (serveren lager segmentene i sanntid).
    private func startPlayback() {
        guard awaitingFirstPlay else {
            player.play()
            return
        }
        if displayHold {
            startAfterDisplay = true
            return
        }
        awaitingFirstPlay = false
        if isOffline || info?.method != "transcode" {
            player.playImmediately(atRate: player.defaultRate > 0 ? player.defaultRate : 1)
        } else {
            player.play()
        }
    }

    /// Relative skip (lock screen / Control Center / keyboard).
    func skip(by seconds: Double) {
        let upper = duration > 1 ? duration - 1 : currentTime + max(seconds, 0)
        seek(to: min(max(0, currentTime + seconds), upper))
    }

    func play() {
        noteUserActivity()
        if let partySync, !partySync.allowsToggle(wantsPlay: true) { return }
        player.play()
    }

    func pause() {
        noteUserActivity()
        if let partySync, !partySync.allowsToggle(wantsPlay: false) { return }
        player.pause()
    }

    func cancelAutoplay() {
        noteUserActivity()
        autoplayCancelled = true
        countdownRemaining = nil
        nextCountdown = nil
        notifyIfChanged()
    }

    /// «Lukk» på kortet: stopper nedtellingen og skjuler kortet til episoden er ferdig.
    func dismissNextOffer() {
        noteUserActivity()
        // iPhone/iPad: «Lukk» skjuler bare kortet – helsiden kommer når filen er ferdig og teller ned som vanlig.
        if !postPlayActive { autoplayCancelled = true }
        nextDismissed = true
        clearNextOffer()
        notifyIfChanged()
    }

    /// «Spill av nå» / «Spill av neste» (knapper, tastatur, fjernkontroll, låseskjerm): brukeren valgte selv.
    func playNextEpisode() {
        guard let next = nextCandidate else { return }
        noteUserActivity()
        moveToEpisode(next.id)
    }

    /// Knappen på kortet. Apple TV: kortet tar fokus når det kommer, så et trykk det første sekundet (ment for
    /// spilleren) gjør ingenting – neste episode starter ikke ved et uhell.
    func playNextFromCard() {
        #if os(tvOS)
        if let offered = nextOfferedAt, Date().timeIntervalSince(offered) < AutoNextChain.tvPressGuard { return }
        #endif
        playNextEpisode()
    }

    /// Nedtellingen nådde 0: neste episode starter av seg selv (teller med i AutoNextChain).
    private func autoAdvance() {
        guard let next = nextCandidate, partySync?.follower != true else { return }
        model.autoNext.autoAdvanced()
        moveToEpisode(next.id)
    }

    func playPreviousEpisode() {
        guard let previous = previousEpisode else { return }
        noteUserActivity()
        moveToEpisode(previous.id)
    }

    private func moveToEpisode(_ id: String) {
        if partySync?.follower == true {
            flash("Verten velger neste episode i «Se sammen»")
            return
        }
        // «Se sammen»: the host moves the whole room (everybody starts the episode from the beginning).
        let hosting = partySync?.isHost == true && partySync?.active == true
        report(event: "stop", paused: true)
        stopRemoteSession()
        loadTask?.cancel()
        clearNextOffer()
        closePostPlayState()
        if hosting { partySync?.hostMoved(to: id) }
        loadTask = Task { [weak self] in
            await self?.begin(itemId: id, startPosition: hosting ? 0 : nil)
        }
    }

    // MARK: Etter avspilling (iPhone/iPad)

    /// Så mange sekunder før slutt åpnes helsiden etter avspilling.
    static let postPlayLead: Double = 10

    /// Helsiden er slått på og kan vises nå (ikke i bilde-i-bilde og ikke i «Se sammen», der rommet bestemmer).
    private var postPlayActive: Bool { usesPostPlay && !postPlaySuspended && partySync == nil }

    /// Åpner helsiden: videoen settes på pause bak, og «Neste» teller ned hvis autoavspilling gjelder (ikke etter tre
    /// episoder på rad av seg selv, se AutoNextChain – da må brukeren trykke).
    private func openPostPlay() {
        guard let current = summary else {
            onRequestDismiss?()
            return
        }
        let next = nextCandidate
        let auto = next != nil && model.preferences.autoPlayNext && !autoplayCancelled && !model.autoNext.reachedLimit
        // Ikke `pause()`: den teller som at brukeren gjorde noe og ville nullstilt telleren for «tre på rad».
        if player.timeControlStatus != .paused { player.pause() }
        clearNextOffer()
        postPlay = PostPlayContent(justPlayed: current, next: next, nextOverview: nextOverview ?? next?.overview,
                                   countdown: auto ? AutoNextChain.countdown : nil,
                                   onDeck: onDeckItems.map(onDeckFiltered) ?? [])
        onPostPlayChange?(true)
        if onDeckItems == nil { loadOnDeck() }
        if auto { startPostPlayCountdown() }
        notifyIfChanged()
    }

    private func startPostPlayCountdown() {
        postPlayTask?.cancel()
        postPlayTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, var content = self.postPlay, let left = content.countdown else { return }
                if left <= 1 {
                    self.closePostPlayState()
                    self.autoAdvance()
                    return
                }
                content.countdown = left - 1
                self.postPlay = content
            }
        }
    }

    private func closePostPlayState() {
        postPlayTask?.cancel()
        postPlayTask = nil
        if postPlay != nil {
            postPlay = nil
            onPostPlayChange?(false)
        }
    }

    /// Henter «På dekk» fra Hjem: «Fortsett å se» og neste episoder i andre serier.
    private func loadOnDeck() {
        guard onDeckTask == nil else { return }
        let api = model.api
        let current = itemId
        onDeckTask = Task { [weak self] in
            let home = try? await api.home()
            guard let self, !Task.isCancelled, self.itemId == current else { return }
            let items = home.map { $0.continueWatching + $0.nextUp } ?? []
            self.onDeckItems = items
            if var content = self.postPlay {
                content.onDeck = self.onDeckFiltered(items)
                self.postPlay = content
            }
        }
    }

    /// Uten det som nettopp ble spilt, neste episode og resten av samme serie (de står allerede på siden).
    private func onDeckFiltered(_ items: [ItemSummary]) -> [ItemSummary] {
        let skip = Set([itemId, nextCandidate?.id].compactMap { $0 })
        let show = summary?.showId
        var seen = Set<String>()
        var out: [ItemSummary] = []
        for item in items where !skip.contains(item.id) && seen.insert(item.id).inserted {
            if let show, item.showId == show { continue }
            out.append(item)
            if out.count == 12 { break }
        }
        return out
    }

    /// «Neste» på helsiden: spiller neste episode med en gang.
    func playNextFromPostPlay() {
        closePostPlayState()
        playNextEpisode()
    }

    /// «Nettopp avspilt»: samme tittel fra start.
    func replayFromPostPlay() {
        closePostPlayState()
        noteUserActivity()
        autoplayCancelled = false
        nextDismissed = false
        postPlayClosed = false
        seek(to: 0)
        player.play()
        notifyIfChanged()
    }

    /// «På dekk»: spiller en annen tittel (fra der brukeren slapp).
    func playFromPostPlay(_ item: ItemSummary) {
        if item.id == itemId {
            replayFromPostPlay()
            return
        }
        closePostPlayState()
        noteUserActivity()
        moveToEpisode(item.id)
    }

    /// Sveip ned: siden lukkes, og videoen står på pause der den var. Ingen nedtelling senere i denne episoden.
    func closePostPlay() {
        guard postPlay != nil else { return }
        noteUserActivity()
        autoplayCancelled = true
        postPlayClosed = true
        closePostPlayState()
        notifyIfChanged()
    }

    /// «Se sammen»: the room shows another title – open it at the room's position.
    func partyOpen(itemId id: String, at position: Double) {
        guard !stopped else { return }
        report(event: "stop", paused: true)
        stopRemoteSession()
        loadTask?.cancel()
        clearNextOffer()
        loadTask = Task { [weak self] in
            await self?.begin(itemId: id, startPosition: position)
        }
    }

    /// «Slutt å følge» / the room ended: keep playing on our own.
    func partyEnded(_ message: String?) {
        guard let sync = partySync else { return }
        sync.stop()
        partySync = nil
        if let message { flash(message) }
        notifyIfChanged()
    }

    /// The API only names the next episode – look the previous one up among the season's episodes. The same lists
    /// give the «Spillekø»: this episode and the rest of the season, then the next season (like Chromecast's queue).
    private func loadEpisodeLists(for item: ItemSummary) {
        guard item.type == .episode, let seasonId = item.seasonId else {
            queue = []
            return
        }
        let current = item.id
        Task { [weak self] in
            guard let self, let list = try? await self.model.api.children(seasonId), self.itemId == current else { return }
            let episodes = Self.sortedEpisodes(list)
            guard let index = episodes.firstIndex(where: { $0.id == current }) else { return }
            if index > 0 { self.previousEpisode = episodes[index - 1] }
            let upcoming = Array(episodes[index...])
            self.queue = upcoming
            // Neste sesong (etter sesongnummer; spesialepisoder i sesong 0 kommer først i lista).
            guard let showId = item.showId, let seasons = try? await self.model.api.children(showId), self.itemId == current else { return }
            let sorted = seasons.filter { $0.type == .season }.sorted { ($0.seasonNumber ?? 0) < ($1.seasonNumber ?? 0) }
            guard let seasonIndex = sorted.firstIndex(where: { $0.id == seasonId }), seasonIndex + 1 < sorted.count,
                  let next = try? await self.model.api.children(sorted[seasonIndex + 1].id), self.itemId == current else { return }
            self.queue = upcoming + Self.sortedEpisodes(next)
        }
    }

    private nonisolated static func sortedEpisodes(_ list: [ItemSummary]) -> [ItemSummary] {
        list.filter { $0.type == .episode }.sorted { ($0.episodeNumber ?? 0) < ($1.episodeNumber ?? 0) }
    }

    /// Keeps the queue from `id` onwards when we move to an episode in it; anything else (a film, another show) clears it.
    private func trimQueue(to id: String) {
        if let index = queue.firstIndex(where: { $0.id == id }) {
            if index > 0 { queue.removeFirst(index) }
        } else if !queue.isEmpty {
            queue = []
        }
    }

    /// «Spillekø»: start another episode from the queue – the same way as «Neste episode» (also in «Se sammen»).
    func playFromQueue(_ item: ItemSummary) {
        guard item.id != itemId else { return }
        noteUserActivity()
        moveToEpisode(item.id)
    }

    func setPlaybackRate(_ rate: Float) {
        if partySync?.active == true {
            flash("Hastigheten følger rommet i «Se sammen»")
            return
        }
        playbackRate = rate
        player.defaultRate = rate
        if player.timeControlStatus != .paused { player.rate = rate }
        flash("Hastighet \(Format.rate(rate))")
    }

    func togglePlayPause() {
        noteUserActivity()
        let wantsPlay = player.timeControlStatus == .paused
        if let partySync, !partySync.allowsToggle(wantsPlay: wantsPlay) { return }
        if wantsPlay { player.play() } else { player.pause() }
    }

    func selectAudio(_ index: Int) {
        guard !isOffline, index != selectedAudioIndex else { return }
        selectedAudioIndex = index
        reloadPlayback()
    }

    func selectQuality(_ id: String) {
        guard !isOffline, id != quality else { return }
        quality = id
        reloadPlayback()
    }

    func selectSubtitle(_ track: SubtitleTrack?) {
        subtitleTask?.cancel()
        cues = []
        currentSubtitleText = nil
        subtitleOffset = 0
        let wasBurned = info?.subtitleBurnedIn == true

        guard let track else {
            selectedSubtitle = nil
            if wasBurned { reloadPlayback() }
            applyLegibleSelection()
            notifyIfChanged()
            return
        }
        selectedSubtitle = track
        if !track.textBased {
            // Image subtitles (PGS / VobSub) must be burned in by the server.
            if !isOffline { reloadPlayback() }
            notifyIfChanged()
            return
        }
        if wasBurned { reloadPlayback() }
        subtitleTask = Task { [weak self] in
            await self?.loadCues(for: track)
        }
        applyLegibleSelection()
        notifyIfChanged()
    }

    private func loadCues(for track: SubtitleTrack) async {
        var text: String?
        #if !os(tvOS)
        if let entry = offlineEntry, let local = entry.subtitles.first(where: { $0.track.id == track.id }) {
            text = try? String(contentsOf: entry.directory.appendingPathComponent(local.fileName), encoding: .utf8)
        }
        #endif
        if text == nil, !isOffline {
            let path = track.url ?? "/api/subtitles/\(APIClient.pathComponent(track.id)).vtt"
            text = try? await model.api.text(path)
        }
        guard !Task.isCancelled, selectedSubtitle?.id == track.id else { return }
        if let text {
            cues = WebVTTParser.parse(text)
            updateSubtitleText()
        } else {
            flash("Kunne ikke laste undertekstene")
        }
    }

    func adjustSubtitleOffset(by delta: Double) {
        subtitleOffset = ((subtitleOffset + delta) * 10).rounded() / 10
        updateSubtitleText()
        notifyIfChanged()
    }

    func resetSubtitleOffset() {
        subtitleOffset = 0
        updateSubtitleText()
        notifyIfChanged()
    }

    /// Persists the local offset on the server (PATCH /api/subtitles/:id) and reloads the VTT.
    func saveSubtitleOffset() {
        guard let track = selectedSubtitle, !isOffline, subtitleOffset != 0 else { return }
        let newOffsetMs = Int((track.offsetMs + subtitleOffset * 1000).rounded())
        let api = model.api
        Task {
            do {
                try await api.setSubtitleOffset(track.id, offsetMs: newOffsetMs)
                var updated = track
                updated.offsetMs = Double(newOffsetMs)
                if let index = subtitleTracks.firstIndex(where: { $0.id == track.id }) { subtitleTracks[index] = updated }
                selectSubtitle(updated)
                flash("Forskyvningen er lagret")
            } catch {
                flash(error.localizedDescription)
            }
        }
    }

    /// Downloads a subtitle found online and selects it.
    func downloadSubtitle(_ result: SubtitleSearchResult) async throws {
        let track = try await model.api.downloadSubtitle(itemId, result: result)
        subtitleTracks.removeAll { $0.id == track.id }
        subtitleTracks.append(track)
        selectSubtitle(track)
    }

    func searchSubtitles(languages: [String]) async throws -> [SubtitleSearchResult] {
        try await model.api.searchSubtitles(itemId, languages: languages)
    }

    /// Re-requests playback at the current position (audio / quality / burned-in subtitle changes).
    private func reloadPlayback() {
        guard !isOffline, !stopped else { return }
        let position = currentTime
        let burn = selectedSubtitle.flatMap { $0.textBased ? nil : $0.id }
        let mediaSourceId = info?.mediaSourceId ?? detail.flatMap { chosenSource(in: $0) }?.id
        stopRemoteSession()
        isLoading = true
        notifyIfChanged()
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let playback = try await self.requestPlayback(start: position, burnSubtitleId: burn, mediaSourceId: mediaSourceId)
                guard !Task.isCancelled else { return }
                self.apply(playback, startAt: position, initialSelection: false)
            } catch is CancellationError {
            } catch {
                self.isLoading = false
                self.errorMessage = error.localizedDescription
                self.notifyIfChanged()
            }
        }
    }

    // MARK: Feil: reserveplan og ny tilkobling

    /// En strøm som ikke er klar etter `startDeadline` sekunder regnes som feilet (serveren svarer ikke, eller AVPlayer
    /// henger på et format den ikke takler).
    private func armStartWatchdog(for item: AVPlayerItem) {
        startWatchdog?.cancel()
        guard !isOffline else { return }
        startWatchdog = Task { [weak self, weak item] in
            try? await Task.sleep(for: .seconds(Self.startDeadline))
            guard !Task.isCancelled, let self, let item, self.player.currentItem === item, item.status != .readyToPlay else { return }
            self.handlePlaybackFailure(nil, item: item, fallbackMessage: "Strømmen startet ikke.")
        }
    }

    private func handlePlaybackFailure(_ error: Error?, item: AVPlayerItem? = nil, fallbackMessage: String = "Avspillingen feilet.") {
        guard !stopped else { return }
        if let item {
            // Bare gjeldende element, og bare én gang per element.
            guard item === player.currentItem, item !== failedItem else { return }
            failedItem = item
        }
        startWatchdog?.cancel()
        startWatchdog = nil
        let message = error?.localizedDescription ?? fallbackMessage
        guard !isOffline, let info else { return fail(message) }
        if partySync?.follower == true, !itemHasPlayed { return fail(message) }
        if itemHasPlayed {
            // Har spilt: brutt forbindelse. Samme avspillingsmåte på nytt fra der vi var, med økende pause.
            if Date().timeIntervalSince(lastRecovery) > 60 { reconnectAttempts = 0 }
            guard reconnectAttempts < Self.reconnectDelays.count else { return fail(message) }
            let delay = Self.reconnectDelays[reconnectAttempts]
            reconnectAttempts += 1
            flash("Mistet forbindelsen – prøver igjen …")
            recover(at: currentTime, after: delay)
        } else {
            // Startet aldri: formatet passet ikke. Direkte fil → HLS; HLS → full omkoding; så gir vi opp.
            guard fallbackLevel < 2 else { return fail(message) }
            fallbackLevel = info.method == "direct" && fallbackLevel == 0 ? 1 : 2
            flash("Prøver en annen avspillingsmåte …")
            recover(at: itemStartPosition, after: 0)
        }
    }

    /// Ber om ny avspilling (ny serverøkt) fra `position`. Feiler forespørselen, går feilen samme vei som en strømfeil.
    private func recover(at position: Double, after delay: Double) {
        guard !stopped else { return }
        lastRecovery = Date()
        let burn = selectedSubtitle.flatMap { $0.textBased ? nil : $0.id }
        let mediaSourceId = info?.mediaSourceId ?? detail.flatMap { chosenSource(in: $0) }?.id
        stopRemoteSession()
        player.pause()
        isLoading = true
        errorMessage = nil
        notifyIfChanged()
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, !Task.isCancelled, !self.stopped else { return }
            do {
                let playback = try await self.requestPlayback(start: position, burnSubtitleId: burn, mediaSourceId: mediaSourceId)
                guard !Task.isCancelled else { return }
                self.apply(playback, startAt: position, initialSelection: false)
            } catch is CancellationError {
            } catch {
                self.handlePlaybackFailure(error)
            }
        }
    }

    private func fail(_ message: String) {
        isLoading = false
        errorMessage = message
        notifyIfChanged()
    }

    #if os(tvOS)
    /// Apple TV: skjermmodus etter innholdet før første bilde. Strømmen laster mens TV-en bytter (det tar 1–3 s);
    /// avspillingen starter når begge deler er ferdige.
    private func matchDisplay(for playback: PlaybackInfo, asset: AVURLAsset) {
        let source = detail.flatMap { detail in
            detail.mediaSources.first { $0.id == playback.mediaSourceId } ?? chosenSource(in: detail)
        }
        let item = player.currentItem
        displayTask?.cancel()
        displayTask = Task { [weak self] in
            guard let self else { return }
            await self.displayMatcher.prepare(video: source?.video, method: playback.method, asset: asset)
            guard !Task.isCancelled, !self.stopped, self.player.currentItem === item else { return }
            self.displayHold = false
            if self.startAfterDisplay {
                self.startAfterDisplay = false
                self.startPlayback()
            }
        }
    }
    #endif

    /// Varmer trickplay-arkene når filmen har startet (ikke før – de skal ikke konkurrere med de første segmentene),
    /// så miniatyrene vises med en gang man drar på tidslinjen.
    private func prefetchTrickplay() {
        #if !os(tvOS)
        guard !trickplayPrefetched, let trickplay = info?.trickplay, trickplay.count > 0 else { return }
        trickplayPrefetched = true
        let perSheet = max(1, trickplay.columns * trickplay.rows)
        let sheets = min(40, (trickplay.count + perSheet - 1) / perSheet)
        let api = model.api
        let urls = (0..<sheets).compactMap { api.url(trickplay.sheetPath($0)) }
        let current = itemId
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !self.stopped, self.itemId == current else { return }
            ImagePipeline.shared.prefetch(urls)
        }
        #endif
    }

    // MARK: Appen går i bakgrunnen

    /// Lagrer posisjonen med en gang når appen forlater skjermen – ellers går opptil ti sekunder tapt, og på Apple TV
    /// kan prosessen avsluttes før neste rapport. Apple TV har verken bakgrunnsavspilling eller bilde-i-bilde, så der
    /// pauses filmen også (en «Se sammen»-spiller følger rommet og får fortsette).
    private func observeAppLifecycle() {
        #if os(iOS) || os(tvOS)
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appDidEnterBackground() }
        }
        #endif
    }

    private func appDidEnterBackground() {
        guard !stopped, summary != nil, currentTime > 0 else { return }
        var paused = isPaused
        #if os(tvOS)
        if partySync == nil {
            player.pause()
            paused = true
        }
        #endif
        lastReport = Date()
        let report = ProgressReport(itemId: itemId, sessionId: isOffline ? nil : info?.sessionId,
                                    position: currentTime, paused: paused, event: "progress")
        model.reportProgress(report, finishInBackground: true)
    }

    private func stopRemoteSession() {
        guard let info, info.isHls, !info.sessionId.isEmpty, !isOffline else { return }
        let api = model.api
        let sessionId = info.sessionId
        Task { try? await api.stopHLS(sessionId) }
    }

    // MARK: Progress

    /// Mac: spilleren krymper til minispilleren – posisjonen lagres med en gang (som web).
    func reportProgressNow() {
        report(event: "progress", paused: isPaused)
    }

    private func report(event: String?, paused: Bool) {
        guard !stopped, summary != nil, currentTime > 0 else { return }
        #if !os(tvOS)
        // «Slett etter sett»: den lokale kopien slettes når avspillingen av en ferdig sett tittel stopper.
        if event == "stop", reachedEnd {
            reachedEnd = false
            if model.downloads.watchedToEnd(itemId: itemId) { flash("Nedlastingen er slettet – du har sett den") }
        }
        #endif
        lastReport = Date()
        let report = ProgressReport(itemId: itemId, sessionId: isOffline ? nil : info?.sessionId,
                                    position: currentTime, paused: paused, event: event)
        model.reportProgress(report)
    }

    // MARK: Helpers

    func flash(_ message: String) {
        statusMessage = message
        notifyIfChanged()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.statusMessage == message else { return }
            self.statusMessage = nil
        }
    }

    /// Changes relevant to the UIKit controls (contextual actions / menus).
    private var controlsSignature: String {
        [
            activeSkipSegment?.id ?? "-",
            nextEpisode?.id ?? "-",
            nextCountdown.map(String.init) ?? "-",
            nextWaitsForUser ? "w" : "-",
            isPaused ? "p" : "r",
            isLoading ? "l" : "-",
            selectedSubtitle?.id ?? "-",
            selectedAudioIndex.map(String.init) ?? "-",
            quality,
            String(subtitleOffset),
            String(subtitleTracks.count),
            String(audioTracks.count),
            isOffline ? "o" : "-",
            isExternalPlaybackActive ? "x" : "-",
            partySync?.locked == true ? "L" : "-",
            partySync?.follower == true ? "F" : "-",
        ].joined(separator: "|")
    }

    private func notifyIfChanged() {
        let signature = controlsSignature
        guard signature != lastSignature else { return }
        lastSignature = signature
        onStateChange?()
    }

    #if os(iOS) || os(tvOS)
    private func makeExternalMetadata() -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []
        func add(_ identifier: AVMetadataIdentifier, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            items.append(item)
        }
        #if os(tvOS)
        // Apple TV shows these top left in the player: «Episodens tittel» over «S1 · E1 · Serie · 41 minutter».
        add(.commonIdentifierTitle, headline.isEmpty ? title : headline)
        add(.iTunesMetadataTrackSubTitle, detailLine?.replacingOccurrences(of: " • ", with: " · "))
        #else
        add(.commonIdentifierTitle, title)
        add(.iTunesMetadataTrackSubTitle, subtitleLine)
        #endif
        add(.commonIdentifierDescription, summary?.overview)
        add(.iTunesMetadataContentRating, summary?.officialRating)
        return items
    }

    private func loadArtwork(into item: AVPlayerItem) {
        let path = summary?.type == .episode ? (summary?.thumbUrl ?? summary?.posterUrl) : summary?.posterUrl
        var localURL: URL?
        #if !os(tvOS)
        localURL = offlineEntry?.localImageURL(summary?.type == .episode ? "thumb" : "poster")
        #endif
        guard let url = localURL ?? model.api.imageURL(path, width: ImageWidth.poster) else { return }
        Task { [weak item] in
            let data: Data?
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else {
                data = await ImagePipeline.shared.data(for: url)
            }
            guard let data, let item else { return }
            let artwork = AVMutableMetadataItem()
            artwork.identifier = .commonIdentifierArtwork
            artwork.value = data as NSData
            artwork.dataType = kCMMetadataBaseDataType_JPEG as String
            artwork.extendedLanguageTag = "und"
            item.externalMetadata.append(artwork)
        }
    }
    #endif

    // MARK: AirPlay / external playback

    private func configureExternalPlayback() {
        player.allowsExternalPlayback = true
        #if os(iOS) || os(tvOS)
        // Video goes to the Apple TV (not only mirrored) while AirPlay is the route.
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        #endif
        externalObservation = player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] player, _ in
            let active = player.isExternalPlaybackActive
            Task { @MainActor in self?.externalPlaybackChanged(active) }
        }
    }

    private func externalPlaybackChanged(_ active: Bool) {
        guard !stopped, active != isExternalPlaybackActive else { return }
        isExternalPlaybackActive = active
        externalDeviceName = active ? Self.airPlayDeviceName() : nil
        if active {
            currentSubtitleText = nil
            // Ask for HLS with the subtitles inside the stream so they show on the TV (unless we already have it).
            if !isOffline, info != nil, info?.hasHlsSubtitles != true || info?.castTarget != "airplay" {
                reloadPlayback()
            } else {
                applyLegibleSelection()
            }
        } else {
            applyLegibleSelection()
            updateSubtitleText()
        }
        updateNowPlaying(force: true)
        notifyIfChanged()
    }

    nonisolated static func airPlayDeviceName() -> String? {
        #if os(iOS) || os(tvOS)
        return AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.portName
        #else
        return nil
        #endif
    }

    /// HLS renditions: select the chosen text subtitle on the TV, none on the phone (our overlay renders it there).
    private func applyLegibleSelection() {
        guard let item = player.currentItem, info?.hasHlsSubtitles == true else { return }
        let wanted: SubtitleTrack? = isExternalPlaybackActive ? selectedSubtitle.flatMap { $0.textBased ? $0 : nil } : nil
        let asset = item.asset
        Task { @MainActor [weak self] in
            guard let group = try? await asset.loadMediaSelectionGroup(for: .legible) else { return }
            guard let self, self.player.currentItem === item else { return }
            item.select(wanted.flatMap { Self.legibleOption(for: $0, in: group) }, in: group)
        }
    }

    nonisolated static func legibleOption(for track: SubtitleTrack, in group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        let candidates = group.options.filter { option in
            Lang.matches(option.extendedLanguageTag ?? option.locale?.identifier, track.language)
        }
        let forcedMatch = candidates.filter { $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) == track.forced }
        let pool = forcedMatch.isEmpty ? candidates : forcedMatch
        if let title = track.title, !title.isEmpty, let named = pool.first(where: { $0.displayName.contains(title) }) {
            return named
        }
        return pool.first
    }

    // MARK: Now Playing (lock screen / Control Center)

    private func updateNowPlaying(force: Bool) {
        #if os(iOS)
        let now = Date()
        guard force || now.timeIntervalSince(lastNowPlayingUpdate) >= 5 else { return }
        lastNowPlayingUpdate = now
        nowPlaying.update(self)
        #endif
    }

    // MARK: Chromecast hand-over

    struct Handoff: Sendable {
        var itemId: String
        var position: Double
        /// "" = off, otherwise a subtitle track id.
        var subtitleChoice: String
        var audioIndex: Int?
    }

    /// A Cast session started while this player runs: report, close the phone player and return what to continue on the TV.
    func handOffToCast() -> Handoff? {
        guard !stopped, !isOffline, summary != nil else { return nil }
        let handoff = Handoff(itemId: itemId, position: currentTime, subtitleChoice: selectedSubtitle?.id ?? "", audioIndex: selectedAudioIndex)
        if let onRequestDismiss { onRequestDismiss() } else { stop() }
        return handoff
    }

    // MARK: Track selection rules

    nonisolated static func chooseAudio(_ tracks: [AudioTrack], preferences: Preferences) -> Int? {
        guard !tracks.isEmpty else { return nil }
        if let language = preferences.audioLanguage,
           let match = tracks.first(where: { Lang.matches($0.language, language) }) {
            return match.index
        }
        return (tracks.first(where: { $0.default }) ?? tracks.first)?.index
    }

    /// Applies `subtitleMode` (off / auto / always / forcedOnly). Only text tracks are auto-selected.
    nonisolated static func chooseSubtitle(_ tracks: [SubtitleTrack], preferences: Preferences, audioLanguage: String?) -> SubtitleTrack? {
        let text = tracks.filter { $0.textBased }
        guard !text.isEmpty else { return nil }
        let subtitleLanguage = preferences.subtitleLanguage
        let preferredAudio = preferences.audioLanguage
        func full(_ language: String?) -> SubtitleTrack? {
            guard let language else { return nil }
            return text.first { Lang.matches($0.language, language) && !$0.forced }
                ?? text.first { Lang.matches($0.language, language) }
        }
        func forced(_ language: String?) -> SubtitleTrack? {
            guard let language else { return nil }
            return text.first { $0.forced && Lang.matches($0.language, language) }
        }
        switch preferences.subtitleMode {
        case .off:
            return nil
        case .always:
            return full(subtitleLanguage) ?? text.first { $0.default && !$0.forced }
        case .auto:
            // Only when the audio is not in a language the user understands.
            let understood = Lang.matches(audioLanguage, preferredAudio) || Lang.matches(audioLanguage, subtitleLanguage)
                || (preferredAudio == nil && subtitleLanguage == nil)
            if understood { return forced(audioLanguage) }
            return full(subtitleLanguage) ?? forced(audioLanguage)
        case .forcedOnly:
            return forced(audioLanguage) ?? forced(subtitleLanguage)
        }
    }
}
