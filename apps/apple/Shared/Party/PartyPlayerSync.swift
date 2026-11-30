import AVFoundation
import Foundation
import Observation

// «Se sammen» i spilleren (samme regler som web/src/party/usePartySync.ts): hver deltaker strømmer selv, bare tidslinjen
// følger rommet.
//  · Deltakerne spoler når de er mer enn 1,5 s unna, og justerer farten (0,95× / 1,05×) for mindre avvik.
//  · Verten er klokka: spill av / pause / spoling går til rommet, og når vertens egen video glir fra tidslinjen
//    (bufring, treg start) ankres den på nytt («sync»). I et «Alle stemmer»-rom kan alle spille av, pause og spole.
//  · I et «Verten velger»-rom sendes ikke deltakernes pause / spoling – spilleren forklarer hvorfor.
//  · Neste episode følger verten.

@MainActor
@Observable
final class PartyPlayerSync {
    enum SyncState: Equatable {
        case synced, catching, paused, waiting

        var label: String {
            switch self {
            case .synced: "I takt"
            case .catching: "Tar igjen …"
            case .paused: "På pause"
            case .waiting: "Venter …"
            }
        }
    }

    let code: String
    private(set) var state: SyncState = .waiting

    @ObservationIgnored private weak var controller: PlayerController?
    private let session = PartySession.shared
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var appliedSeq = -1
    @ObservationIgnored private var lastLocal = Date.distantPast
    @ObservationIgnored private var lastSync = Date.distantPast
    @ObservationIgnored private var lastHardSeek = Date.distantPast
    @ObservationIgnored private var playFailedAt = Date.distantPast
    @ObservationIgnored private var quietUntil = Date.distantPast
    @ObservationIgnored private var openedFor: String?
    /// Verten har gått til en ny tittel som rommet ikke har fått med seg ennå.
    @ObservationIgnored private var hostMovingTo: (id: String, at: Date)?
    /// Lokale endringer (systemets kontroller på Apple TV) tolkes først når spilleren har funnet rommet.
    @ObservationIgnored private var armed = false
    @ObservationIgnored private var stopped = false

    private static let hardDrift = 1.5
    private static let softDrift = 0.25
    private static let hostDrift = 1.0

    init(code: String, controller: PlayerController) {
        self.code = code
        self.controller = controller
    }

    // MARK: Tilstand

    var room: PartyRoom? {
        guard session.code == code, session.gone == nil else { return nil }
        return session.room
    }

    /// Rommet viser det denne spilleren spiller.
    var active: Bool {
        guard let room, let controller, !stopped else { return false }
        return room.item?.id == controller.itemId
    }

    var isHost: Bool { room?.isHost == true }

    /// En deltaker som følger verten (ingen neste / forrige, ingen automatisk neste episode).
    var follower: Bool { active && room?.isHost == false }

    /// Pause og spoling er låst («Verten velger», og jeg er ikke verten).
    var locked: Bool { active && room?.canControl == false }

    /// Regelen i rommet, til brikken i spilleren.
    var rule: String {
        guard let room else { return "" }
        if room.isHost { return "Du er verten: avspilling, pause og spoling gjelder for alle." }
        if room.isVote { return "Alle kan spille av, pause og spole – det gjelder for hele rommet." }
        return "\(room.host?.name ?? "Verten") styrer avspillingen. Du følger med automatisk – pause og spoling er låst."
    }

    // MARK: Livsløp

