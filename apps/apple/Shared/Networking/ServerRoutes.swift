import Foundation
import Observation
import SwiftUI

// Lokal forbindelse: appen kjenner flere adresser til samme server (den brukeren skrev inn, den eksterne og de lokale
// fra `GET /api/system/endpoints`) og velger den beste. Hjemme brukes den lokale, så appen virker like bra selv om
// internett er nede. En lokal adresse godtas bare når den svarer med samme `serverId` som serveren vi er logget inn på –
// da sendes tokenet aldri til en annen maskin med samme IP på et annet nett.
//
// Ruten velges ved oppstart, når nettet endres (NetworkMonitor), når appen kommer i forgrunnen og når en forespørsel
// feiler med nettverksfeil (APIClient.failover). Den byttes bare mellom forespørsler: `AppModel.api` lages på nytt for
// hver forespørsel, mens en spiller som går, beholder adressen den startet med (AVPlayer har den ferdige URL-en).

/// `GET /api/system/endpoints` (krever innlogging).
struct ServerEndpoints: Decodable, Sendable {
    var serverId: String
    var localUrls: [String]
    var remoteUrl: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverId = try c.decode(String.self, forKey: .serverId)
        localUrls = c.value(.localUrls, [])
        remoteUrl = c.optional(.remoteUrl)
    }

    enum CodingKeys: String, CodingKey { case serverId, localUrls, remoteUrl }
}

/// Adressene appen kan bruke for én server. Lagres i UserDefaults (ingen hemmeligheter).
struct ServerAddressSet: Codable, Equatable, Sendable {
    /// Fra `/api/system/info`. nil på eldre servere (da finnes det heller ingen lokale adresser).
    var serverId: String?
    /// Adressen brukeren skrev inn (også `serverURL` i AppModel).
    var entered: URL
    var remote: URL?
    var local: [URL] = []
    /// Lokale adresser appen fant selv på hjemmenettet (LocalDiscovery), når serveren ikke kjente noen.
    var found: [URL]? = nil

    /// Lokale adresser: serverens og de appen fant selv.
    var localCandidates: [URL] {
        ServerRoutes.unique(local + (found ?? []))
    }

    /// Alle adressene, uten like.
    var all: [URL] {
        ServerRoutes.unique([entered] + localCandidates + [remote].compactMap { $0 })
    }
}

enum ServerRouteKind: String, Codable, Sendable {
    case local, remote, entered
}

@MainActor
@Observable
final class ServerRoutes {
    /// Settet for serveren appen bruker (nil før en server er valgt).
    private(set) var addresses: ServerAddressSet?
    /// Adressen forespørslene går til nå.
    private(set) var active: URL?
    private(set) var kind: ServerRouteKind = .entered
    /// Siste sjekk fant ingen adresse som svarte.
    private(set) var unreachable = false
    private(set) var isChecking = false
    /// Leter etter serveren på hjemmenettet (LocalDiscovery).
    private(set) var isSearching = false
    /// Lokale adresser som ikke svarte ved siste sjekk.
    private(set) var silentLocal: [URL] = []
    /// Siste søk på hjemmenettet fant ikke serveren.
    private(set) var searchMissed = false

    /// «Foretrekk lokal forbindelse» (på som standard). Av: den innskrevne og den eksterne prøves først.
    var preferLocal: Bool {
        didSet {
            guard preferLocal != oldValue else { return }
            UserDefaults.standard.set(preferLocal, forKey: Self.preferLocalKey)
            Task { await evaluate(maxAge: 0) }
        }
    }

