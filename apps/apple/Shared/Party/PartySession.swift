import Foundation
import Observation

// «Se sammen»: rommet appen er med i. Én hendelsesstrøm (SSE) per rom for hele appen, delt av romvisningen og spilleren –
// strømmen er åpen så lenge du er i rommet, også når spilleren er lukket, til «Forlat rommet». Svar fra REST (velg, stem,
// pause …) brukes med en gang; strømmen tar igjen etterpå. Faller strømmen ut, prøver den igjen med økende pause og holder
// plassen i rommet med `heartbeat` mens den venter.

@MainActor
@Observable
final class PartySession {
    static let shared = PartySession()

    /// Rommet appen er med i (nil = ikke i noe rom).
    private(set) var code: String?
    private(set) var room: PartyRoom?
    /// Hendelsesstrømmen er åpen.
    private(set) var connected = false
    /// Rommet ble stengt, eller vi er ikke lenger med (grunnen på norsk).
    private(set) var gone: String?
    /// Kort melding til brukeren (feil fra serveren o.l.).
    var notice: String?

    /// iPhone: «Se sammen» vises som et ark.
    var isPresented = false
    /// Apple TV, iPad og Mac: økes når «Se sammen» skal vises (menyen/sidepanelet bytter side).
    private(set) var showRequest = 0
    /// Kode fra en lenke (`skjold://party?code=…`) som skal brukes når appen er klar.
    var pendingJoinCode: String?

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var samples: [Double] = []
    /// Serverens klokke minus vår (ms): den største av de siste målingene (den med minst nettforsinkelse).
    @ObservationIgnored private(set) var clockOffset: Double = 0
    /// Hvor mange romvisninger som er synlige – bare da åpner «Start» spilleren av seg selv (som på nettet).
    @ObservationIgnored var visibleRoomViews = 0
    @ObservationIgnored private var lastStartSeq: Int?

    private init() {}

    static let streamSession: URLSession = {
        let config = URLSessionConfiguration.default
        // Serveren sender `ping` hvert 15. sekund – stille lenger enn dette betyr at forbindelsen er borte.
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 60 * 60 * 24
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        DemoURLProtocol.install(in: config)
        return URLSession(configuration: config)
    }()

    private var api: APIClient? { model?.api }

    // MARK: Klokke og tidslinje

    /// Servertid nå (ms).
    func serverNow() -> Double {
        Date().timeIntervalSince1970 * 1000 + clockOffset
    }

    private func sample(_ serverTime: Double) {
        guard serverTime > 0 else { return }
        samples.append(serverTime - Date().timeIntervalSince1970 * 1000)
        if samples.count > 12 { samples.removeFirst() }
        clockOffset = samples.max() ?? 0
    }

    /// Posisjonen rommet forventer akkurat nå (sekunder).
    func expectedPosition(_ room: PartyRoom? = nil) -> Double {
        guard let p = (room ?? self.room)?.playback else { return 0 }
        return p.playing ? p.position + (serverNow() - p.at) / 1000 * p.rate : p.position
    }

    // MARK: Vise «Se sammen»

