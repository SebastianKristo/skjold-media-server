#if os(iOS)
import Foundation
import Observation
import UIKit
#if canImport(GoogleCast)
import GoogleCast
#endif

// Chromecast / Google TV casting (Google Cast iOS Sender SDK, Default Media Receiver «CC1AD845»).
// The phone is the remote: the TV fetches HLS from the Skjold server itself (capability URLs, CORS), a series is
// loaded as a Cast queue (rest of the season + the next season) so the TV continues episode by episode on its own,
// and the phone reports progress for the receiver every 10 s. Without the SDK (tvOS/macOS, or the package missing)
// this compiles to an inert stub (`isSupported == false`).

/// One movie / episode on the TV – our side of a Cast queue item (also stored as the item's customData).
struct CastQueueEntry: Identifiable, Hashable, Sendable {
    var itemId: String
    var sessionId: String
    var title: String
    var showTitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var duration: Double
    var imagePath: String?
    /// Text subtitles sent as sidecar tracks; GCKMediaTrack identifier = index + 1.
    var castSubtitleIds: [String] = []
    var subtitleTracks: [SubtitleTrack] = []
    var audioTracks: [AudioTrack] = []
    var audioIndex: Int?
    /// Subtitle id that was chosen for this item ("" = off).
    var subtitleChoice: String = ""

    var id: String { itemId }

    /// «S2 · E3»
    var code: String? {
        switch (seasonNumber, episodeNumber) {
        case let (s?, e?): "S\(s) · E\(e)"
        case let (nil, e?): "E\(e)"
        default: nil
        }
    }

    var customData: [String: Any] {
        var d: [String: Any] = ["skjoldItemId": itemId, "sessionId": sessionId, "title": title, "duration": duration,
                                "subtitleIds": castSubtitleIds]
        if let showTitle { d["showTitle"] = showTitle }
        if let seasonNumber { d["season"] = seasonNumber }
        if let episodeNumber { d["episode"] = episodeNumber }
        if let imagePath { d["image"] = imagePath }
        return d
    }

    init(itemId: String, sessionId: String, title: String, showTitle: String?, seasonNumber: Int?, episodeNumber: Int?,
         duration: Double, imagePath: String?) {
        self.itemId = itemId
        self.sessionId = sessionId
        self.title = title
        self.showTitle = showTitle
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.duration = duration
        self.imagePath = imagePath
    }

    /// Rebuilds an entry from a receiver's customData (app relaunched while the TV plays).
    init?(customData: Any?) {
        guard let d = customData as? [String: Any], let itemId = d["skjoldItemId"] as? String else { return nil }
        self.init(itemId: itemId, sessionId: d["sessionId"] as? String ?? "", title: d["title"] as? String ?? "",
                  showTitle: d["showTitle"] as? String, seasonNumber: (d["season"] as? NSNumber)?.intValue,
                  episodeNumber: (d["episode"] as? NSNumber)?.intValue, duration: (d["duration"] as? NSNumber)?.doubleValue ?? 0,
                  imagePath: d["image"] as? String)
        castSubtitleIds = d["subtitleIds"] as? [String] ?? []
    }
}

/// Offered when casting ends: «Fortsett på telefonen».
struct CastResumeOffer: Identifiable, Hashable, Sendable {
    var itemId: String
    var title: String
    var position: Double
    var id: String { itemId }
}

enum CastPlayerState: Sendable {
    case idle, loading, buffering, playing, paused
}

@MainActor
@Observable
final class CastManager {
    static let shared = CastManager()

    /// The Google Cast SDK is linked (iOS app with the GoogleCast package).
    private(set) var isSupported = false
    private(set) var isConnected = false
    private(set) var isConnecting = false
    private(set) var deviceName: String?
    private(set) var current: CastQueueEntry?
    /// Everything loaded on the TV, in queue order.
    private(set) var queue: [CastQueueEntry] = []
    private(set) var playerState: CastPlayerState = .idle
    private(set) var position: Double = 0
    private(set) var activeSubtitleId: String?
    private(set) var volume: Float = 0.5
    private(set) var isBuildingQueue = false
    private(set) var errorMessage: String?
    var resumeOffer: CastResumeOffer?
    /// Expanded controller sheet (opened from the mini-controller).
    var showExpanded = false