    /// Ny rute valgt: `SystemInfo` slik serveren svarte på den (riktig `isRemote` for kvaliteten).
    @ObservationIgnored var onRouteChange: ((SystemInfo) -> Void)?
    /// false på mobilnett uten Wi-Fi og kabel: da hoppes de lokale adressene over.
    @ObservationIgnored var allowsLocal: () -> Bool = { true }
    /// Demoen bruker ingen ruter.
    @ObservationIgnored var isEnabled: () -> Bool = { true }
    /// En VPN er på (bare for forklaringen: en VPN uten «tillat lokalt nettverk» stenger for hjemmenettet).
    @ObservationIgnored var vpnActive: () -> Bool = { false }
    /// Nettet vi sist lette på, og når: samme nett søkes høyst hvert tiende minutt.
    @ObservationIgnored private var lastSearch: (key: String, at: Date)?

    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var lastCheck = Date.distantPast

    nonisolated static let localTimeout: Double = 1.5
    nonisolated static let fallbackTimeout: Double = 4

    private static let setKey = "serverRoutes"
    private static let activeKey = "serverRouteActive"
    private static let preferLocalKey = "preferLocalConnection"

    init() {
        preferLocal = UserDefaults.standard.object(forKey: Self.preferLocalKey) as? Bool ?? true
    }

    // MARK: Settet

    /// Ved oppstart: settet for den lagrede serveren, og den sist brukte adressen hvis den hører til settet.
    func load(entered: URL) {
        var set = ServerAddressSet(serverId: nil, entered: entered)
        if let data = UserDefaults.standard.data(forKey: Self.setKey),
           let saved = try? JSONDecoder().decode(ServerAddressSet.self, from: data),
           Self.same(saved.entered, entered) {
            set = saved
        }
        addresses = set
        let last = UserDefaults.standard.string(forKey: Self.activeKey).flatMap { URL(string: $0) }
        if let last, let match = set.all.first(where: { Self.same($0, last) }) {
            active = match
            kind = Self.kind(of: match, in: set)
        } else {
            active = entered
            kind = .entered
        }
    }

    /// En server ble valgt på oppsettet (adressen svarte nettopp). Samme `serverId` som før: behold de lokale adressene.
    func connect(entered: URL, info: SystemInfo) {
        let old = addresses
        var set = ServerAddressSet(serverId: info.serverId, entered: entered, remote: Self.url(info.remoteUrl))
        if let id = info.serverId, old?.serverId == id {
            set.local = old?.local ?? []
            set.found = old?.found
        }
        addresses = set
        save()
        use(entered, kind: .entered)
        unreachable = false
    }

    /// Fra `/api/system/info` på ruten som brukes. Gir true når `serverId` er ny for settet (tokenet flyttes da).
    @discardableResult
    func learn(_ info: SystemInfo) -> Bool {
        guard var set = addresses else { return false }
        var newId = false
        if let id = info.serverId, id != set.serverId {
            // Lokale adresser fra en annen server hører ikke til denne.
            if set.serverId != nil {
                set.local = []
                set.found = nil
            }
            set.serverId = id
            newId = true
        }
        if let remote = Self.url(info.remoteUrl) { set.remote = remote }
        if set != addresses {
            addresses = set
            save()
        }
        return newId
    }

    /// Fra `/api/system/endpoints`. Gir true når de lokale adressene ble endret (da bør rutene sjekkes på nytt).
    @discardableResult
    func learn(_ endpoints: ServerEndpoints) -> Bool {
        guard var set = addresses, set.serverId == nil || set.serverId == endpoints.serverId else { return false }
        let local = Self.unique(endpoints.localUrls.compactMap { Self.url($0) })
        let changed = local != set.local
        set.serverId = endpoints.serverId
        set.local = local
        set.remote = Self.url(endpoints.remoteUrl)
        if set != addresses {
            addresses = set
            save()
        }
        return changed
    }

    func clear() {
        addresses = nil
        active = nil
        UserDefaults.standard.removeObject(forKey: Self.setKey)
        UserDefaults.standard.removeObject(forKey: Self.activeKey)
    }

    private func save() {
        guard let addresses, let data = try? JSONEncoder().encode(addresses) else { return }
        UserDefaults.standard.set(data, forKey: Self.setKey)
    }

    // MARK: Velg rute