    /// Viser «Se sammen»: ark på iPhone, egen side i sidepanelet på iPad, Mac og Apple TV.
    func show() {
        // Demoen («Prøv uten server») har ingen rom å vise.
        if DemoMode.isActive {
            DemoMode.presentUnavailableNotice()
            return
        }
        #if os(iOS)
        if PhoneMetrics.regular, #available(iOS 18, *) {
            model?.selectedTab = .party
        } else {
            isPresented = true
        }
        #elseif os(macOS)
        model?.selectedTab = .party
        #else
        showRequest += 1
        #endif
    }

    /// Webadressen til invitasjonen: `<server>/se-sammen/<kode>`.
    func inviteURL(_ code: String) -> URL? {
        api?.url("/se-sammen/\(code)")
    }

    // MARK: Inn og ut av rom

    /// Åpner et nytt rom (eventuelt med en tittel) og går inn i det.
    func create(mode: PartyMode, itemId: String? = nil) async throws {
        if DemoMode.isActive { throw DemoMode.unavailableError }
        guard let api else { return }
        let room = try await api.partyCreate(mode: mode, itemId: itemId)
        enter(room)
    }

    /// Lager et rom med denne filmen / serien (serier: neste episode) og viser det.
    func start(with item: ItemSummary, mode: PartyMode = .host) async {
        if DemoMode.isActive {
            DemoMode.presentUnavailableNotice()
            return
        }
        guard let api else { return }
        do {
            guard let id = try await api.partyPlayableId(for: item) else {
                notice = "Fant ingen episode å se"
                return
            }
            // Er jeg allerede vert i et rom uten tittel, brukes det rommet.
            if let room, let code, room.isHost, gone == nil {
                if room.isVote {
                    apply(try await api.partySuggest(code, itemId: id))
                } else {
                    apply(try await api.partySetItem(code, itemId: id))
                }
            } else {
                try await create(mode: mode, itemId: id)
            }
            show()
        } catch {
            notice = error.localizedDescription
        }
    }

    /// Velger (verten) eller foreslår (stemmerom) en tittel i rommet jeg er i.
    func pick(_ item: ItemSummary) async throws {
        guard let api, let code, let room else { return }
        guard let id = try await api.partyPlayableId(for: item) else {
            throw APIError.server(status: 0, message: "Fant ingen episode å se")
        }
        if room.isVote {
            apply(try await api.partySuggest(code, itemId: id))
        } else {
            apply(try await api.partySetItem(code, itemId: id))
        }
    }

    /// Blir med i et rom med koden (eller en invitasjonslenke).
    func join(_ raw: String) async throws {
        if DemoMode.isActive { throw DemoMode.unavailableError }
        guard let api else { return }
        let code = PartyCode.extract(from: raw)
        guard code.count == PartyCode.length else {
            throw APIError.server(status: 0, message: "Koden har åtte tegn – bokstaver og tall.")
        }
        do {
            let room = try await api.partyJoin(code)
            enter(room)
        } catch APIError.notFound {
            throw APIError.server(status: 404, message: "Fant ikke rommet. Sjekk koden, eller be verten om en ny.")
        }
    }

    /// Rommene jeg er med i (for «Du er med i rommet …»).
    func myRooms() async -> [PartyRoom] {
        (try? await api?.partyRooms()) ?? []
    }

    /// Gjør `room` til rommet appen er i, og forlater et annet (ett rom om gangen).
    func enter(_ room: PartyRoom) {
        if let previous = code, previous != room.code {
            let api = self.api
            Task { try? await api?.partyLeave(previous) }
        }
        let changed = code != room.code
        code = room.code
        gone = nil
        if changed {
            self.room = nil
            lastStartSeq = room.playback.seq
        }
        apply(room)
        if changed || streamTask == nil { openStream(room.code) }
    }

    /// «Forlat rommet».
    func leave() async {
        guard let code else { return clear() }
        let api = self.api
        clear()
        try? await api?.partyLeave(code)
    }

    /// «Avslutt for alle» (verten).
    func end() async throws {
        guard let api, let code else { return }
        try await api.partyEnd(code)
        clear()
    }

    /// Lukker meldingen om at rommet er stengt og går tilbake til start.
    func dismissGone() {
        clear()
    }

    /// Utlogging / bytte av profil eller server: glem rommet lokalt.
    func clear() {
        streamTask?.cancel()
        streamTask = nil
        code = nil
        room = nil
        gone = nil
        connected = false
        lastStartSeq = nil
    }

    private func markGone(_ reason: String) {
        streamTask?.cancel()
        streamTask = nil
        connected = false
        gone = reason
    }

    // MARK: Romhandlinger (REST)

    func setItem(_ itemId: String) async throws {
        guard let api, let code else { return }
        apply(try await api.partySetItem(code, itemId: itemId))
    }

    func startPlayback(position: Double? = 0) async throws {
        guard let api, let code else { return }
        apply(try await api.partyStart(code, position: position))
    }

    func playback(_ action: String, position: Double, playing: Bool? = nil) async throws {
        guard let api, let code else { return }
        apply(try await api.partyPlayback(code, action: action, position: position, playing: playing))
    }

    func makeHost(_ member: PartyMember) async throws {
        guard let api, let code else { return }
        apply(try await api.partySetHost(code, userId: member.id))
    }

    func vote(_ suggestion: PartySuggestion) async throws {
        guard let api, let code else { return }
        apply(try await api.partyVote(code, itemId: suggestion.mine ? nil : suggestion.item.id))
    }

    func removeSuggestion(_ suggestion: PartySuggestion) async throws {
        guard let api, let code else { return }
        apply(try await api.partyRemoveSuggestion(code, itemId: suggestion.item.id))
    }

    func startLeader() async throws {
        guard let api, let code else { return }
        apply(try await api.partyWinner(code))
    }

    /// Verten flytter rommet til en annen tittel (neste episode): alle spillerne følger etter.
    func hostMoved(to itemId: String) async {
        guard let api, let code, room?.isHost == true, room?.item?.id != itemId else { return }
        do {
            apply(try await api.partySetItem(code, itemId: itemId))
            apply(try await api.partyStart(code, position: 0))
        } catch {
            notice = error.localizedDescription
        }
    }

    // MARK: Tilstand

    /// Et svar (REST eller strømmen): nyere enn det vi har → vis det nå.
    func apply(_ next: PartyRoom) {
        guard next.code == code else { return }
        sample(next.serverTime)
        if let current = room, current.serverTime > next.serverTime, current.playback.seq >= next.playback.seq { return }
        room = next
        autoOpenPlayerIfStarted(next)
    }

    /// «Start» (verten, eller et forslag med flertall): alle som ser på rommet går til spilleren.
    private func autoOpenPlayerIfStarted(_ room: PartyRoom) {
        let seq = room.playback.seq
        defer { lastStartSeq = seq }
        guard let previous = lastStartSeq, previous != seq else { return }
        guard room.started, room.playback.action == "start", room.item != nil, visibleRoomViews > 0 else { return }
        if let active = PlayerController.active, active.partySync?.code == room.code { return }
        watch()
    }

    /// Åpner spilleren for rommets tittel ved rommets posisjon («Se med»).
    func watch() {
        guard let room, let code, let item = room.item, let model else { return }
        if let active = PlayerController.active, active.partySync?.code == code, active.itemId == item.id { return }
        model.play(item.id, startPosition: max(0, expectedPosition(room)), partyCode: code)
    }

    // MARK: Hendelsesstrømmen

    private func openStream(_ code: String) {
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            await self?.runStream(code)
        }
    }

    private func runStream(_ code: String) async {
        var delay: Double = 1
        while !Task.isCancelled, self.code == code, gone == nil {
            guard let api, let request = try? api.partyEventsRequest(code) else { return }
            do {
                let (bytes, response) = try await Self.streamSession.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 403 || status == 404 || status == 401 {
                    if await handleRefused(code, status: status) { continue }
                    return
                }
                guard status == 200 else { throw URLError(.badServerResponse) }
                connected = true
                delay = 1
                var event = "message"
                for try await line in bytes.lines {
                    if Task.isCancelled || self.code != code { break }
                    if line.hasPrefix("event:") {
                        event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    } else if line.hasPrefix("data:") {
                        let data = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
                        handle(event: event, data: data, code: code)
                        event = "message"
                        if gone != nil { break }
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                // Faller ut (nettverk, bakgrunn): prøv igjen under.
            }
            connected = false
            guard !Task.isCancelled, self.code == code, gone == nil else { return }
            // Hold plassen i rommet og hent siste tilstand mens strømmen er nede.
            await refreshWithoutStream(code)
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 15)
        }
    }

    private func handle(event: String, data: Data, code: String) {
        let decoder = JSONDecoder()
        switch event {
        case "state":
            if let room = try? decoder.decode(PartyRoom.self, from: data) { apply(room) }
        case "ping":
            if let clock = try? decoder.decode(PartyClock.self, from: data) { sample(clock.serverTime) }
        case "closed":
            let reason = (try? decoder.decode(PartyReason.self, from: data))?.reason
            markGone(reason ?? "Rommet er stengt")
        case "removed":
            let reason = (try? decoder.decode(PartyReason.self, from: data))?.reason
            markGone(reason ?? "Du er ikke lenger med i rommet")
        default:
            break
        }
    }

    /// Strømmen ble nektet: kanskje ble vi fjernet mens appen sov – prøv å bli med igjen. Returnerer true for nytt forsøk.
    private func handleRefused(_ code: String, status: Int) async -> Bool {
        guard let api else { return false }
        if status == 401 {
            markGone("Økten er utløpt. Logg inn på nytt.")
            return false
        }
        do {
            let room = try await api.partyJoin(code)
            apply(room)
            return true
        } catch APIError.notFound {
            markGone("Rommet finnes ikke lenger. Det kan være avsluttet.")
        } catch {
            markGone(error.localizedDescription)
        }
        return false
    }

    private func refreshWithoutStream(_ code: String) async {
        guard let api else { return }
        if let clock = try? await api.partyHeartbeat(code) { sample(clock.serverTime) }
        do {
            let room = try await api.partyRoom(code)
            apply(room)
        } catch APIError.notFound {
            markGone("Rommet finnes ikke lenger. Det kan være avsluttet.")
        } catch {
            // Fortsatt uten nett – prøv igjen.
        }
    }
}

private struct PartyReason: Decodable { var reason: String? }