    func start() {
        guard loop == nil else { return }
        controller?.player.defaultRate = 1
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func stop() {
        stopped = true
        loop?.cancel()
        loop = nil
        if let player = controller?.player, player.rate == 0.95 || player.rate == 1.05 { player.rate = 1 }
    }

    // MARK: Takten

    private func tick() {
        guard let controller, !stopped else { return }
        // Rommet er borte (stengt, fjernet eller forlatt): fortsett alene.
        if session.code != code || session.gone != nil {
            let reason = session.gone
            controller.partyEnded(reason.map { "«Se sammen» er slutt: \($0)" } ?? "Du er ikke lenger i «Se sammen»-rommet")
            return
        }
        guard let r = session.room, let item = r.item else {
            setState(.waiting)
            return
        }
        let now = Date()
        if let moving = hostMovingTo {
            if item.id == moving.id || now.timeIntervalSince(moving.at) > 15 { hostMovingTo = nil } else { return }
        }

        // Rommet spiller noe annet: følg etter (alle, også verten – f.eks. når en avstemning valgte en ny tittel).
        if item.id != controller.itemId {
            let key = "\(item.id):\(r.playback.seq)"
            if r.started, openedFor != key {
                openedFor = key
                appliedSeq = -1
                armed = false
                quietUntil = now.addingTimeInterval(3)
                controller.partyOpen(itemId: item.id, at: max(0, session.expectedPosition(r)))
            }
            setState(.waiting)
            return
        }

        let player = controller.player
        guard !controller.isLoading, player.currentItem?.status == .readyToPlay, !controller.isSeeking else {
            setState(.waiting)
            return
        }
        let p = r.playback
        let expected = session.expectedPosition(r)
        let local = player.currentTime().seconds
        guard local.isFinite else { return }
        let playing = player.timeControlStatus != .paused
        let fresh = p.seq != appliedSeq

        if r.isHost {
            if fresh {
                appliedSeq = p.seq
                // Noen andre pauset / spilte / spolte (stemmerom): gjør det her også.
                if p.by != r.you, p.action != "sync", armed {
                    if abs(local - expected) > 0.5 { seek(to: expected) }
                    if p.playing, !playing { play() }
                    if !p.playing, playing { pause() }
                    lastLocal = now
                    return
                }
            }
            if !armed {
                arm()
                return
            }
            guard r.started else {
                setState(playing ? .synced : .paused)
                return
            }
            if now.timeIntervalSince(lastLocal) < 1.5 || now.timeIntervalSince(lastSync) < 4 {
                setState(playing ? .synced : .paused)
                return
            }
            let off = playing ? abs(local - expected) : abs(local - p.position)
            if playing != p.playing || off > Self.hostDrift {
                lastSync = now
                send("sync", position: local, playing: playing)
            }
            setState(playing ? .synced : .paused)
            return
        }

        if fresh { appliedSeq = p.seq }
        defer { if !armed { arm() } }
        if !p.playing {
            if playing { pause() }
            if abs(local - expected) > 0.75 { seek(to: expected) }
            setState(.paused)
            return
        }
        if !playing, now.timeIntervalSince(playFailedAt) > 3 {
            play()
            if player.timeControlStatus == .paused { playFailedAt = now }
        }
        let drift = local - expected
        if abs(drift) > Self.hardDrift, now.timeIntervalSince(lastHardSeek) > 2.5 {
            lastHardSeek = now
            setRate(1)
            // Spoling tar tid (en HLS-transkoding kan starte på nytt): sikt litt foran.
            seek(to: max(0, expected + controller.lastSeekDuration))
            setState(.catching)
        } else if abs(drift) > Self.softDrift {
            if playing { setRate(drift > 0 ? 0.95 : 1.05) }
            setState(.catching)
        } else {
            setRate(1)
            setState(playing ? .synced : .waiting)
        }
    }

    private func arm() {
        armed = true
        quietUntil = Date().addingTimeInterval(1.5)
    }

    private func setState(_ next: SyncState) {
        if state != next { state = next }
    }

    // MARK: Handlinger på spilleren (ikke sendt til rommet)

    private func seek(to seconds: Double) {
        quietUntil = Date().addingTimeInterval(1.5)
        controller?.partySeek(to: seconds)
    }

    private func play() {
        quietUntil = Date().addingTimeInterval(1.5)
        controller?.player.play()
    }

    private func pause() {
        quietUntil = Date().addingTimeInterval(1.5)
        controller?.player.pause()
    }

    private func setRate(_ rate: Float) {
        guard let player = controller?.player, player.timeControlStatus != .paused, player.rate != rate else { return }
        player.rate = rate
    }

    private func send(_ action: String, position: Double, playing: Bool? = nil) {
        let session = self.session
        Task { @MainActor [weak self] in
            do {
                try await session.playback(action, position: position, playing: playing)
            } catch {
                self?.controller?.flash(error.localizedDescription)
            }
        }
    }

    // MARK: Brukerens handlinger

    /// Før brukerens spill av / pause. false = ikke gjør det (spilleren har forklart hvorfor).
    func allowsToggle(wantsPlay: Bool) -> Bool {
        guard active, let room, let controller else { return true }
        // Tar igjen et rom som allerede spiller (f.eks. etter en avbrutt start): bare spill av her.
        if wantsPlay, room.playback.playing { return true }
        if !room.canControl {
            controller.flash(wantsPlay ? "Verten har satt visningen på pause" : "Verten styrer avspillingen i dette rommet")
            return false
        }
        lastLocal = Date()
        quietUntil = Date().addingTimeInterval(1.5)
        send(wantsPlay ? "play" : "pause", position: controller.player.currentTime().seconds)
        return true
    }

    /// Før brukerens spoling. false = ikke spol.
    func allowsSeek(to target: Double) -> Bool {
        guard active, let room, let controller else { return true }
        if !room.canControl {
            controller.flash("Bare verten kan spole i dette rommet")
            return false
        }
        lastLocal = Date()
        quietUntil = Date().addingTimeInterval(1.5)
        send("seek", position: max(0, target))
        return true
    }

    /// Spill av / pause som ikke gikk gjennom knappene våre (systemets kontroller på Apple TV, låseskjermen).
    func localPlayStateChanged(paused: Bool) {
        guard active, armed, Date() > quietUntil, let room, let controller, !controller.isLoading else { return }
        let duration = controller.totalDuration
        if paused, duration > 0, controller.currentTime >= duration - 1.5 { return }
        // Samme tilstand som rommet: ingenting å gjøre.
        if paused != room.playback.playing { return }
        if room.canControl {
            lastLocal = Date()
            send(paused ? "pause" : "play", position: controller.player.currentTime().seconds)
        } else {
            // Takten setter tilstanden tilbake om et øyeblikk.
            controller.flash(paused ? "Verten styrer avspillingen i dette rommet" : "Verten har satt visningen på pause")
        }
    }

    /// Verten gikk til neste / forrige episode: flytt rommet dit.
    func hostMoved(to itemId: String) {
        guard isHost else { return }
        hostMovingTo = (itemId, Date())
        appliedSeq = -1
        armed = false
        Task { await session.hostMoved(to: itemId) }
    }
}