    /// Sjekker rutene. `maxAge`: hopp over når forrige sjekk er nyere enn dette og fant en adresse (0 = alltid).
    /// Bare én sjekk om gangen; et kall mens en sjekk går, venter på den.
    func evaluate(maxAge: TimeInterval = 0) async {
        guard isEnabled(), addresses != nil else { return }
        if let inFlight {
            await inFlight.value
            if maxAge > 0 { return }
        }
        if maxAge > 0, !unreachable, Date().timeIntervalSince(lastCheck) < maxAge { return }
        let task = Task { await self.runCheck() }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    /// Oppstart: bare de lokale adressene (høyst ca. 1,5 s), så biblioteket hjemme lastes lokalt fra første stund.
    /// Ingenting her går ut av huset.
    func preferLocalAtLaunch() async {
        guard isEnabled(), preferLocal, allowsLocal(), let set = addresses, let id = set.serverId, !set.localCandidates.isEmpty else { return }
        if let hit = await Self.firstMatching(set.localCandidates, serverId: id, timeout: Self.localTimeout) {
            use(hit.url, kind: .local, info: hit.info)
        }
    }

    private func runCheck() async {
        guard let set = addresses else { return }
        isChecking = true
        defer {
            isChecking = false
            lastCheck = Date()
        }
        let locals = set.localCandidates
        let canLocal = allowsLocal() && set.serverId != nil && !locals.isEmpty
        silentLocal = []
        // 1. Hjemme: de lokale adressene, med kort tidsavbrudd. Godtas bare med riktig serverId.
        if preferLocal, canLocal, let id = set.serverId {
            if let hit = await Self.firstMatching(locals, serverId: id, timeout: Self.localTimeout) {
                use(hit.url, kind: .local, info: hit.info)
                return
            }
            silentLocal = locals
        }
        // 2. Ellers: den innskrevne, så den eksterne (og de lokale til slutt når «Foretrekk lokal» er av).
        var order = [set.entered] + [set.remote].compactMap { $0 }
        if !preferLocal, canLocal { order += locals }
        order = Self.unique(order)
        if let hit = await Self.firstInOrder(order, serverId: set.serverId, timeout: Self.fallbackTimeout) {
            use(hit.url, kind: Self.kind(of: hit.url, in: set), info: hit.info)
            // 3. Ikke lokalt, men på Wi-Fi eller kabel: let etter serveren på hjemmenettet i bakgrunnen.
            if !isLocal { searchLocalNetwork() }
            return
        }
        searchLocalNetwork()
        // Ingen svarte: behold ruten (den kan komme tilbake), men vis at vi ikke er tilkoblet.
        unreachable = true
    }

    /// Spør hjemmenettet etter serveren (LocalDiscovery) når ingen kjent lokal adresse svarte. Blokkerer ingenting:
    /// funnet byttes ruten til den lokale adressen, og den huskes til neste gang.
    private func searchLocalNetwork() {
        guard isEnabled(), preferLocal, allowsLocal(), !isSearching, let set = addresses, let id = set.serverId,
              let subnet = LocalDiscovery.currentSubnet() else { return }
        if let last = lastSearch, last.key == subnet.key, Date().timeIntervalSince(last.at) < 600 { return }
        lastSearch = (subnet.key, Date())
        let ports = LocalDiscovery.ports(for: set)
        isSearching = true
        searchMissed = false
        StartupLog.step("rute: leter etter serveren på \(subnet.key)")
        Task {
            let hit = await LocalDiscovery.scan(hosts: subnet.hosts, ports: ports, serverId: id)
            isSearching = false
            guard let hit else {
                searchMissed = true
                return
            }
            guard var current = addresses, current.serverId == id else { return }
            current.found = Self.unique([hit.url] + (current.found ?? []))
            addresses = current
            save()
            silentLocal = []
            StartupLog.step("rute: fant serveren på hjemmenettet \(hit.url.host() ?? "")")
            if preferLocal, !isLocal { use(hit.url, kind: .local, info: hit.info) }
        }
    }

    /// «Sjekk tilkoblingen»: let på hjemmenettet på nytt selv om vi nettopp gjorde det.
    func recheck() async {
        lastSearch = nil
        searchMissed = false
        await evaluate(maxAge: 0)
    }

    private func use(_ url: URL, kind: ServerRouteKind, info: SystemInfo? = nil) {
        if !Self.same(active, url) {
            StartupLog.step("rute: \(kind.rawValue) \(url.host() ?? "")")
        }
        active = url
        self.kind = kind
        unreachable = false
        UserDefaults.standard.set(url.absoluteString, forKey: Self.activeKey)
        if let info { onRouteChange?(info) }
    }

    /// En forespørsel mot `failed` feilet med nettverksfeil: sjekk rutene og gi en annen adresse å prøve én gang til
    /// (nil = ingen bedre). Brukes av `APIClient.failover`.
    func recover(after failed: URL) async -> URL? {
        guard isEnabled(), let set = addresses, set.all.contains(where: { Self.same($0, failed) }) else { return nil }
        // En annen forespørsel har alt byttet rute.
        if let active, !Self.same(active, failed) { return active }
        if let inFlight {
            // En sjekk går alt: vent på den i stedet for å starte en ny.
            await inFlight.value
        } else {
            // Nettopp sjekket uten at noe bedre fantes: ikke prøv igjen for hver forespørsel.
            if Date().timeIntervalSince(lastCheck) < 3 { return nil }
            await evaluate(maxAge: 0)
        }
        guard let active, !Self.same(active, failed), !unreachable else { return nil }
        return active
    }

    // MARK: Visning

    /// «Tilkoblet lokalt (192.168.1.20)» / «Tilkoblet via internett».
    var statusText: String {
        guard let active else { return "Ikke tilkoblet" }
        if unreachable { return "Får ikke kontakt med serveren" }
        if isLocal { return "Tilkoblet lokalt (\(active.host() ?? ""))" }
        return "Tilkoblet via internett"
    }

    /// Hvorfor appen ikke bruker den lokale adressen (vises under merket i Innstillinger). nil når alt er som det skal.
    var localNote: String? {
        guard preferLocal, active != nil, !isLocal, let set = addresses else { return nil }
        if !allowsLocal() { return "På mobilnett går tilkoblingen via internett. Lokal forbindelse brukes på Wi-Fi og kabel." }
        if set.serverId == nil { return "Serveren må oppdateres før appen kan bruke lokal forbindelse." }
        if isSearching { return "Leter etter serveren på hjemmenettet …" }
        var text: String
        if !silentLocal.isEmpty {
            let list = silentLocal.map { url in [url.host(), url.port.map(String.init)].compactMap { $0 }.joined(separator: ":") }
            text = "Den lokale adressen svarte ikke (\(list.joined(separator: ", ")))."
        } else if searchMissed {
            text = "Fant ikke serveren på dette nettet."
        } else {
            return nil
        }
        if vpnActive() {
            text += " En VPN er på: tillat lokalt nettverk (LAN) i VPN-appen, eller slå den av hjemme."
        } else if searchMissed {
            text += " En administrator kan legge inn «Lokal adresse» under Fjerntilgang i nettleseren."
        }
        return text
    }

    var isLocal: Bool {
        guard let active else { return false }
        return kind == .local || Self.isPrivateHost(active.host())
    }

    // MARK: Hjelpere

    /// Spør en adresse om `/api/system/info` uten token, med tidsavbrudd.
    nonisolated static func probe(_ url: URL, timeout: Double) async -> SystemInfo? {
        await withTaskGroup(of: SystemInfo?.self) { group in
            group.addTask { try? await APIClient(baseURL: url, token: nil, allowsFailover: false).systemInfo() }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Den første lokale adressen som svarer med riktig serverId (alle prøves samtidig).
    nonisolated static func firstMatching(_ urls: [URL], serverId: String, timeout: Double) async -> (url: URL, info: SystemInfo)? {
        await withTaskGroup(of: (URL, SystemInfo?).self, returning: (url: URL, info: SystemInfo)?.self) { group in
            for url in urls {
                group.addTask { (url, await probe(url, timeout: timeout)) }
            }
            for await (url, info) in group {
                if let info, info.serverId == serverId {
                    group.cancelAll()
                    return (url: url, info: info)
                }
            }
            return nil
        }
    }

    /// Prøver alle samtidig og velger den første i rekkefølgen som svarte (med riktig serverId når den er kjent).
    nonisolated static func firstInOrder(_ urls: [URL], serverId: String?, timeout: Double) async -> (url: URL, info: SystemInfo)? {
        let found = await withTaskGroup(of: (Int, SystemInfo?).self, returning: [Int: SystemInfo].self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask { (index, await probe(url, timeout: timeout)) }
            }
            var found: [Int: SystemInfo] = [:]
            for await (index, info) in group {
                guard let info, serverId == nil || info.serverId == serverId else { continue }
                found[index] = info
                if index == 0 {
                    group.cancelAll()
                    break
                }
            }
            return found
        }
        guard let best = found.keys.min(), let info = found[best] else { return nil }
        return (url: urls[best], info: info)
    }

    nonisolated static func url(_ text: String?) -> URL? {
        guard var text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host() != nil else { return nil }
        return url
    }

    nonisolated static func same(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b else { return false }
        return key(a) == key(b)
    }

    nonisolated static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert(key($0)).inserted }
    }