    var duration: Double { current?.duration ?? 0 }
    var isPaused: Bool { playerState == .paused || playerState == .idle }
    var upNext: [CastQueueEntry] {
        guard let current, let index = queue.firstIndex(where: { $0.itemId == current.itemId }) else { return [] }
        return Array(queue[(index + 1)...])
    }
    var showsMiniPlayer: Bool { (isConnected && current != nil) || resumeOffer != nil }

    /// Max episodes queued on the TV (rest of the season + next season).
    static let maxQueued = 24

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastReport = Date.distantPast
    @ObservationIgnored private var lastReportedEntry: String?
    @ObservationIgnored private var sawFinished = false
    /// Adressen TV-en fikk for siste element (vises i feilmeldingen når den ikke når serveren).
    @ObservationIgnored private var lastCastBase: String?
    /// Når TV-en begynte på elementet som spilles nå.
    @ObservationIgnored private var currentStartedAt = Date.distantPast
    /// TV-en klarte ikke å spille av: køen er stoppet, og vi hopper ikke videre (TestFlight 1.12.2026).
    @ObservationIgnored private var stoppedOnError = false
    #if canImport(GoogleCast)
    @ObservationIgnored private let listener = CastListener()
    #endif

    private init() {}

    func attach(model: AppModel) {
        self.model = model
    }

    /// Cast button: Google's device list (start discovery first – it otherwise waits for a tap on Google's own button).
    func presentDevicePicker() {
        // Chromecast spiller fra serveren – ikke mulig i demoen («Prøv uten server»).
        if DemoMode.isActive {
            DemoMode.presentUnavailableNotice()
            return
        }
        #if canImport(GoogleCast)
        guard isSupported else { return }
        let context = GCKCastContext.sharedInstance()
        context.discoveryManager.startDiscovery()
        context.presentCastDialog()
        #endif
    }

    // MARK: Setup (app launch)

