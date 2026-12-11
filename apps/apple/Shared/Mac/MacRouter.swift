#if os(macOS)
import SwiftUI
import Observation

// Navigasjonen i Mac-appen følger adressene i webklienten (App.tsx): én side om gangen i innholdsfeltet, med
// tilbake/frem som i nettleseren (⌘[ og ⌘]). Sidepanelet og toppfeltet leser hvilken side som er åpen.

enum MacLibraryTab: String, Hashable, CaseIterable, Identifiable {
    case recommended, library, collections, categories
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommended: "Anbefalt"
        case .library: "Bibliotek"
        case .collections: "Samlinger"
        case .categories: "Kategorier"
        }
    }

    /// Fanene i kapselen (Kategorier nås fra sidepanelet › Sjangre).
    static let visible: [MacLibraryTab] = [.recommended, .library, .collections]
}

/// Et bibliotek fra `/api/libraries`, eller alle av en type («Filmer» / «Serier» uten bibliotek).
struct MacLibraryRef: Hashable {
    var id: String?
    var name: String
    var kind: LibraryKind

    init(_ library: Library) {
        id = library.id
        name = library.name
        kind = library.type == "shows" ? .shows : .movies
    }

    init(kind: LibraryKind) {
        id = nil
        name = kind.title
        self.kind = kind
    }
}

/// Filtrene i Bibliotek-fanen (som `?genre=…&sort=…&order=…&unplayed=1&favorite=1` på web).
struct MacLibraryFilters: Hashable {
    var genre: String?
    var sort: String?
    var order: String?
    var unplayed = false
    var favorite = false

    static let none = MacLibraryFilters()

    var isEmpty: Bool { self == .none }
}

/// Sidene i innstillingene – samme menyer, grupper, rekkefølge, ikoner og farger som web/src/pages/settings/nav.ts.
/// «Denne nettleseren» heter «Denne Macen» her, og har i tillegg Nedlastinger (filmer og episoder lagret på Macen).
enum MacSettingsPage: String, Hashable, CaseIterable, Identifiable {
    // «<brukernavn>» (kontoen)
    case konto, innlogging, enheter, profiler
    // Denne Macen (web: «Denne nettleseren» – Utseende, Avspilling, Undertekster)
    case generelt, avspilling, undertekster, nedlastinger
    // «<servernavn>»: Generelt øverst, så underoverskriftene
    case server
    case biblioteker, visning, metadata
    case transkoding, intro
    case fjerntilgang, brukere
    case direkteTV, gratisFilmer, plexSynk, nedlastere
    case oppgaver, avansert
    // Status
    case dashbord, aktivitet, foresporsler, historikk, statistikk, logger

    var id: String { rawValue }

    enum Group: CaseIterable { case user, mac, server, status }

    /// Underoverskriftene i servergruppen (`SERVER_SECTIONS` i nav.ts), i rekkefølge.
    static let serverSections = ["Bibliotek og innhold", "Avspilling og omkoding", "Tilgang og deling", "Tillegg", "Vedlikehold"]

    var group: Group {
        switch self {
        case .konto, .innlogging, .enheter, .profiler: .user
        case .generelt, .avspilling, .undertekster, .nedlastinger: .mac
        case .dashbord, .aktivitet, .foresporsler, .historikk, .statistikk, .logger: .status
        default: .server
        }
    }

    /// Underoverskriften i servergruppen (Generelt står øverst uten).
    var section: String? {
        switch self {
        case .biblioteker, .visning, .metadata: "Bibliotek og innhold"
        case .transkoding, .intro: "Avspilling og omkoding"
        case .fjerntilgang, .brukere: "Tilgang og deling"
        case .direkteTV, .gratisFilmer, .plexSynk, .nedlastere: "Tillegg"
        case .oppgaver, .avansert: "Vedlikehold"
        default: nil
        }
    }

    var isAdmin: Bool { group == .server || group == .status }