    private nonisolated static func key(_ url: URL) -> String {
        var text = url.absoluteString.lowercased()
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private static func kind(of url: URL, in set: ServerAddressSet) -> ServerRouteKind {
        if set.localCandidates.contains(where: { same($0, url) }) { return .local }
        if same(set.remote, url) { return .remote }
        return .entered
    }

    /// Adresser på hjemmenettet: private IPv4, .local/.lan/.home.arpa og lokale IPv6. Ikke 100.64/10 (Tailscale).
    nonisolated static func isPrivateHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !host.isEmpty else { return false }
        if host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, host.split(separator: ".").count == 4 {
            if parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) { return true }
            if parts[0] == 172, (16...31).contains(parts[1]) { return true }
            return false
        }
        return host.hasPrefix("fd") || host.hasPrefix("fc") || host.hasPrefix("fe80:")
    }
}

// MARK: - Visning i Innstillinger

/// Diskret merke for tilkoblingen: «Tilkoblet lokalt (192.168.1.20)» eller «Tilkoblet via internett». Liquid Glass
/// på iPhone, iPad og Apple TV; på Mac en kapsel med webens fyll og kant (ingen glass på Mac, 9.12.2026).
struct ConnectionRouteBadge: View {
    let routes: ServerRoutes

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: routes.isChecking ? "arrow.triangle.2.circlepath" : symbol)
                .foregroundStyle(tint)
            Text(routes.statusText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(font)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        #if os(macOS)
        .background(Capsule().fill(WebUI.fill))
        .overlay(Capsule().strokeBorder(WebUI.line, lineWidth: 1))
        #else
        .skjoldGlass(in: Capsule())
        #endif
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if routes.unreachable { return "exclamationmark.triangle" }
        return routes.isLocal ? "house" : "globe"
    }

    private var tint: Color {
        if routes.unreachable { return .orange }
        return routes.isLocal ? Theme.accent : .secondary
    }

    private var font: Font {
        #if os(tvOS)
        .system(size: 24, weight: .medium)
        #else
        .footnote.weight(.medium)
        #endif
    }

    private var horizontalPadding: CGFloat {
        #if os(tvOS)
        18
        #else
        10
        #endif
    }

    private var verticalPadding: CGFloat {
        #if os(tvOS)
        8
        #else
        4
        #endif
    }
}