    func configure() {
        #if canImport(GoogleCast)
        guard !GCKCastContext.isSharedInstanceInitialized() else { return }
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.physicalVolumeButtonsWillControlDeviceVolume = true
        GCKCastContext.setSharedInstanceWith(options)
        listener.manager = self
        GCKCastContext.sharedInstance().sessionManager.add(listener)
        NotificationCenter.default.addObserver(forName: NSNotification.Name.gckCastStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CastManager.shared.castStateChanged() }
        }
        isSupported = true
        castStateChanged()
        if let session = GCKCastContext.sharedInstance().sessionManager.currentCastSession {
            sessionStarted(session, resumed: true)
        }
        #endif
    }

    // MARK: Public actions

    /// Casts an item (episode: plus the rest of the season and the next season as a queue).
    /// - Parameters:
    ///   - startPosition: nil = resume from the saved position.
    ///   - subtitleChoice: nil = from the preferences, "" = off, otherwise a subtitle track id.
    func cast(itemId: String, startPosition: Double?, subtitleChoice: String?, audioIndex: Int? = nil) {
        resumeOffer = nil
        stoppedOnError = false
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.load(itemId: itemId, startPosition: startPosition, subtitleChoice: subtitleChoice, audioIndex: audioIndex)
        }
    }

    func togglePlayPause() {
        #if canImport(GoogleCast)
        guard let client = remoteClient else { return }
        if playerState == .playing || playerState == .buffering { client.pause() } else { client.play() }
        #endif
    }

    func seek(to seconds: Double) {
        #if canImport(GoogleCast)
        guard let client = remoteClient else { return }
        let options = GCKMediaSeekOptions()
        options.interval = max(0, min(seconds, max(duration - 1, 0)))
        options.resumeState = .unchanged
        client.seek(with: options)
        position = options.interval
        #endif
    }

    func skip(by seconds: Double) {
        seek(to: position + seconds)
    }

    func playNext() {
        #if canImport(GoogleCast)
        remoteClient?.queueNextItem()
        #endif
    }

    /// Jumps to a queued episode.
    func jump(to entry: CastQueueEntry) {
        #if canImport(GoogleCast)
        guard let client = remoteClient else { return }
        let media = client.mediaQueue
        for index in 0..<media.itemCount {
            if let item = media.item(at: index), CastQueueEntry(customData: item.mediaInformation.customData)?.itemId == entry.itemId {
                client.queueJumpToItem(withID: item.itemID)
                return
            }
        }
        // Not cached yet – load it (and what follows) fresh.
        cast(itemId: entry.itemId, startPosition: 0, subtitleChoice: current?.subtitleChoice)
        #endif
    }

    /// Text subtitle → switch the sidecar track; image subtitle → reload with burn-in; nil = off.
    func selectSubtitle(_ track: SubtitleTrack?) {
        guard let current else { return }
        #if canImport(GoogleCast)
        guard let track else {
            remoteClient?.setActiveTrackIDs([])
            activeSubtitleId = nil
            updateEntry(current.itemId) { $0.subtitleChoice = "" }
            if self.current?.subtitleTracks.contains(where: { !$0.textBased && $0.id == current.subtitleChoice }) == true {
                cast(itemId: current.itemId, startPosition: position, subtitleChoice: "", audioIndex: current.audioIndex)
            }
            return
        }
        if track.textBased, let index = current.castSubtitleIds.firstIndex(of: track.id),
           !current.subtitleTracks.contains(where: { !$0.textBased && $0.id == current.subtitleChoice }) {
            remoteClient?.setActiveTrackIDs([NSNumber(value: index + 1)])
            activeSubtitleId = track.id
            updateEntry(current.itemId) { $0.subtitleChoice = track.id }
        } else {
            // Image subtitle (burned in by the server) or leaving a burned-in one: new stream at the same position.
            cast(itemId: current.itemId, startPosition: position, subtitleChoice: track.id, audioIndex: current.audioIndex)
        }
        #endif
    }

    func selectAudio(_ index: Int) {
        guard let current, index != current.audioIndex else { return }
        cast(itemId: current.itemId, startPosition: position, subtitleChoice: current.subtitleChoice, audioIndex: index)
    }

    func setVolume(_ value: Float) {
        volume = value
        #if canImport(GoogleCast)
        GCKCastContext.sharedInstance().sessionManager.currentCastSession?.setDeviceVolume(value)
        #endif
    }

    func stopCasting() {
        #if canImport(GoogleCast)
        showExpanded = false
        GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true)
        #endif
    }

    /// «Fortsett på telefonen» after casting ended.
    func resumeOnPhone() {
        guard let offer = resumeOffer, let model else { return }
        resumeOffer = nil
        model.play(offer.itemId, startPosition: offer.position)
    }

    // MARK: Loading

    private func load(itemId: String, startPosition: Double?, subtitleChoice: String?, audioIndex: Int?) async {
        #if canImport(GoogleCast)
        guard let model else { return }
        guard remoteClient != nil else {
            errorMessage = "Ingen Chromecast er tilkoblet."
            return
        }
        errorMessage = nil
        playerState = .loading
        do {
            let api = model.api
            let detail = try await api.item(itemId)
            guard !Task.isCancelled else { return }
            let source = detail.mediaSources.first
            let start = startPosition ?? (detail.userData.isResumable ? detail.userData.position : 0)
            let audio = audioIndex ?? PlayerController.chooseAudio(source?.audioTracks ?? [], preferences: model.preferences)
            let subtitle = resolveSubtitle(subtitleChoice, tracks: source?.subtitleTracks ?? [], audioTracks: source?.audioTracks ?? [],
                                           audioIndex: audio, preferences: model.preferences)
            let info = try await api.playback(itemId, playbackRequest(start: start, audioIndex: audio, subtitle: subtitle,
                                                                       quality: castQuality(model), queued: false))
            guard !Task.isCancelled else { return }
            guard let built = makeQueueItem(detail.summary, info: info, start: start, subtitleChoice: subtitle ?? "", audioIndex: audio) else {
                throw APIError.server(status: 409, message: "Serveren ga ingen strøm som kan castes.")
            }
            guard let client = remoteClient else { return }

            let queueData = GCKMediaQueueDataBuilder(queueType: GCKMediaQueueType(rawValue: detail.type == .episode ? 6 : 9) ?? .generic)
            queueData.items = [built.item]
            queueData.startIndex = 0
            queueData.startTime = start
            queueData.repeatMode = .off
            let request = GCKMediaLoadRequestDataBuilder()
            request.queueData = queueData.build()
            request.autoplay = NSNumber(value: true)
            request.startTime = start
            if let active = built.activeTrackIDs { request.activeTrackIDs = active }
            client.loadMedia(with: request.build())

            releaseSessions(queue)
            queue = [built.entry]
            setCurrent(built.entry, reportPrevious: true)
            position = start
            activeSubtitleId = built.activeTrackIDs == nil ? nil : subtitle

            if detail.type == .episode {
                await appendFollowingEpisodes(after: detail.summary, subtitle: subtitle, model: model)
            }
        } catch is CancellationError {
        } catch {
            playerState = .idle
            errorMessage = error.localizedDescription
        }
        #endif
    }

    /// Rest of the season, then the next season, as queue items (each with its own server session).
    private func appendFollowingEpisodes(after episode: ItemSummary, subtitle: String?, model: AppModel) async {
        #if canImport(GoogleCast)
        let api = model.api
        var following: [ItemSummary] = []
        if let seasonId = episode.seasonId, let episodes = try? await api.children(seasonId) {
            if let index = episodes.firstIndex(where: { $0.id == episode.id }) {
                following += episodes[(index + 1)...]
            } else {
                following += episodes.filter { ($0.episodeNumber ?? 0) > (episode.episodeNumber ?? 0) }
            }
            if let showId = episode.showId, let seasons = try? await api.children(showId) {
                let sorted = seasons.sorted { ($0.seasonNumber ?? 0) < ($1.seasonNumber ?? 0) }
                if let index = sorted.firstIndex(where: { $0.id == seasonId }), index + 1 < sorted.count,
                   let next = try? await api.children(sorted[index + 1].id) {
                    following += next
                }
            }
        }
        following = Array(following.filter { $0.type == .episode }.prefix(Self.maxQueued))
        guard !following.isEmpty, !Task.isCancelled else { return }
        isBuildingQueue = true
        defer { isBuildingQueue = false }
        // Same subtitle language as the chosen track for the episodes that follow.
        let chosen = subtitle.flatMap { id in current?.subtitleTracks.first { $0.id == id } }
        for next in following {
            guard !Task.isCancelled, isConnected else { return }
            guard let detail = try? await api.item(next.id) else { continue }
            let source = detail.mediaSources.first
            let audio = PlayerController.chooseAudio(source?.audioTracks ?? [], preferences: model.preferences)
            let tracks = source?.subtitleTracks ?? []
            let pick: String?
            if subtitle?.isEmpty == true {
                pick = ""
            } else if let chosen {
                pick = tracks.first { $0.textBased && $0.forced == chosen.forced && Lang.matches($0.language, chosen.language) }?.id
                    ?? tracks.first { $0.textBased && Lang.matches($0.language, chosen.language) }?.id ?? ""
            } else {
                pick = resolveSubtitle(nil, tracks: tracks, audioTracks: source?.audioTracks ?? [], audioIndex: audio, preferences: model.preferences)
            }
            guard let info = try? await api.playback(next.id, playbackRequest(start: 0, audioIndex: audio, subtitle: pick,
                                                                             quality: castQuality(model), queued: true)),
                  let built = makeQueueItem(detail.summary, info: info, start: 0, subtitleChoice: pick ?? "", audioIndex: audio),
                  let client = remoteClient, !Task.isCancelled else { continue }
            client.queueInsert(built.item, beforeItemWithID: kGCKMediaQueueInvalidItemID)
            queue.append(built.entry)
        }
        #endif
    }

    /// The TV is on Wi-Fi at home; through the internet (remote server address) use the cellular/remote quality.
    private func castQuality(_ model: AppModel) -> String {
        model.serverInfo?.isRemote == true ? model.preferences.qualityCellular : model.preferences.qualityWifi
    }

    /// Releases the server sessions of queue entries that are no longer on the TV.
    private func releaseSessions(_ entries: [CastQueueEntry]) {
        guard let api = model?.api else { return }
        for entry in entries where !entry.sessionId.isEmpty {
            let id = entry.sessionId
            Task { try? await api.stopHLS(id) }
        }
    }

    private func playbackRequest(start: Double, audioIndex: Int?, subtitle: String?, quality: String, queued: Bool) -> PlaybackRequest {
        PlaybackRequest(mediaSourceId: nil, quality: quality, startPosition: start, audioIndex: audioIndex,
                        subtitleId: subtitle?.isEmpty == false ? subtitle : nil, burnSubtitles: false,
                        device: .chromecast(), castTarget: "chromecast", subtitleDelivery: Self.subtitleDelivery,
                        sameNetwork: model?.serverInfo?.isRemote == false ? true : nil,
                        castQueued: queued ? true : nil, subtitleOff: subtitle?.isEmpty == true)
    }

    /// Chromecast: sidecar WebVTT tracks (`GCKMediaTrack`, deterministic track ids for the picker). "hls" would put the
    /// subtitles into the manifest instead (the receiver then names the tracks itself) – AirPlay uses that.
    static let subtitleDelivery = "sidecar"

    /// nil choice → preferences (text subtitles only), "" → off, id → that track.
    private func resolveSubtitle(_ choice: String?, tracks: [SubtitleTrack], audioTracks: [AudioTrack], audioIndex: Int?,
                                 preferences: Preferences) -> String? {
        if let choice { return choice }
        let audioLanguage = audioTracks.first(where: { $0.index == audioIndex })?.language ?? audioTracks.first(where: { $0.default })?.language
        return PlayerController.chooseSubtitle(tracks, preferences: preferences, audioLanguage: audioLanguage)?.id ?? ""
    }

    // MARK: Building Cast items

    #if canImport(GoogleCast)
    private struct BuiltItem {
        var item: GCKMediaQueueItem
        var entry: CastQueueEntry
        var activeTrackIDs: [NSNumber]?
    }

    private func makeQueueItem(_ summary: ItemSummary, info: PlaybackInfo, start: Double, subtitleChoice: String, audioIndex: Int?) -> BuiltItem? {
        guard let model, info.isHls else { return nil }
        let base = (info.castBaseUrl ?? model.api.baseURL.absoluteString).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        lastCastBase = base
        func absolute(_ path: String?) -> URL? {
            guard let path, !path.isEmpty else { return nil }
            if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
            return URL(string: base + (path.hasPrefix("/") ? path : "/" + path))
        }
        guard let contentURL = absolute(info.castUrl ?? info.url) else { return nil }

        let isEpisode = summary.type == .episode
        let metadata = GCKMediaMetadata(metadataType: isEpisode ? .tvShow : .movie)
        metadata.setString(summary.title, forKey: kGCKMetadataKeyTitle)
        if isEpisode {
            if let show = summary.showTitle { metadata.setString(show, forKey: kGCKMetadataKeySeriesTitle) }
            if let season = summary.seasonNumber { metadata.setInteger(season, forKey: kGCKMetadataKeySeasonNumber) }
            if let episode = summary.episodeNumber { metadata.setInteger(episode, forKey: kGCKMetadataKeyEpisodeNumber) }
            let code = [summary.seasonNumber.map { "S\($0)" }, summary.episodeNumber.map { "E\($0)" }].compactMap { $0 }.joined(separator: " · ")
            metadata.setString([summary.showTitle, code.isEmpty ? nil : code].compactMap { $0 }.joined(separator: " – "), forKey: kGCKMetadataKeySubtitle)
        } else if let year = summary.year {
            metadata.setString(String(year), forKey: kGCKMetadataKeySubtitle)
        }
        // Images: poster first (receivers pick the first), then the wide still / backdrop.
        if let poster = absolute(summary.posterUrl.map { $0 + ($0.contains("?") ? "&" : "?") + "w=600" }) {
            metadata.addImage(GCKImage(url: poster, width: 600, height: 900))
        }
        let wide = isEpisode ? (summary.thumbUrl ?? summary.backdropUrl) : summary.backdropUrl
        if let wideURL = absolute(wide.map { $0 + ($0.contains("?") ? "&" : "?") + "w=1280" }) {
            metadata.addImage(GCKImage(url: wideURL, width: 1280, height: 720))
        }

        // Sidecar WebVTT tracks (absolute, no auth, CORS) – id = index + 1.
        var tracks: [GCKMediaTrack] = []
        var castSubtitleIds: [String] = []
        if info.subtitleDelivery != "hls" {
            for subtitle in info.castSubtitles {
                let id = castSubtitleIds.count + 1
                var name = Lang.name(subtitle.language)
                if let title = subtitle.title, !title.isEmpty, title.lowercased() != name.lowercased() { name += " – " + title }
                if subtitle.forced { name += " (tvungen)" }
                guard let track = GCKMediaTrack(identifier: id, contentIdentifier: absolute(subtitle.url)?.absoluteString,
                                                contentType: "text/vtt", type: .text, textSubtype: .subtitles, name: name,
                                                languageCode: Self.bcp47(subtitle.language), customData: ["subtitleId": subtitle.id]) else { continue }
                tracks.append(track)
                castSubtitleIds.append(subtitle.id)
            }
        }

        let builder = GCKMediaInformationBuilder(contentURL: contentURL)
        builder.contentID = contentURL.absoluteString
        builder.streamType = .buffered
        builder.contentType = "application/x-mpegURL"
        builder.metadata = metadata
        builder.streamDuration = info.duration
        builder.mediaTracks = tracks.isEmpty ? nil : tracks
        if info.hlsSegmentFormat == "fmp4" {
            builder.hlsSegmentFormat = GCKHLSSegmentFormat(rawValue: 7) ?? builder.hlsSegmentFormat // FMP4
            builder.hlsVideoSegmentFormat = GCKHLSVideoSegmentFormat(rawValue: 2) ?? builder.hlsVideoSegmentFormat // FMP4
        } else {
            builder.hlsSegmentFormat = GCKHLSSegmentFormat(rawValue: 4) ?? builder.hlsSegmentFormat // TS
            builder.hlsVideoSegmentFormat = GCKHLSVideoSegmentFormat(rawValue: 1) ?? builder.hlsVideoSegmentFormat // MPEG2-TS
        }

        var entry = CastQueueEntry(itemId: summary.id, sessionId: info.sessionId, title: summary.title, showTitle: summary.showTitle,
                                   seasonNumber: summary.seasonNumber, episodeNumber: summary.episodeNumber, duration: info.duration,
                                   imagePath: isEpisode ? (summary.thumbUrl ?? summary.posterUrl) : (summary.posterUrl ?? summary.backdropUrl))
        entry.castSubtitleIds = castSubtitleIds
        entry.subtitleTracks = info.subtitleTracks
        entry.audioTracks = info.audioTracks
        entry.audioIndex = info.selectedAudioIndex ?? audioIndex
        entry.subtitleChoice = info.subtitleBurnedIn ? (info.selectedSubtitleId ?? subtitleChoice) : subtitleChoice
        builder.customData = entry.customData

        var active: [NSNumber]?
        if let index = castSubtitleIds.firstIndex(of: subtitleChoice), !subtitleChoice.isEmpty, !info.subtitleBurnedIn {
            active = [NSNumber(value: index + 1)]
        }
        let item = GCKMediaQueueItemBuilder()
        item.mediaInformation = builder.build()
        item.autoplay = true
        item.startTime = start
        item.preloadTime = 20
        if let active { item.activeTrackIDs = active }
        return BuiltItem(item: item.build(), entry: entry, activeTrackIDs: active)
    }
    #endif

    /// "nor" → "no" for receivers (BCP-47).
    nonisolated static func bcp47(_ code: String?) -> String? {
        switch Lang.normalize(code) {
        case nil: return nil
        case "nor": return "no"
        case "eng": return "en"
        case "swe": return "sv"
        case "dan": return "da"
        case "fin": return "fi"
        case "ice": return "is"
        case "ger": return "de"
        case "fre": return "fr"
        case "spa": return "es"
        case "ita": return "it"
        case "dut": return "nl"
        case "por": return "pt"
        case "pol": return "pl"
        case "rus": return "ru"
        case "jpn": return "ja"
        case "kor": return "ko"
        case "chi": return "zh"
        case "ara": return "ar"
        case "tur": return "tr"
        case let other?: return other
        }
    }

    // MARK: Session + status (called by CastListener on the main thread)

    #if canImport(GoogleCast)
    private var remoteClient: GCKRemoteMediaClient? {
        GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient
    }

    fileprivate func castStateChanged() {
        let state = GCKCastContext.sharedInstance().castState
        isConnecting = state == .connecting
    }

    fileprivate func sessionStarted(_ session: GCKSession, resumed: Bool) {
        isConnected = true
        isConnecting = false
        deviceName = session.device.friendlyName
        resumeOffer = nil
        volume = session.currentDeviceVolume
        session.remoteMediaClient?.add(listener)
        startTimer()
        if !resumed, let local = PlayerController.active, let handoff = local.handOffToCast() {
            // Playing on the phone → continue on the TV at the same position.
            cast(itemId: handoff.itemId, startPosition: handoff.position, subtitleChoice: handoff.subtitleChoice, audioIndex: handoff.audioIndex)
        } else if let status = session.remoteMediaClient?.mediaStatus {
            statusUpdated(status)
            rebuildQueueFromReceiver()
        }
    }

    fileprivate func sessionEnded() {
        if let current {
            report(current, position: position, paused: true, event: "stop")
            if duration <= 0 || position < duration * 0.9 {
                resumeOffer = CastResumeOffer(itemId: current.itemId, title: current.showTitle ?? current.title, position: position)
            }
        }
        loadTask?.cancel()
        releaseSessions(queue)
        isConnected = false
        isConnecting = false
        deviceName = nil
        current = nil
        queue = []
        playerState = .idle
        showExpanded = false
        lastReportedEntry = nil
        stopTimer()
    }

    /// TV-en fikk ikke spilt av `entry`: stopp avspillingen der (ikke resten av køen) og si hvorfor det trolig skjedde.
    fileprivate func receiverFailed(_ entry: CastQueueEntry) {
        guard !stoppedOnError else { return }
        stoppedOnError = true
        remoteClient?.stop()
        playerState = .idle
        stopTimer()
        let tv = deviceName ?? "TV-en"
        let title = [entry.code, entry.title].compactMap { $0 }.joined(separator: " · ")
        var text = "\(tv) kunne ikke spille av «\(title)»."
        if let base = lastCastBase {
            text += " TV-en må nå serveren på \(base)."
            if base.hasPrefix("https://") { text += " Bruker serveren et eget sertifikat, godtar ikke Chromecast det." }
        }
        text += " Er telefonen koblet til via VPN eller fjernadressen, må serveren kjenne sin lokale adresse (SKJOLD_LOCAL_URLS, for eksempel http://192.168.1.20:7979)."
        errorMessage = text
    }

    fileprivate func sessionFailed(_ error: Error?) {
        isConnecting = false
        errorMessage = error?.localizedDescription ?? "Kunne ikke koble til Chromecast."
    }

    fileprivate func statusUpdated(_ status: GCKMediaStatus?) {
        guard let status else { return }
        switch status.playerState {
        case .playing: playerState = .playing
        case .paused: playerState = .paused
        case .buffering: playerState = .buffering
        case .loading: playerState = .loading
        case .idle:
            playerState = .idle
            if status.idleReason == .error, let current {
                receiverFailed(current)
                return
            }
            if status.idleReason == .finished, let current {
                // Watched to the end – the server marks it played.
                sawFinished = true
                report(current, position: current.duration, paused: true, event: "stop")
            }
        default: break
        }
        if stoppedOnError { return }
        if let entry = CastQueueEntry(customData: status.mediaInformation?.customData), entry.itemId != current?.itemId {
            // TV-en gikk videre etter noen få sekunder uten å ha spilt ferdig: den fikk ikke spilt av elementet
            // (vanligvis når den ikke når serveren). Da stopper vi i stedet for å bla gjennom hele køen.
            if let previous = current, !sawFinished, position < 20, Date().timeIntervalSince(currentStartedAt) < 90 {
                receiverFailed(previous)
                return
            }
            let known = queue.first { $0.itemId == entry.itemId } ?? entry
            if !queue.contains(where: { $0.itemId == entry.itemId }) { queue.append(known) }
            setCurrent(known, reportPrevious: true)
        }
        if status.playerState != .idle { position = status.streamPosition }
        if let current {
            let ids = status.activeTrackIDs?.map(\.intValue) ?? []
            let textId = ids.compactMap { id in id >= 1 && id <= current.castSubtitleIds.count ? current.castSubtitleIds[id - 1] : nil }.first
            if textId != nil || !ids.isEmpty || status.playerState == .playing { activeSubtitleId = textId }
        }
        if let session = GCKCastContext.sharedInstance().sessionManager.currentCastSession {
            volume = session.currentDeviceVolume
        }
    }

    /// App relaunched while the TV plays: rebuild the list from the receiver's queue (customData).
    fileprivate func rebuildQueueFromReceiver() {
        guard let client = remoteClient else { return }
        let media = client.mediaQueue
        guard media.itemCount > 0 else { return }
        var entries: [CastQueueEntry] = []
        for index in 0..<media.itemCount {
            guard let item = media.item(at: index), let entry = CastQueueEntry(customData: item.mediaInformation.customData) else { continue }
            entries.append(queue.first { $0.itemId == entry.itemId } ?? entry)
        }
        if entries.count > queue.count { queue = entries }
    }
    #endif

    private func setCurrent(_ entry: CastQueueEntry, reportPrevious: Bool) {
        if reportPrevious, let previous = current, previous.itemId != entry.itemId {
            // The TV moved on: the previous episode is done if it got near the end (or the receiver said finished).
            let done = sawFinished || (previous.duration > 0 && position >= previous.duration * 0.85)
            report(previous, position: done ? previous.duration : position, paused: true, event: "stop")
        }
        sawFinished = false
        stoppedOnError = false
        currentStartedAt = Date()
        current = entry
        position = 0
        report(entry, position: 0, paused: false, event: "start")
        lastReportedEntry = entry.itemId
        model?.libraryVersion += 1
    }

    private func updateEntry(_ itemId: String, _ change: (inout CastQueueEntry) -> Void) {
        if let index = queue.firstIndex(where: { $0.itemId == itemId }) { change(&queue[index]) }
        if current?.itemId == itemId, var c = current {
            change(&c)
            current = c
        }
    }

    // MARK: Progress (every 10 s from the receiver's position)

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { CastManager.shared.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        #if canImport(GoogleCast)
        guard let client = remoteClient, let current else { return }
        if playerState == .playing {
            let p = client.approximateStreamPosition()
            if p.isFinite, p >= 0 { position = p }
        }
        if Date().timeIntervalSince(lastReport) >= 10, playerState == .playing || playerState == .paused {
            report(current, position: position, paused: playerState == .paused, event: "progress")
        }
        #endif
    }

    private func report(_ entry: CastQueueEntry, position: Double, paused: Bool, event: String) {
        guard let model else { return }
        if event != "start" { lastReport = Date() }
        guard position > 0 || event == "start" else { return }
        model.reportProgress(ProgressReport(itemId: entry.itemId, sessionId: entry.sessionId.isEmpty ? nil : entry.sessionId,
                                            position: position, paused: paused, event: event))
    }
}

#if canImport(GoogleCast)
/// Google Cast listener protocols are plain Objective-C – forward to the main-actor manager.
final class CastListener: NSObject, GCKSessionManagerListener, GCKRemoteMediaClientListener {
    weak var manager: CastManager?

    func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKSession) {
        MainActor.assumeIsolated { manager?.sessionStarted(session, resumed: false) }
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didResumeSession session: GCKSession) {
        MainActor.assumeIsolated { manager?.sessionStarted(session, resumed: true) }
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession, withError error: Error?) {
        MainActor.assumeIsolated { manager?.sessionEnded() }
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKSession, withError error: Error) {
        MainActor.assumeIsolated { manager?.sessionFailed(error) }
    }

    func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        MainActor.assumeIsolated { manager?.statusUpdated(mediaStatus) }
    }

    func remoteMediaClientDidUpdateQueue(_ client: GCKRemoteMediaClient) {
        MainActor.assumeIsolated { manager?.rebuildQueueFromReceiver() }
    }
}
#endif
#endif