    /// Adressen under /settings/ på web.
    var webPath: String {
        switch self {
        case .konto: "konto"
        case .innlogging: "innlogging"
        case .enheter: "enheter"
        case .profiler: "profiler"
        case .generelt: "web/generelt"
        case .avspilling: "web/avspilling"
        case .undertekster: "web/undertekster"
        case .nedlastinger: "konto"
        case .server: "server/generelt"
        case .biblioteker: "server/biblioteker"
        case .visning: "server/visning"
        case .metadata: "server/metadata"
        case .transkoding: "server/transkoding"
        case .intro: "server/intro"
        case .fjerntilgang: "server/fjerntilgang"
        case .brukere: "server/brukere"
        case .direkteTV: "server/direkte-tv"
        case .gratisFilmer: "server/gratis-filmer"
        case .plexSynk: "server/plex-synk"
        case .nedlastere: "server/nedlastere"
        case .oppgaver: "server/oppgaver"
        case .avansert: "server/avansert"
        case .dashbord: "status/dashbord"
        case .aktivitet: "status/aktivitet"
        case .foresporsler: "status/foresporsler"
        case .historikk: "status/historikk"
        case .statistikk: "status/statistikk"
        case .logger: "status/logger"
        }
    }

    var title: String {
        switch self {
        case .konto: "Konto"
        case .innlogging: "Innlogging og sikkerhet"
        case .enheter: "Enheter"
        case .profiler: "Profiler"
        case .generelt: "Utseende"
        case .avspilling: "Avspilling"
        case .undertekster: "Undertekster"
        case .nedlastinger: "Nedlastinger"
        case .server: "Generelt"
        case .biblioteker: "Biblioteker"
        case .visning: "Forside og visning"
        case .metadata: "Metadata og plugins"
        case .transkoding: "Transkoding"
        case .intro: "Intro og forhåndsbilder"
        case .fjerntilgang: "Fjerntilgang"
        case .brukere: "Brukere og deling"
        case .direkteTV: "Direkte-TV"
        case .gratisFilmer: "Gratis filmer"
        case .plexSynk: "Plex-synk"
        case .nedlastere: "Sonarr og Radarr"
        case .oppgaver: "Planlagte oppgaver"
        case .avansert: "Avansert"
        case .dashbord: "Dashbord"
        case .aktivitet: "Aktivitet"
        case .foresporsler: "Forespørsler"
        case .historikk: "Historikk"
        case .statistikk: "Statistikk"
        case .logger: "Logger og varsler"
        }
    }

    /// Setningen under tittelen (`Page description` på web).
    var summary: String {
        switch self {
        case .konto: "Navnet og bildet ditt, passordet og koblingen til Skjold-kontoen."
        case .innlogging: "Logg inn uten passord med passkeys, en kode fra en annen enhet eller Skjold-kontoen."
        case .enheter: "Enheter som er logget inn. «Logg ut» tilbakekaller tilgangen med en gang."
        case .profiler: "Profilen din i «Hvem ser på?» og de andre i husstanden."
        case .generelt: "Appikonet, bildebufferen, tilkoblingen og versjonen du bruker på denne Macen."
        case .avspilling: "Kvalitet, neste episode, hopp over, lyd og temamusikk. Du kan alltid endre kvaliteten i spilleren."
        case .undertekster: "Når undertekster vises, og på hvilket språk. Gjelder kontoen din."
        case .nedlastinger: "Filmer og episoder lagret på denne Macen, så du kan se dem uten nett."
        case .server: "Navnet på serveren, språket for metadata, versjonen og systeminformasjon."
        case .biblioteker: "Mappene med filmer og serier, helsen deres og hvordan de skannes."
        case .visning: "Radene på forsiden, «Fortsett å se», når noe regnes som sett, samlinger og temamusikk – for alle brukerne."
        case .metadata: "Motoren som skanner og henter informasjon, kildene for metadata og undertekster, og plugins."
        case .transkoding: "Hvordan serveren gjør om video som enheten ikke kan spille direkte."
        case .intro: "Når intro, rulletekst og forhåndsbilder i tidslinjen lages, hvilke serier og filmer som har dem – og start jobbene selv."
        case .fjerntilgang: "Nå serveren utenfor hjemmenettet – med Skjold Cloud eller din egen adresse."
        case .brukere: "Hvem som har tilgang til serveren, og hva de kan gjøre."
        case .direkteTV: "TV-kanaler med programoversikt. Bare lovlige, gratis strømmer som kanalene selv tilbyr – Jellyfin åpner strømmene og leser tablåen."
        case .gratisFilmer: "Lovlige gratis filmer fra Internet Archive, offisielle YouTube-kanaler, Blender Studio og Wikimedia Commons. Strømmes rett fra kilden, og kan lastes ned til biblioteket."
        case .plexSynk: "Hold sett / ikke sett, hvor langt du har kommet og sist sett likt i Plex og Skjold – begge veier."
        case .nedlastere: "Koble til Sonarr og Radarr for kalenderen og for å søke etter og laste ned filmer og serier."
        case .oppgaver: "Vedlikehold kjører én oppgave om gangen innenfor vinduet, og stopper når vinduet slutter."
        case .avansert: "Valg du sjelden trenger: databasebufferen og «Logg inn med Skjold» med en egen OIDC-klient."
        case .dashbord: "Status for serveren, det som spilles nå og trafikken ut."
        case .aktivitet: "Det som spilles og kjører på serveren akkurat nå. Oppdateres automatisk."
        case .foresporsler: "Filmer og serier brukerne har bedt om. Godkjente forespørsler sendes til Sonarr eller Radarr med en gang."
        case .historikk: "Avsluttede avspillinger med metode, sett tid og logg."
        case .statistikk: "Hva som er sett, hvor lenge, og hva som spilles akkurat nå."
        case .logger: "Feil og advarsler fra skanninger, oppgaver, ffmpeg, Skjold Cloud og Jellyfin – og hele serverloggen."
        }
    }

