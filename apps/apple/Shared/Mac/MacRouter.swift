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

/// Sidene i innstillingene (samme grupper som web/src/pages/settings/nav.ts).
enum MacSettingsPage: String, Hashable, CaseIterable, Identifiable {
    case konto, innlogging, enheter, profiler
    case generelt, avspilling, undertekster, nedlastinger
    case server

    var id: String { rawValue }

    var title: String {
        switch self {
        case .konto: "Konto"
        case .innlogging: "Innlogging og sikkerhet"
        case .enheter: "Enheter"
        case .profiler: "Profiler"
        case .generelt: "Generelt"
        case .avspilling: "Avspilling"
        case .undertekster: "Undertekster"
        case .nedlastinger: "Nedlastinger"
        case .server: "Administrer server"
        }
    }

    var symbol: String {
        switch self {
        case .konto: "person.crop.circle"
        case .innlogging: "key"
        case .enheter: "desktopcomputer"
        case .profiler: "person.2"
        case .generelt: "globe"
        case .avspilling: "play"
        case .undertekster: "captions.bubble"
        case .nedlastinger: "arrow.down.to.line"
        case .server: "server.rack"
        }
    }

    /// Fargen på flisen (samme som `tint` i nav.ts).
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
        case .server: 0xEF4444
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