    /// Innstillingene på siden (`keywords` i nav.ts) – brukes av søket øverst i menyen.
    var keywords: [String] {
        switch self {
        case .konto: ["Navn", "Profilbilde", "Passord", "Skjold-konto", "Logg ut"]
        case .innlogging: ["Passkeys", "Koble til en enhet", "Logg inn med Skjold"]
        case .enheter: ["Del enheten med husstanden", "Logg ut enhet", "IP-adresse"]
        case .profiler: ["Husstand", "Barneprofil", "Aldersgrense", "PIN-kode", "Ny profil"]
        case .generelt: ["Appikon", "Bildebuffer", "Tilkobling", "Foretrekk lokal forbindelse", "Bytt server", "Versjon"]
        case .avspilling: ["Kvalitet hjemme", "Kvalitet utenfra", "Spill av neste episode automatisk", "Hopp over", "Intro", "Sammendrag", "Rulletekst", "Reklamepauser", "Spol tilbake når du fortsetter", "Lydspråk", "Temamusikk"]
        case .undertekster: ["Vis undertekster", "Undertekstspråk"]
        case .nedlastinger: ["Brukt plass", "Slett alle nedlastinger"]
        case .server: ["Servernavn", "Metadataspråk", "Versjon", "Se etter oppdateringer", "Medie-motor", "Systeminformasjon", "Plattform", "ffmpeg", "Grafikkenheter", "Datamappe"]
        case .biblioteker: ["Legg til bibliotek", "Skann alle", "Skann biblioteker automatisk", "Skann jevnlig", "Papirkurv", "Tillat sletting av media", "Rydd i katalogen", "Uten treff", "Mapper å se på"]
        case .visning: ["Forsiden", "Fortsett å se", "Regnes som sett etter", "Samlinger", "Temamusikk på detaljsider"]
        case .metadata: ["Motor", "Jellyfin", "Plugins", "OpenSubtitles", "TMDB", "Undertekstfiler", "Plugin-kilder"]
        case .transkoding: ["Transkoderkvalitet", "Maskinvareakselerasjon", "HDR-tonemapping", "Maks samtidige transkodinger", "Nedlasting til enheter"]
        case .intro: ["Hopp over intro", "Intromarkører", "Rulletekstmarkører", "Trickplay", "Forhåndsbilder"]
        case .fjerntilgang: ["Skjold Cloud", "Ekstern adresse", "Egen adresse", "Cloudflare", "Lokal adresse", "Casting"]
        case .brukere: ["Legg til bruker", "Administrator", "Nytt passord", "Del serveren med familie og venner"]
        case .direkteTV: ["TV-kanaler", "TV-guide", "NRK", "M3U", "XMLTV", "Programoversikt"]
        case .gratisFilmer: ["Internet Archive", "YouTube", "Blender", "Wikimedia Commons"]
        case .plexSynk: ["Plex", "Synk nå", "Retning", "Webhook", "Sett og fremdrift"]
        case .nedlastere: ["Nedlastere", "Sonarr", "Radarr", "Kvalitetsprofil", "Rotmappe", "Brukere kan be om innhold"]
        case .oppgaver: ["Vedlikeholdsvindu", "Sikkerhetskopier databasen", "Optimaliser databasen", "Oppdater metadata"]
        case .avansert: ["Databasebuffer", "OIDC"]
        case .dashbord: ["Trenger oppmerksomhet", "Aktive strømmer", "Utgående trafikk", "Lagring"]
        case .aktivitet: ["Spilles nå", "Stopp avspilling", "Bakgrunnsoppgaver"]
        case .foresporsler: ["Godkjenn", "Avslå", "Ventende"]
        case .historikk: ["FFmpeg-logg", "Fullført", "Delvis", "Avspillingshistorikk"]
        case .statistikk: ["Sett tid", "Mest sette filmer", "Mest sette serier", "Per bruker"]
        case .logger: ["Serverlogg", "Varsler", "Feil", "Advarsler"]
        }
    }

    /// Ikonet (SF Symbol for AIcon-navnet i nav.ts).
    var symbol: String {
        switch self {
        case .konto: "person"
        case .innlogging: "key"
        case .enheter: "display"
        case .profiler: "person.2"
        case .generelt: "macwindow"
        case .avspilling: "play"
        case .undertekster: "captions.bubble"
        case .nedlastinger: "arrow.down.to.line"
        case .server: "server.rack"
        case .biblioteker: "books.vertical"
        case .visning: "house"
        case .metadata: "puzzlepiece"
        case .transkoding: "cpu"
        case .intro: "film"
        case .fjerntilgang: "cloud"
        case .brukere: "person.2"
        case .direkteTV: "tv"
        case .gratisFilmer: "film.stack"
        case .plexSynk: "arrow.triangle.2.circlepath"
        case .nedlastere: "icloud.and.arrow.down"
        case .oppgaver: "clock"
        case .avansert: "slider.horizontal.3"
        case .dashbord: "gauge.with.dots.needle.33percent"
        case .aktivitet: "waveform.path.ecg"
        case .foresporsler: "tray"
        case .historikk: "calendar"
        case .statistikk: "chart.bar"
        case .logger: "doc.text"
        }
    }

    /// Fargen på ikonet (samme som `tint` i nav.ts).
    var tint: UInt32 {
        switch self {
        case .konto: 0x5E8BFF
        case .innlogging: 0xD9A441
        case .enheter: 0x8E7CFF
        case .profiler: 0xF472B6
        case .generelt: 0x64748B
        case .avspilling: 0x22C55E
        case .undertekster: 0xF59E0B
        case .nedlastinger: 0x14B8A6
        case .server: 0x64748B
        case .biblioteker: 0xD9A441
        case .visning: 0xF97316
        case .metadata: 0xEC4899
        case .transkoding: 0xEF4444
        case .intro: 0x8B80F5
        case .fjerntilgang: 0x38BDF8
        case .brukere: 0xA78BFA
        case .direkteTV: 0xE53935
        case .gratisFilmer: 0x10B981
        case .plexSynk: 0x22B8CF
        case .nedlastere: 0x14B8A6
        case .oppgaver: 0xF97316
        case .avansert: 0x94A3B8
        case .dashbord: 0x22C55E
        case .aktivitet: 0x0EA5E9
        case .foresporsler: 0xFB923C
        case .historikk: 0x6366F1
        case .statistikk: 0xD9A441
        case .logger: 0xF43F5E
        }
    }
}

enum MacRoute: Hashable {
    case home(activity: Bool)
    case library(MacLibraryRef, tab: MacLibraryTab, filters: MacLibraryFilters)
    case item(String)
    case person(String)
    case search(String)
    case collections
    case collection(String)
    case discover
    case favorites
    case downloads
    case calendar
    case request
    case party
    case liveTV
    case freeFilms
    case settings(MacSettingsPage)

    static let start = MacRoute.home(activity: false)

    /// Sider som hører til samme «side» (fanebytte erstatter i stedet for å legge til i historikken).
    func sameScreen(as other: MacRoute) -> Bool {
        switch (self, other) {
        case (.home, .home): return true
        case (.library(let a, _, _), .library(let b, _, _)): return a == b
        case (.search, .search): return true
        case (.settings, .settings): return true
        default: return self == other
        }
    }

    var isSettings: Bool {
        if case .settings = self { return true }
        return false
    }
}

@MainActor
@Observable
final class MacRouter {
    private(set) var back: [MacRoute] = []
    private(set) var forward: [MacRoute] = []
    private(set) var current: MacRoute = .start

    /// Teksten i søkefeltet i toppfeltet (delt med søkesiden).
    var searchText = ""
    /// «Legg til i samling …» fra et kort eller detaljsiden.
    var collectionPickerItem: ItemSummary?
    /// En handling detaljsiden skal åpne når den lastes («Rediger …», «Fiks treff …», «Last ned» fra kortmenyen).
    var pendingDetailAction: MacDetailAction?
    /// Kort melding nederst i vinduet (som `useToast` på web).
    private(set) var toast: MacToast?
    /// Øker når noe startes på serveren («Skann bibliotekfiler»): aktiviteten i toppfeltet spør med en gang
    /// (`pokeActivity` på web).
    var activityPoke = 0
    /// Biblioteket «Rediger …» og «Gi tilgang …» gjelder (`?rediger=` / `?bibliotek=` på web): tas med når
    /// innstillingssiden åpnes i nettleseren.
    var settingsQuery: MacSettingsQuery?

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    func go(_ route: MacRoute) {
        guard route != current else { return }
        withAnimation(.easeOut(duration: 0.22)) {
            back.append(current)
            if back.count > 100 { back.removeFirst() }
            forward.removeAll()
            current = route
        }
    }

    /// Bytter fane eller filtre på samme side uten nytt steg i historikken.
    func replace(_ route: MacRoute) {
        guard route != current else { return }
        current = route
    }

    func goBack() {
        guard let previous = back.popLast() else { return }
        withAnimation(.easeOut(duration: 0.22)) {
            forward.append(current)
            current = previous
        }
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        withAnimation(.easeOut(duration: 0.22)) {
            back.append(current)
            current = next
        }
    }

    func reset() {
        back.removeAll()
        forward.removeAll()
        current = .start
    }

    /// Åpner en side i innstillingene, med valg som følger med til nettleseren.
    func openSettings(_ page: MacSettingsPage, query: [URLQueryItem] = []) {
        settingsQuery = query.isEmpty ? nil : MacSettingsQuery(page: page, items: query)
        go(.settings(page))
    }

    func open(item id: String, action: MacDetailAction? = nil) {
        pendingDetailAction = action
        go(.item(id))
    }

    func show(_ text: String, tone: MacToast.Tone = .info) {
        let toast = MacToast(text: text, tone: tone)
        withAnimation(.spring(duration: 0.3)) { self.toast = toast }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if self.toast?.id == toast.id {
                withAnimation(.easeOut(duration: 0.2)) { self.toast = nil }
            }
        }
    }
}

struct MacSettingsQuery: Equatable {
    var page: MacSettingsPage
    var items: [URLQueryItem]
}

enum MacDetailAction: String, Hashable {
    case edit, identify, download, subtitles
}

struct MacToast: Identifiable, Equatable {
    enum Tone { case info, success, error }
    let id = UUID()
    var text: String
    var tone: Tone
}

/// Data hele skallet bruker: bibliotekene (sidepanelet) og serverens moduler (Direkte-TV, Gratis filmer).
@MainActor
@Observable
final class MacShellData {
    private(set) var libraries: [Library]?
    private(set) var extras: MacSystemExtras?

    func load(_ model: AppModel) async {
        let api = model.api
        async let libs = try? api.libraries()
        async let info = try? api.macSystemExtras()
        let (l, i) = await (libs, info)
        if let l { libraries = l } else if libraries == nil { libraries = [] }
        if let i { extras = i }
    }

    /// Bibliotekene av én type (Filmer / Serier), i serverens rekkefølge.
    func libraries(of kind: LibraryKind) -> [Library] {
        (libraries ?? []).filter { ($0.type == "shows" ? LibraryKind.shows : .movies) == kind }
    }

    /// Biblioteket en tittel hører til når det bare finnes ett av sin type (sammendragene har ingen bibliotek-id).
    func library(for type: ItemType) -> MacLibraryRef {
        let kind: LibraryKind = type == .movie ? .movies : .shows
        let list = libraries(of: kind)
        return list.count == 1 ? MacLibraryRef(list[0]) : MacLibraryRef(kind: kind)
    }
}

extension MacRoute {
    /// Ruter fra de felles skjermene (`\.navigate`) til Mac-sidene.
    @MainActor
    init(_ route: Route, data: MacShellData) {
        switch route {
        case .item(let id): self = .item(id)
        case .person(let id): self = .person(id)
        case .library(let kind, let genre):
            let list = data.libraries(of: kind)
            let ref = list.count == 1 ? MacLibraryRef(list[0]) : MacLibraryRef(kind: kind)
            var filters = MacLibraryFilters.none
            filters.genre = genre
            self = .library(ref, tab: genre == nil ? .recommended : .library, filters: filters)
        }
    }
}
#endif
