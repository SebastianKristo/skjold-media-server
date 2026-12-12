import Foundation

// Demo-serveren: svarer på API-et i docs/API.md med innebygd innhold, helt i minnet. Fremdrift, «sett», favoritter,
// vurderinger og innstillinger huskes så lenge appen kjører (og nullstilles når demoen startes på nytt).
//
// Innhold: Blender Foundations åpne filmer (© Blender Foundation | CC BY) – sju filmer, serien «Blender Open Movies»
// (de samme filmene som to sesonger) og «Smakebiter» (korte klipp). Beskrivelsene er skrevet for demoen. Rollelisten er
// oppdiktet og hører ikke til de ekte filmene.

/// Et svar fra demo-serveren.
struct DemoResponse {
    var status: Int
    var data: Data
    var contentType: String

    static func json(_ object: [String: Any], status: Int = 200) -> DemoResponse {
        encode(object, status: status)
    }

    static func json(_ object: [Any], status: Int = 200) -> DemoResponse {
        encode(object, status: status)
    }

    private static func encode(_ object: Any, status: Int) -> DemoResponse {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [])
        else {
            return DemoResponse(status: 500, data: Data("{\"error\":\"Demoen kunne ikke lage svaret.\"}".utf8),
                                contentType: "application/json; charset=utf-8")
        }
        return DemoResponse(status: status, data: data, contentType: "application/json; charset=utf-8")
    }

    static var ok: DemoResponse { json(["ok": true]) }
    static var unavailable: DemoResponse { json(["error": DemoMode.unavailableMessage], status: 403) }
    static var notFound: DemoResponse { json(["error": "Fant ikke innholdet i demoen."], status: 404) }
}

final class DemoServer: @unchecked Sendable {
    static let shared = DemoServer()

    // MARK: Innhold

    struct Role {
        let personId: String
        let role: String
    }

    struct Item {
        let id: String
        let type: String
        let title: String
        let year: Int
        let genres: [String]
        let overview: String
        let tagline: String?
        let runtime: Double?
        let rating: Double?
        let officialRating: String?
        let hue: Int
        /// Videoadresser i rekkefølge: første forsøk, reserve, siste reserve (se `playback`).
        let videos: [String]
        let premiereDate: String
        let addedAt: String
        let cast: [Role]
        var showId: String?
        var showTitle: String?
        var seasonId: String?
        var seasonNumber: Int?
        var episodeNumber: Int?
        /// Hvilket bilde serien/filmen har (episoder og sesonger bruker seriens).
        var artworkId: String
    }

    struct Person {
        let id: String
        let name: String
        let hue: Int
    }

    struct UserState {
        var played = false
        var position: Double = 0
        var lastPlayedAt: String?
        var favorite = false
        var playCount = 0
    }

    private let lock = NSLock()
    private var items: [String: Item] = [:]
    /// Filmer og serier i fast rekkefølge.
    private var topLevel: [String] = []
    /// Serie → sesonger, sesong → episoder.
    private var children: [String: [String]] = [:]
    private var people: [String: Person] = [:]
    private var personOrder: [String] = []
    private var state: [String: UserState] = [:]
    private var preferences: [String: Any] = [:]
    private var ratings: [String: Int] = [:]
    /// «Fjern fra Nylig sett» i demoen (filmer, episoder og seriene deres).
    private var hiddenWatched: Set<String> = []
    /// Direkte-TV: kanaler, tablå og opptak (DemoLiveTV.swift).
    private let liveTV = DemoLiveTV()

    private init() {
        buildCatalog()
        resetState()
    }

    /// Ny demo: fremdrift, favoritter og innstillinger tilbake til start.
    func reset() {
        lock.withLock {
            resetState()
            liveTV.reset()
        }
    }

    // MARK: Datoer

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func iso(_ date: Date) -> String { isoFormatter.string(from: date) }

    private static func iso(daysAgo days: Double, hours: Double = 0) -> String {
        iso(Date().addingTimeInterval(-(days * 86_400 + hours * 3_600)))
    }

    private static func day(offset days: Int) -> String {
        dayFormatter.string(from: Date().addingTimeInterval(Double(days) * 86_400))
    }

    // MARK: Katalogen

    private static let credit = "\n\n© Blender Foundation | CC BY"

    private func buildCatalog() {
        let names: [(String, String)] = [
            ("demo-p1", "Ingrid Solvang"), ("demo-p2", "Mats Brekke"), ("demo-p3", "Selma Aune"),
            ("demo-p4", "Jonas Hovde"), ("demo-p5", "Thea Moland"), ("demo-p6", "Eirik Fjell"),
            ("demo-p7", "Nora Strandli"), ("demo-p8", "Henrik Dahle"), ("demo-p9", "Amalie Rønning"),
            ("demo-p10", "Olav Kvamme"), ("demo-p11", "Live Tangen"), ("demo-p12", "Sander Berg"),
        ]
        for (index, entry) in names.enumerated() {
            people[entry.0] = Person(id: entry.0, name: entry.1, hue: index)
            personOrder.append(entry.0)
        }
        func r(_ person: String, _ role: String) -> Role { Role(personId: person, role: role) }

        // Siste adresse i hver liste er felles reserve (Big Buck Bunny), i tilfelle begge filmens egne adresser feiler.
        let reserve = "https://archive.org/download/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4"

        let movies: [Item] = [
            movie("demo-elephants-dream", "Elephants Dream", year: 2006, premiere: "2006-03-24", runtime: 654,
                  genres: ["Animasjon", "Science fiction"], rating: 6.4, age: "9", hue: 0, addedDaysAgo: 30,
                  tagline: "En maskin uten ende.",
                  overview: "Den gamle Proog viser unge Emo rundt i en uendelig maskin av kabler, dører og merkelige rom. Proog mener han vet hvordan alt henger sammen – men ser de to egentlig den samme verdenen? Den første åpne animasjonsfilmen, laget med fri programvare.",
                  cast: [r("demo-p2", "Proog"), r("demo-p4", "Emo")],
                  videos: ["https://download.blender.org/ED/elephantsdream-720-h264-st-aac.mov",
                           "https://archive.org/download/ElephantsDream/ed_1024_512kb.mp4", reserve]),
            movie("demo-big-buck-bunny", "Big Buck Bunny", year: 2008, premiere: "2008-05-30", runtime: 596,
                  genres: ["Animasjon", "Komedie", "Familie"], rating: 7.2, age: "A", hue: 1, addedDaysAgo: 20,
                  tagline: "Ikke tirr en snill kanin.",
                  overview: "En stor og godlynt kanin vil bare nyte en fin dag i skogen. Da tre bøllete smågnagere ødelegger idyllen, legger han en plan for en lun – og svært grundig – hevn.",
                  cast: [r("demo-p10", "Kaninen"), r("demo-p11", "Frank"), r("demo-p12", "Rinky"), r("demo-p3", "Gimera")],
                  videos: ["https://archive.org/download/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4",
                           "https://download.blender.org/peach/bigbuckbunny_movies/big_buck_bunny_720p_h264.mov",
                           "https://download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_640x360.m4v"]),
            movie("demo-sintel", "Sintel", year: 2010, premiere: "2010-09-27", runtime: 888,
                  genres: ["Animasjon", "Fantasy", "Eventyr"], rating: 7.5, age: "12", hue: 2, addedDaysAgo: 14,
                  tagline: "Noen ganger finner du det du leter etter.",
                  overview: "Den unge vandreren Sintel leter etter den lille dragen hun en gang reddet og mistet. Jakten fører henne gjennom snøstorm, travle markeder og høye fjell – og frem til et valg hun ikke kunne forutse.",
                  cast: [r("demo-p1", "Sintel"), r("demo-p6", "Sjamanen"), r("demo-p9", "Unge Sintel")],
                  videos: ["https://archive.org/download/Sintel/sintel-2048-surround.mp4",
                           "https://archive.org/download/Sintel/sintel-2048-stereo_512kb.mp4", reserve]),
            movie("demo-tears-of-steel", "Tears of Steel", year: 2012, premiere: "2012-09-26", runtime: 734,
                  genres: ["Science fiction", "Action"], rating: 6.2, age: "12", hue: 3, addedDaysAgo: 10,
                  tagline: "Å redde verden begynner med et brudd.",
                  overview: "I et fremtidig Amsterdam prøver en gruppe forskere og soldater å stanse en robothær – ved å gjenskape øyeblikket da to mennesker gikk fra hverandre. Spilt inn med skuespillere og effekter laget i Blender.",
                  cast: [r("demo-p5", "Celia"), r("demo-p8", "Thom"), r("demo-p2", "Barley"), r("demo-p7", "Kapteinen")],
                  videos: ["https://download.blender.org/demo/movies/ToS/tears_of_steel_720p.mov",
                           "https://archive.org/download/Tears-of-Steel/tears_of_steel_720p.mp4", reserve]),
            movie("demo-cosmos-laundromat", "Cosmos Laundromat", year: 2015, premiere: "2015-08-10", runtime: 730,
                  genres: ["Animasjon", "Komedie", "Fantasy"], rating: 7.0, age: "12", hue: 4, addedDaysAgo: 6,
                  tagline: "Et nytt liv – én vask unna.",
                  overview: "Sauen Franck er lei av livet på en forblåst øy. Da en mystisk selger dukker opp med et tilbud om et helt nytt liv, åpner det seg en dør til verdener ingen sau har sett før.",
                  cast: [r("demo-p12", "Franck"), r("demo-p4", "Victor")],
                  videos: ["https://archive.org/download/cosmos-laundromat/Cosmos%20Laundromat.mp4",
                           "https://archive.org/download/CosmosLaundromatFirstCycle/Cosmos%20Laundromat%20-%20First%20Cycle%20%281080p%29.mp4",
                           reserve]),
            movie("demo-agent-327", "Agent 327: Operation Barbershop", year: 2017, premiere: "2017-05-15", runtime: 231,
                  genres: ["Animasjon", "Action", "Komedie"], rating: 7.4, age: "9", hue: 5, addedDaysAgo: 3,
                  tagline: "Saksene er ikke det farligste her.",
                  overview: "Hemmelig agent 327 sporer en forsvunnet kollega til en uskyldig frisørsalong i Amsterdam. Der inne er det ikke saksene man bør være mest redd for.",
                  cast: [r("demo-p8", "Agent 327"), r("demo-p10", "Boris Kloris")],
                  videos: ["https://archive.org/download/agent327operationbarbershop/agent327-1080.mp4",
                           "https://archive.org/download/agent327operationbarbershop/agent327.mp4", reserve]),
            movie("demo-spring", "Spring", year: 2019, premiere: "2019-04-04", runtime: 464,
                  genres: ["Animasjon", "Fantasy", "Familie"], rating: 7.6, age: "A", hue: 6, addedDaysAgo: 1,
                  tagline: "Våren kommer ikke av seg selv.",
                  overview: "En ung gjeterjente og hunden hennes møter eldgamle ånder som skal vekke våren. For å finne veien hjem må hun først våge å møte det hun er mest redd for.",
                  cast: [r("demo-p7", "Spring"), r("demo-p3", "Autumn, hunden")],
                  videos: ["https://archive.org/download/springopenmovie/springopenmovie.mp4",
                           "https://download.blender.org/demo/movies/SP/spring_hd.mp4", reserve]),
        ]
        for item in movies {
            items[item.id] = item
            topLevel.append(item.id)
        }

        // Serie 1: Blender Open Movies – de samme filmene, to sesonger.
        let showId = "demo-open-movies"
        let showTitle = "Blender Open Movies"
        items[showId] = Item(id: showId, type: "show", title: showTitle, year: 2006,
                             genres: ["Animasjon", "Kortfilm", "Eventyr", "Fantasy", "Komedie", "Familie"],
                             overview: "Blender Foundations åpne filmer samlet som en serie. Hver episode er en hel kortfilm, laget med fri programvare og delt slik at alle kan se, lære av og bruke den. Sesong 1 er de første filmene, sesong 2 de nyere." + Self.credit,
                             tagline: "Laget i det åpne.", runtime: nil, rating: 7.3, officialRating: "12", hue: 7, videos: [],
                             premiereDate: "2006-03-24", addedAt: Self.iso(daysAgo: 8), cast: [],
                             artworkId: showId)
        topLevel.append(showId)
        addSeason(showId: showId, showTitle: showTitle, number: 1, year: 2006, hue: 7,
                  films: ["demo-elephants-dream", "demo-big-buck-bunny", "demo-sintel", "demo-tears-of-steel"],
                  airDates: nil)
        addSeason(showId: showId, showTitle: showTitle, number: 2, year: 2015, hue: 7,
                  films: ["demo-cosmos-laundromat", "demo-agent-327", "demo-spring"], airDates: nil)

        // Serie 2: Smakebiter – korte klipp med «nye» episoder rundt dagens dato (Kalender og «Nylig utgitte»).
        let tasteId = "demo-smakebiter"
        let tasteTitle = "Smakebiter"
        items[tasteId] = Item(id: tasteId, type: "show", title: tasteTitle, year: 2010,
                              genres: ["Animasjon", "Kortfilm", "Action", "Science fiction", "Dokumentar", "Komedie"],
                              overview: "Korte klipp fra Blender-filmene: en trailer og to filmer i lommeformat. Fint når du bare har noen minutter." + Self.credit,
                              tagline: nil, runtime: nil, rating: 6.8, officialRating: "A", hue: 8, videos: [],
                              premiereDate: Self.day(offset: -5), addedAt: Self.iso(daysAgo: 2), cast: [],
                              artworkId: tasteId)
        topLevel.append(tasteId)
        let seasonId = "\(tasteId)-s1"
        items[seasonId] = Item(id: seasonId, type: "season", title: "Sesong 1", year: 2026, genres: ["Animasjon", "Kortfilm"],
                               overview: "Tre korte klipp.", tagline: nil, runtime: nil, rating: nil, officialRating: "A",
                               hue: 8, videos: [], premiereDate: Self.day(offset: -5), addedAt: Self.iso(daysAgo: 2),
                               cast: [], showId: tasteId, showTitle: tasteTitle, seasonId: nil, seasonNumber: 1,
                               episodeNumber: nil, artworkId: tasteId)
        children[tasteId] = [seasonId]
        let clips: [(String, String, Double, String, [String], [Role], Int)] = [
            ("Sintel – trailer", "Et kort blikk inn i Sintels reise: en jente, en drage og et løfte hun ikke vil bryte.", 52,
             "demo-sintel",
             ["https://download.blender.org/durian/trailer/sintel_trailer-720p.mp4",
              "https://download.blender.org/durian/trailer/sintel_trailer-480p.mp4", reserve],
             [r("demo-p1", "Sintel")], -5),
            ("Big Buck Bunny i lommeformat", "Hele Big Buck Bunny i liten oppløsning – laget for mobil og trege linjer.", 596,
             "demo-big-buck-bunny",
             ["https://download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_320x180.mp4",
              "https://archive.org/download/BigBuckBunny_328/BigBuckBunny_512kb.mp4", reserve],
             [r("demo-p10", "Kaninen")], -2),
            // Generisk tittel med vilje: viser at episodelistene da skriver bare «Episode 3» (ikke «3. Episode 3»)
            ("Episode 3", "Elephants Dream i mindre format, med Proog og Emo på vei gjennom maskinen.", 654,
             "demo-elephants-dream",
             ["https://download.blender.org/ED/elephantsdream-480-h264-st-aac.mov",
              "https://archive.org/download/ElephantsDream/ed_hd_512kb.mp4", reserve],
             [r("demo-p2", "Proog"), r("demo-p4", "Emo")], 0),
        ]
        var episodeIds: [String] = []
        for (index, clip) in clips.enumerated() {
            let id = "\(seasonId)e\(index + 1)"
            let base = items[clip.3]
            items[id] = Item(id: id, type: "episode", title: clip.0, year: 2026, genres: ["Animasjon", "Kortfilm"],
                             overview: clip.1 + Self.credit, tagline: nil, runtime: clip.2, rating: base?.rating,
                             officialRating: "A", hue: base?.hue ?? 8, videos: clip.4,
                             premiereDate: Self.day(offset: clip.6), addedAt: Self.iso(daysAgo: Double(-clip.6) + 0.1),
                             cast: clip.5, showId: tasteId, showTitle: tasteTitle, seasonId: seasonId, seasonNumber: 1,
                             episodeNumber: index + 1, artworkId: clip.3)
            episodeIds.append(id)
        }
        children[seasonId] = episodeIds
    }

    private func movie(_ id: String, _ title: String, year: Int, premiere: String, runtime: Double, genres: [String],
                       rating: Double, age: String, hue: Int, addedDaysAgo: Double, tagline: String, overview: String,
                       cast: [Role], videos: [String]) -> Item {
        Item(id: id, type: "movie", title: title, year: year, genres: genres, overview: overview + Self.credit,
             tagline: tagline, runtime: runtime, rating: rating, officialRating: age, hue: hue, videos: videos,
             premiereDate: premiere, addedAt: Self.iso(daysAgo: addedDaysAgo), cast: cast, showId: nil, showTitle: nil,
             seasonId: nil, seasonNumber: nil, episodeNumber: nil, artworkId: id)
    }

    /// En sesong der hver episode er en av filmene.
    private func addSeason(showId: String, showTitle: String, number: Int, year: Int, hue: Int, films: [String],
                           airDates: [String]?) {
        let seasonId = "\(showId)-s\(number)"
        items[seasonId] = Item(id: seasonId, type: "season", title: "Sesong \(number)", year: year,
                               genres: ["Animasjon", "Kortfilm"],
                               overview: number == 1 ? "De fire første åpne filmene, fra 2006 til 2012." : "De nyere filmene, fra 2015 til 2019.",
                               tagline: nil, runtime: nil, rating: nil, officialRating: nil, hue: hue, videos: [],
                               premiereDate: items[films.first ?? ""]?.premiereDate ?? "\(year)-01-01",
                               addedAt: Self.iso(daysAgo: 8), cast: [], showId: showId, showTitle: showTitle, seasonId: nil,
                               seasonNumber: number, episodeNumber: nil, artworkId: showId)
        children[showId, default: []].append(seasonId)
        var episodeIds: [String] = []
        for (index, filmId) in films.enumerated() {
            guard let film = items[filmId] else { continue }
            let id = "\(seasonId)e\(index + 1)"
            items[id] = Item(id: id, type: "episode", title: film.title, year: film.year, genres: film.genres,
                             overview: film.overview, tagline: nil, runtime: film.runtime, rating: film.rating,
                             officialRating: film.officialRating, hue: film.hue, videos: film.videos,
                             premiereDate: airDates?[index] ?? film.premiereDate, addedAt: Self.iso(daysAgo: 8),
                             cast: film.cast, showId: showId, showTitle: showTitle, seasonId: seasonId,
                             seasonNumber: number, episodeNumber: index + 1, artworkId: filmId)
            episodeIds.append(id)
        }
        children[seasonId] = episodeIds
    }

    /// Startpunktet: noe er påbegynt, noe er sett og to titler er favoritter – så alle radene på Hjem har innhold.
    private func resetState() {
        state = [:]
        ratings = [:]
        preferences = Self.defaultPreferences
        state["demo-sintel"] = UserState(played: false, position: 312, lastPlayedAt: Self.iso(daysAgo: 0, hours: 2))
        state["demo-elephants-dream"] = UserState(played: true, position: 0, lastPlayedAt: Self.iso(daysAgo: 3), playCount: 1)
        state["demo-spring"] = UserState(favorite: true)
        state["demo-tears-of-steel"] = UserState(favorite: true)
        state["demo-open-movies-s1e1"] = UserState(played: true, position: 0, lastPlayedAt: Self.iso(daysAgo: 2), playCount: 1)
        state["demo-open-movies-s1e2"] = UserState(played: false, position: 251, lastPlayedAt: Self.iso(daysAgo: 1))
        state["demo-smakebiter-s1e1"] = UserState(played: true, position: 0, lastPlayedAt: Self.iso(daysAgo: 1, hours: 5), playCount: 1)
    }

    private static var defaultPreferences: [String: Any] {
        [
            "subtitleLanguage": NSNull(),
            "subtitleMode": "auto",
            "audioLanguage": NSNull(),
            "qualityWifi": "original",
            "qualityCellular": "720p-3",
            "autoSkipIntro": false,
            "autoPlayNext": true,
            "metadataLanguage": "nb-NO",
        ]
    }

    // MARK: Ruting

    /// Svarer på én forespørsel. Kalles fra `DemoURLProtocol` på en bakgrunnstråd.
    func respond(method: String, url: URL, body: Data?) -> DemoResponse {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            if let value = item.value { query[item.name] = value }
        }
        let path = components?.path ?? url.path
        let parts = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard parts.first == "api" else { return .notFound }
        let route = Array(parts.dropFirst())
        let bodyObject = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]

        if route.first == "images" {
            // Kanallogoene i Direkte-TV (tegnet i koden)
            if route.count >= 3, route[1] == "livetv" {
                return DemoLiveTV.logo(route[2]).map { DemoResponse(status: 200, data: $0, contentType: "image/png") } ?? .notFound
            }
            return image(Array(route.dropFirst()))
        }
        return lock.withLock { api(method: method.uppercased(), route: route, query: query, body: bodyObject) }
    }

    private func api(method: String, route: [String], query: [String: String], body: [String: Any]) -> DemoResponse {
        switch (method, route.count, route.first ?? "") {
        case ("GET", 2, "system") where route[1] == "info":
            return .json(systemInfo())
        case ("GET", 1, "me"):
            return .json(user())
        case ("PATCH", 2, "me") where route[1] == "preferences":
            for (key, value) in body { preferences[key] = value }
            return .json(user())
        case ("POST", 2, "auth") where route[1] == "logout":
            return .ok
        case ("GET", 1, "qualities"):
            return .json(Self.qualities)
        case ("GET", 1, "devices"):
            return .json([device()])
        case ("GET", 1, "home"):
            return .json(home())
        case ("GET", 1, "libraries"):
            return .json(libraries())
        case ("GET", 1, "items"):
            let (list, total) = queryItems(query)
            return .json(["items": list.map(summary), "total": total])
        case ("GET", 2, "items") where route[1] == "letters":
            return .json(letters(query))
        case ("GET", 1, "recommended"):
            return .json(["rows": query["layout"] == "extended"
                ? recommendedExtended(type: query["type"] ?? "movie")
                : recommended(type: query["type"] ?? "movie")])
        case ("GET", 1, "genres"):
            return .json(genres(type: query["type"]))
        case ("GET", 1, "search"):
            return .json(search(query["q"] ?? ""))
        case ("GET", 1, "calendar"):
            return .json(["days": calendar(from: query["from"], to: query["to"])])
        case ("GET", 2, "people"):
            return person(route[1]).map { DemoResponse.json($0) } ?? .notFound
        case ("GET", 1, "collections"):
            return .json(["collections": [Any](), "server": ["supported": false, "canEdit": false]])
        case ("GET", 1, "tasks"), ("GET", 1, "sessions"):
            return .json([Any]())
        case ("GET", 1, "apps"):
            return .json(["apps": [Any]()])
        case ("POST", 2, "playback") where route[1] == "progress":
            progress(body)
            return .ok
        case ("DELETE", _, "hls"):
            return .ok
        case (_, _, "livetv"):
            return liveTV.respond(method: method, route: Array(route.dropFirst()), query: query, body: body)
        case (_, _, "items") where route.count >= 2:
            return itemRoute(method: method, id: route[1], rest: Array(route.dropFirst(2)), body: body)
        default:
            // Nedlasting, «Se sammen», Sonarr/Radarr, Direkte-TV, profiler, administrasjon …
            return .unavailable
        }
    }

    private func itemRoute(method: String, id: String, rest: [String], body: [String: Any]) -> DemoResponse {
        guard let item = items[id] else { return .notFound }
        switch (method, rest.first ?? "") {
        case ("GET", ""):
            return .json(detail(item))
        case ("GET", "children"):
            return .json((children[id] ?? []).compactMap { items[$0] }.map(summary))
        case ("GET", "similar"):
            return .json(similar(item).map(summary))
        case ("GET", "extras"):
            return .json(extras(for: item))
        case ("GET", "segments"):
            return .json([Any]())
        case ("GET", "subtitles"):
            return .json([Any]())
        case ("GET", "theme"):
            return .json(["available": false])
        case ("GET", "rating"):
            return .json(["rating": ratings[id].map { $0 as Any } ?? NSNull()])
        case ("PUT", "rating"):
            if let value = body["rating"] as? Int, value > 0 {
                ratings[id] = min(10, value)
            } else if let value = body["rating"] as? Double, value > 0 {
                ratings[id] = min(10, Int(value.rounded()))
            } else {
                ratings[id] = nil
            }
            return .json(["rating": ratings[id].map { $0 as Any } ?? NSNull()])
        case ("POST", "hide-watched"):
            hiddenWatched.insert(id)
            if let show = items[id]?.showId { hiddenWatched.insert(show) }
            return .ok
        case ("POST", "hide-resume"):
            var entry = state[id] ?? UserState()
            entry.position = 0
            state[id] = entry
            return .ok
        case ("POST", "played"), ("DELETE", "played"):
            setPlayed(id, method == "POST")
            return .json(userData(items[id] ?? item))
        case ("POST", "favorite"), ("DELETE", "favorite"):
            var entry = state[id] ?? UserState()
            entry.favorite = method == "POST"
            state[id] = entry
            return .json(userData(item))
        case ("POST", "playback"):
            return playback(item, body: body)
        default:
            return .unavailable
        }
    }

    // MARK: System og bruker

    private func systemInfo() -> [String: Any] {
        [
            "name": "Skjold-demo",
            "version": "demo",
            "setupRequired": false,
            "remoteUrl": NSNull(),
            "isRemote": false,
            "profiles": ["enabled": false],
            "engine": ["mode": "jellyfin"],
            "liveTv": ["channels": DemoLiveTV.channels.count, "failedRecordings": 0],
            "freeFilms": ["enabled": false],
        ]
    }

    private func user() -> [String: Any] {
        [
            "id": "demo-bruker",
            "username": "demo",
            "name": "Demo",
            "isAdmin": false,
            "isKid": false,
            "avatar": ["kind": "emoji", "value": "🎬", "bg": "#F0C46A"],
            "preferences": preferences,
        ]
    }

    /// Brukeren og serverinfo som JSON – AppModel dekoder dem med en gang demoen startes.
    func userJSON() -> Data {
        lock.withLock { (try? JSONSerialization.data(withJSONObject: user())) ?? Data() }
    }

    func systemInfoJSON() -> Data {
        lock.withLock { (try? JSONSerialization.data(withJSONObject: systemInfo())) ?? Data() }
    }

    private func device() -> [String: Any] {
        #if os(tvOS)
        let type = "tvos"
        #elseif os(macOS)
        let type = "macos"
        #else
        let type = "ios"
        #endif
        return ["id": "demo-enhet", "name": "Denne enheten", "type": type, "createdAt": Self.iso(Date()),
                "lastSeenAt": Self.iso(Date()), "current": true]
    }

    private static let qualities: [[String: Any]] = [
        ["id": "original", "label": "Original"],
        ["id": "1080p-8", "label": "1080p (8 Mbps)", "maxHeight": 1080, "videoBitrate": 8000, "audioBitrate": 192],
        ["id": "720p-3", "label": "720p (3 Mbps)", "maxHeight": 720, "videoBitrate": 3000, "audioBitrate": 128],
        ["id": "480p-1", "label": "480p (1 Mbps)", "maxHeight": 480, "videoBitrate": 1000, "audioBitrate": 96],
    ]

    private func libraries() -> [[String: Any]] {
        [
            ["id": "demo-filmer", "name": "Filmer", "type": "movies", "paths": [String](),
             "itemCount": allOf("movie").count, "lastScanAt": Self.iso(daysAgo: 1)],
            ["id": "demo-serier", "name": "Serier", "type": "shows", "paths": [String](),
             "itemCount": allOf("show").count, "lastScanAt": Self.iso(daysAgo: 1)],
        ]
    }

    // MARK: Brukerdata

    private func episodes(under id: String) -> [Item] {
        guard let item = items[id] else { return [] }
        switch item.type {
        case "show": return (children[id] ?? []).flatMap { episodes(under: $0) }
        case "season": return (children[id] ?? []).compactMap { items[$0] }
        default: return [item]
        }
    }

    private func userData(_ item: Item) -> [String: Any] {
        let own = state[item.id] ?? UserState()
        if item.type == "show" || item.type == "season" {
            let list = episodes(under: item.id)
            let watched = list.filter { state[$0.id]?.played == true }
            let last = list.compactMap { state[$0.id]?.lastPlayedAt }.max()
            return [
                "played": !list.isEmpty && watched.count == list.count,
                "position": 0,
                "progress": 0,
                "lastPlayedAt": last.map { $0 as Any } ?? NSNull(),
                "favorite": own.favorite,
                "playCount": watched.count,
            ]
        }
        let runtime = item.runtime ?? 0
        let progress = runtime > 0 ? min(1, max(0, own.position / runtime)) : 0
        return [
            "played": own.played,
            "position": own.position,
            "progress": progress,
            "lastPlayedAt": own.lastPlayedAt.map { $0 as Any } ?? NSNull(),
            "favorite": own.favorite,
            "playCount": own.playCount,
        ]
    }

    private func isResumable(_ item: Item) -> Bool {
        guard item.type == "movie" || item.type == "episode", let entry = state[item.id], !entry.played,
              let runtime = item.runtime, runtime > 0 else { return false }
        return entry.position > 5 && entry.position / runtime < 0.95
    }

    private func setPlayed(_ id: String, _ played: Bool) {
        for episode in episodes(under: id) {
            var entry = state[episode.id] ?? UserState()
            entry.played = played
            entry.position = 0
            if played {
                entry.playCount += 1
                entry.lastPlayedAt = Self.iso(Date())
            }
            state[episode.id] = entry
        }
    }

    /// `POST /api/playback/progress`: posisjonen huskes; over 90 % (eller «stop» nær slutten) regnes tittelen som sett.
    private func progress(_ body: [String: Any]) {
        guard let id = body["itemId"] as? String, let item = items[id] else { return }
        let position = (body["position"] as? Double) ?? Double((body["position"] as? Int) ?? 0)
        guard position.isFinite else { return }
        var entry = state[id] ?? UserState()
        entry.lastPlayedAt = Self.iso(Date())
        let runtime = item.runtime ?? 0
        if runtime > 0, position / runtime >= 0.9 {
            if !entry.played { entry.playCount += 1 }
            entry.played = true
            entry.position = 0
        } else if position > 5 {
            entry.position = position
            entry.played = false
        }
        state[id] = entry
    }

    // MARK: JSON for elementer

    private func imagePath(_ kind: DemoArtwork.Kind, _ id: String) -> String {
        "/api/images/demo/\(kind.rawValue)/\(id)"
    }

    private func summary(_ item: Item) -> [String: Any] {
        let isPlayable = item.type == "movie" || item.type == "episode"
        var json: [String: Any] = [
            "id": item.id,
            "type": item.type,
            "title": item.title,
            "year": item.year,
            "genres": item.genres,
            "overview": item.overview,
            "premiereDate": item.premiereDate,
            "addedAt": item.addedAt,
            "officialRating": item.officialRating.map { $0 as Any } ?? NSNull(),
            "rating": item.rating.map { $0 as Any } ?? NSNull(),
            "runtime": item.runtime.map { $0 as Any } ?? NSNull(),
            "badges": isPlayable ? ["HD", "AAC"] : [String](),
            "userData": userData(item),
        ]
        switch item.type {
        case "episode":
            json["posterUrl"] = imagePath(.poster, item.showId ?? item.artworkId)
            json["backdropUrl"] = imagePath(.backdrop, item.artworkId)
            json["thumbUrl"] = imagePath(.thumb, item.id)
            json["logoUrl"] = imagePath(.logo, item.showId ?? item.artworkId)
        case "season":
            json["posterUrl"] = imagePath(.poster, item.id)
            json["backdropUrl"] = imagePath(.backdrop, item.artworkId)
            json["logoUrl"] = imagePath(.logo, item.artworkId)
        default:
            json["posterUrl"] = imagePath(.poster, item.id)
            json["backdropUrl"] = imagePath(.backdrop, item.id)
            json["logoUrl"] = imagePath(.logo, item.id)
        }
        if let showId = item.showId {
            json["showId"] = showId
            json["showTitle"] = item.showTitle ?? ""
        }
        if let seasonId = item.seasonId { json["seasonId"] = seasonId }
        if let seasonNumber = item.seasonNumber { json["seasonNumber"] = seasonNumber }
        if let episodeNumber = item.episodeNumber { json["episodeNumber"] = episodeNumber }
        if item.type == "episode" { json["titleIsGeneric"] = Format.isGenericEpisodeTitle(item.title) }
        if item.type == "show" || item.type == "season" {
            let list = episodes(under: item.id)
            json["childCount"] = item.type == "show" ? (children[item.id] ?? []).count : list.count
            json["unplayedCount"] = list.filter { state[$0.id]?.played != true }.count
        }
        return json
    }

    private func mediaSource(_ item: Item) -> [String: Any] {
        let runtime = item.runtime ?? 0
        return [
            "id": "\(item.id)-kilde",
            "path": "",
            "container": "mp4",
            "size": Int(runtime * 400_000),
            "duration": runtime,
            "bitrate": 3_200_000,
            "name": "720p",
            "edition": NSNull(),
            "video": ["codec": "h264", "width": 1280, "height": 720, "profile": "High", "hdr": "SDR", "bitDepth": 8, "fps": 24],
            "audioTracks": [audioTrack],
            "subtitleTracks": [Any](),
        ]
    }

    private let audioTrack: [String: Any] = [
        "index": 1, "language": "eng", "title": "Original", "codec": "aac", "channels": 2, "default": true,
    ]

    private func detail(_ item: Item) -> [String: Any] {
        var json = summary(item)
        json["originalTitle"] = item.title
        json["tagline"] = item.tagline.map { $0 as Any } ?? NSNull()
        json["studios"] = [Self.studio]
        json["status"] = item.type == "show" ? ("Ended" as Any) : (NSNull() as Any)
        json["externalIds"] = ["tmdb": NSNull(), "imdb": NSNull(), "tvdb": NSNull()]
        json["cast"] = credits(for: item)
        json["crew"] = crew(for: item)
        json["segments"] = [Any]()
        json["lockedFields"] = [String]()
        json["trailerUrl"] = NSNull()
        if item.type == "movie" || item.type == "episode" {
            json["mediaSources"] = [mediaSource(item)]
        } else {
            json["mediaSources"] = [Any]()
        }
        if item.type == "show" {
            json["seasons"] = (children[item.id] ?? []).compactMap { items[$0] }.map(summary)
            json["nextUp"] = nextUp(showId: item.id, includeFirst: true).map { summary($0) as Any } ?? NSNull()
        } else {
            json["seasons"] = NSNull()
            json["nextUp"] = NSNull()
        }
        return json
    }

    static let studio = "Blender Foundation"

    /// «Regissert av …» (oppdiktede navn, som rollelisten): filmene og episodene som er filmer har en regissør.
    private func crew(for item: Item) -> [[String: Any]] {
        guard item.type == "movie" || item.type == "episode" else { return [] }
        let director = personOrder[(item.hue + 5) % personOrder.count]
        guard let person = people[director] else { return [] }
        return [["personId": person.id, "name": person.name, "role": "Regi", "profileUrl": imagePath(.person, person.id)]]
    }

    /// «Trailere og ekstra»: Sintel-traileren (klippet i «Smakebiter») og lommeversjonen av Big Buck Bunny, spilt som
    /// vanlige elementer.
    private func extras(for item: Item) -> [[String: Any]] {
        guard item.type == "movie" || item.type == "show" else { return [] }
        var list: [[String: Any]] = []
        func add(_ id: String, title: String, kind: String) {
            guard let clip = items[id] else { return }
            list.append(["id": id, "title": title, "kind": kind, "runtime": clip.runtime.map { $0 as Any } ?? NSNull(),
                         "thumbUrl": imagePath(.thumb, id)])
        }
        if item.id == "demo-sintel" || item.id == "demo-open-movies" {
            add("demo-smakebiter-s1e1", title: "Sintel", kind: "trailer")
        }
        if item.id == "demo-big-buck-bunny" || item.id == "demo-open-movies" {
            add("demo-smakebiter-s1e2", title: "Big Buck Bunny i lommeformat", kind: "short")
        }
        return list
    }

    private func credits(for item: Item) -> [[String: Any]] {
        var roles = item.cast
        if roles.isEmpty {
            // Serie / sesong: rollene fra episodene, uten dubletter.
            var seen = Set<String>()
            for episode in episodes(under: item.id) {
                for role in episode.cast where seen.insert(role.personId).inserted {
                    roles.append(role)
                }
            }
        }
        return roles.compactMap { role -> [String: Any]? in
            guard let person = people[role.personId] else { return nil }
            return ["personId": person.id, "name": person.name, "role": role.role,
                    "profileUrl": imagePath(.person, person.id)]
        }
    }

    // MARK: Lister

    private func allOf(_ type: String) -> [Item] {
        switch type {
        case "movie", "show":
            return topLevel.compactMap { items[$0] }.filter { $0.type == type }
        case "episode":
            return topLevel.flatMap { episodes(under: $0) }.filter { $0.type == "episode" }
        case "season":
            return topLevel.flatMap { children[$0] ?? [] }.compactMap { items[$0] }
        default:
            return []
        }
    }

    private func orderedEpisodes(of showId: String) -> [Item] {
        episodes(under: showId)
    }

    /// Neste episode for en serie: den påbegynte, ellers den første usette etter den siste du så.
    private func nextUp(showId: String, includeFirst: Bool) -> Item? {
        let list = orderedEpisodes(of: showId)
        if let resumable = list.first(where: { isResumable($0) }) { return resumable }
        let lastIndex = list.lastIndex(where: { state[$0.id]?.played == true })
        if let lastIndex {
            return list[(lastIndex + 1)...].first(where: { state[$0.id]?.played != true })
        }
        return includeFirst ? list.first : nil
    }

    private func nextEpisode(after item: Item) -> Item? {
        guard item.type == "episode", let showId = item.showId else { return nil }
        let list = orderedEpisodes(of: showId)
        guard let index = list.firstIndex(where: { $0.id == item.id }), index + 1 < list.count else { return nil }
        return list[index + 1]
    }

    private func continueWatching() -> [Item] {
        (allOf("movie") + allOf("episode"))
            .filter { isResumable($0) }
            .sorted { (state[$0.id]?.lastPlayedAt ?? "") > (state[$1.id]?.lastPlayedAt ?? "") }
    }

    private func nextUpList() -> [Item] {
        allOf("show").compactMap { show -> Item? in
            guard let next = nextUp(showId: show.id, includeFirst: false), !isResumable(next) else { return nil }
            return next
        }
    }

    private func home() -> [String: Any] {
        let movies = allOf("movie")
        let shows = allOf("show")
        let everything = movies + shows
        var rows: [[String: Any]] = []
        if let seen = movies.filter({ state[$0.id]?.played == true })
            .max(by: { (state[$0.id]?.lastPlayedAt ?? "") < (state[$1.id]?.lastPlayedAt ?? "") }) {
            rows.append(["title": "Fordi du så \(seen.title)", "reason": "because", "items": similar(seen).map(summary)])
        }
        let favorites = everything.filter { state[$0.id]?.favorite == true }
        if !favorites.isEmpty {
            rows.append(["title": "Favorittene dine", "reason": "favorites", "items": favorites.map(summary)])
        }
        rows.append(["title": "Animasjon", "reason": "genre",
                     "items": everything.filter { $0.genres.contains("Animasjon") }.map(summary)])
        rows.append(["title": "Best vurdert", "reason": "toprated",
                     "items": everything.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }.map(summary)])
        let unwatched = movies.filter { state[$0.id]?.played != true && !isResumable($0) }
        if !unwatched.isEmpty {
            rows.append(["title": "Ikke sett ennå", "reason": "unwatched", "items": unwatched.map(summary)])
        }
        let featured = ["demo-spring", "demo-sintel", "demo-cosmos-laundromat", "demo-tears-of-steel", "demo-open-movies"]
            .compactMap { items[$0] }.map(detail)
        // «Nylig utgitte episoder/filmer» som på serveren: utgitt de siste 60 dagene (ikke kommende), nyeste først,
        // sette og usette. Smakebiter har episodene rundt dagens dato. Demofilmene er alle eldre, så filmraden viser de
        // nyeste av dem i stedet for å forsvinne.
        let today = Self.day(offset: 0)
        let oldest = Self.day(offset: -60)
        let byPremiere: ([Item]) -> [Item] = { list in
            list.sorted { $0.premiereDate == $1.premiereDate ? $0.id > $1.id : $0.premiereDate > $1.premiereDate }
        }
        let inWindow: ([Item]) -> [Item] = { list in
            byPremiere(list.filter { String($0.premiereDate.prefix(10)) <= today && String($0.premiereDate.prefix(10)) >= oldest })
        }
        let releasedEpisodes = inWindow(allOf("episode")).prefix(20)
        let releasedMovies = inWindow(movies).isEmpty ? byPremiere(movies) : inWindow(movies)
        return [
            "continueWatching": continueWatching().map(summary),
            "nextUp": nextUpList().map(summary),
            "recentMovies": movies.sorted { $0.addedAt > $1.addedAt }.map(summary),
            "recentShows": shows.sorted { $0.addedAt > $1.addedAt }.map(summary),
            "recentlyReleasedEpisodes": releasedEpisodes.map(summary),
            "recentlyReleasedMovies": releasedMovies.prefix(20).map(summary),
            "featured": featured,
            "rows": rows,
            "popular": everything.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }.prefix(6).map(summary),
        ]
    }

    private func similar(_ item: Item) -> [Item] {
        let type = item.type == "show" ? "show" : "movie"
        let base = item.type == "episode" ? (items[item.artworkId] ?? item) : item
        let pool = allOf("movie") + allOf("show")
        let sameGenre = pool.filter { $0.id != base.id && $0.id != item.showId && !Set($0.genres).isDisjoint(with: base.genres) }
        let rest = pool.filter { $0.id != base.id && $0.id != item.showId && Set($0.genres).isDisjoint(with: base.genres) }
        return (sameGenre.filter { $0.type == type } + sameGenre.filter { $0.type != type } + rest).prefix(10).map { $0 }
    }

    /// `GET /api/items` med filtrene, sorteringen og sidene i docs/API.md.
    private func queryItems(_ query: [String: String]) -> ([Item], Int) {
        var types = (query["type"] ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        if let library = query["libraryId"] {
            if library == "demo-filmer" { types = ["movie"] }
            if library == "demo-serier" { types = ["show"] }
        }
        if types.isEmpty { types = ["movie", "show"] }
        var list = types.flatMap { allOf($0) }
        if let genre = query["genre"], !genre.isEmpty {
            list = list.filter { $0.genres.contains { $0.caseInsensitiveCompare(genre) == .orderedSame } }
        }
        // «Mer fra <studio>»: alt i demoen er fra Blender Foundation (se `detail`)
        if let studio = query["studio"], !studio.isEmpty {
            list = list.filter { _ in studio == Self.studio }
        }
        if let search = query["search"]?.trimmingCharacters(in: .whitespaces), !search.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(search) }
        }
        if let letter = query["letter"], !letter.isEmpty {
            list = list.filter { Self.letter(for: $0.title) == letter.uppercased() }
        }
        if query["unplayed"] == "1" || query["unplayed"] == "true" {
            list = list.filter { userData($0)["played"] as? Bool != true }
        }
        if query["favorite"] == "1" || query["favorite"] == "true" {
            list = list.filter { state[$0.id]?.favorite == true }
        }
        let sort = query["sort"] ?? "title"
        let descending = query["order"] == "desc"
        list.sort { a, b in
            let titleOrder = a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            switch sort {
            case "year": return a.year == b.year ? titleOrder : a.year < b.year
            case "added": return a.addedAt == b.addedAt ? titleOrder : a.addedAt < b.addedAt
            case "rating": return (a.rating ?? 0) == (b.rating ?? 0) ? titleOrder : (a.rating ?? 0) < (b.rating ?? 0)
            case "premiere": return a.premiereDate == b.premiereDate ? titleOrder : a.premiereDate < b.premiereDate
            case "runtime": return (a.runtime ?? 0) == (b.runtime ?? 0) ? titleOrder : (a.runtime ?? 0) < (b.runtime ?? 0)
            case "played":
                let first = userData(a)["lastPlayedAt"] as? String ?? ""
                let second = userData(b)["lastPlayedAt"] as? String ?? ""
                return first == second ? titleOrder : first < second
            default: return titleOrder
            }
        }
        if sort == "random" {
            list.shuffle()
        } else if descending {
            list.reverse()
        }
        let total = list.count
        let offset = max(0, Int(query["offset"] ?? "") ?? 0)
        let limit = max(0, Int(query["limit"] ?? "") ?? 100)
        guard offset < total else { return ([], total) }
        return (Array(list[offset..<min(total, offset + limit)]), total)
    }

    private static func letter(for title: String) -> String {
        guard let first = title.first else { return "#" }
        let upper = String(first).uppercased()
        return first.isLetter ? upper : "#"
    }

    private func letters(_ query: [String: String]) -> [String: Any] {
        var filters = query
        filters["sort"] = "title"
        filters["order"] = "asc"
        filters["offset"] = "0"
        filters["limit"] = "10000"
        filters["letter"] = nil
        let (list, total) = queryItems(filters)
        var result: [[String: Any]] = []
        for (index, item) in list.enumerated() {
            let letter = Self.letter(for: item.title)
            if let last = result.last, last["letter"] as? String == letter {
                result[result.count - 1]["count"] = ((last["count"] as? Int) ?? 0) + 1
            } else {
                result.append(["letter": letter, "offset": index, "count": 1])
            }
        }
        return ["total": total, "letters": result]
    }

    private func recommended(type: String) -> [[String: Any]] {
        let isShows = type == "show"
        let list = allOf(isShows ? "show" : "movie")
        let noun = isShows ? "serier" : "filmer"
        var rows: [[String: Any]] = []
        let resume = continueWatching().filter { isShows ? $0.type == "episode" : $0.type == "movie" }
        if !resume.isEmpty {
            rows.append(["key": "continue", "title": "Fortsett å se", "items": resume.map(summary)])
        }
        if isShows {
            let latest = allOf("episode").sorted { $0.premiereDate > $1.premiereDate }.prefix(10).map(summary)
            rows.append(["key": "episodes", "title": "Nye episoder", "items": Array(latest)])
        }
        rows.append(["key": "released", "title": "Nylig utgitte \(noun)",
                     "items": list.sorted { $0.premiereDate > $1.premiereDate }.map(summary)])
        rows.append(["key": "added", "title": "Nylig lagt til i \(isShows ? "Serier" : "Filmer")",
                     "seeAll": "?tab=library&sort=added&order=desc",
                     "items": list.sorted { $0.addedAt > $1.addedAt }.map(summary)])
        rows.append(["key": "genre-Animasjon", "title": "Topp \(noun) i Animasjon",
                     "seeAll": "?tab=library&genre=Animasjon",
                     "items": list.filter { $0.genres.contains("Animasjon") }.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }.map(summary)])
        let unwatched = list.filter { userData($0)["played"] as? Bool != true }
        if !unwatched.isEmpty {
            rows.append(["key": "unwatched", "title": "Topp usette \(noun)", "seeAll": "?tab=library&unplayed=1",
                         "items": unwatched.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }.map(summary)])
        }
        let watched = list.filter { userData($0)["lastPlayedAt"] is String && !hiddenWatched.contains($0.id) }
        if !watched.isEmpty {
            rows.append(["key": "watched", "title": "Nylig sett", "items": watched.map(summary)])
        }
        return rows
    }

    private func genres(type: String?) -> [[String: Any]] {
        let list = allOf(type == "show" ? "show" : "movie")
        var order: [String] = []
        var counts: [String: Int] = [:]
        var backdrops: [String: String] = [:]
        for item in list {
            for genre in item.genres {
                if counts[genre] == nil {
                    order.append(genre)
                    backdrops[genre] = imagePath(.backdrop, item.id)
                }
                counts[genre, default: 0] += 1
            }
        }
        // Som på en ekte server har noen sjangre ikke noe bakgrunnsbilde (flisen blir svart med bare navnet)
        let withoutImage: Set<String> = ["Kortfilm", "Dokumentar"]
        return order.sorted().map { name -> [String: Any] in
            ["name": name, "count": counts[name] ?? 0,
             "backdropUrl": withoutImage.contains(name) ? NSNull() as Any : (backdrops[name].map { $0 as Any } ?? NSNull()),
             "color": Self.genreColors[name] ?? "#4A4560"]
        }
    }

    // MARK: Anbefalt i det utvidede oppsettet (iPad og iPhone)

    /// Samme farger som serveren (libraryRows.ts `genreColor`) for sjangrene i demoen.
    private static let genreColors: [String: String] = [
        "Action": "#386270", "Animasjon": "#446835", "Dokumentar": "#764530", "Eventyr": "#723E6C", "Familie": "#75463E",
        "Fantasy": "#795629", "Komedie": "#472A44", "Kortfilm": "#3B3F6E", "Science fiction": "#2F4A66",
    ]

    /// GET /api/recommended?layout=extended – radene i samme rekkefølge som serveren (docs/API.md).
    private func recommendedExtended(type: String) -> [[String: Any]] {
        let isShows = type == "show"
        let list = allOf(isShows ? "show" : "movie")
        let noun = isShows ? "serier" : "filmer"
        var rows: [[String: Any]] = []
        func add(_ key: String, _ title: String, _ list: [Item], seeAll: String? = nil) {
            guard !list.isEmpty else { return }
            var row: [String: Any] = ["key": key, "title": title, "items": list.prefix(20).map(summary)]
            if let seeAll { row["seeAll"] = seeAll }
            rows.append(row)
        }
        let resume = (continueWatching() + nextUpList()).filter { isShows ? $0.type == "episode" : $0.type == "movie" }
        add("continue", "Fortsett å se", resume)
        if isShows {
            // Serveren viser én episode per serie; demoen har bare to serier og viser derfor alle de nyeste
            add("episodes", "Nylig utgitte episoder", allOf("episode").sorted { $0.premiereDate > $1.premiereDate })
        } else {
            add("released", "Nylig utgitte filmer", list.sorted { $0.premiereDate > $1.premiereDate }, seeAll: "?tab=library&sort=premiere&order=desc")
        }
        add("added", "Nylig lagt til i \(isShows ? "Serier" : "Filmer")", list.sorted { $0.addedAt > $1.addedAt },
            seeAll: "?tab=library&sort=added&order=desc")
        if isShows {
            // Demoen har bare to serier: «Begynn å se» er seriene uten noe påbegynt
            let start = list.filter { show in !episodes(under: show.id).contains { isResumable($0) } }
            add("start", "Begynn å se", start, seeAll: "?tab=library&sort=added&order=desc&unplayed=1")
        }
        // Gjenoppdag: det som er sett, eldst først (demoen har ikke noe som er over 30 dager gammelt)
        let watched = list.filter { item in
            isShows ? episodes(under: item.id).contains { state[$0.id]?.lastPlayedAt != nil } : state[item.id]?.lastPlayedAt != nil
        }
        add("rediscover", "Gjenoppdag", Array(watched.reversed()))
        let genreNames = isShows ? ["Animasjon", "Eventyr", "Komedie"] : ["Animasjon", "Komedie", "Fantasy"]
        for genre in genreNames {
            add("genre-\(genre)", "Mer i \(genre)", list.filter { $0.genres.contains(genre) }.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) },
                seeAll: "?tab=library&sort=rating&order=desc&genre=\(genre)")
        }
        add("top-rated", "Topprangerte \(noun)", list.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }, seeAll: "?tab=library&sort=rating&order=desc")
        if isShows {
            let played = allOf("episode").filter { state[$0.id]?.played == true && !hiddenWatched.contains($0.id) && !hiddenWatched.contains($0.showId ?? "") }
                .sorted { (state[$0.id]?.lastPlayedAt ?? "") > (state[$1.id]?.lastPlayedAt ?? "") }
            add("watched-episodes", "Nylig sette episoder", played)
        } else {
            let seen = list.filter { state[$0.id]?.lastPlayedAt != nil && !hiddenWatched.contains($0.id) }
                .sorted { (state[$0.id]?.lastPlayedAt ?? "") > (state[$1.id]?.lastPlayedAt ?? "") }
            add("watched", "Nylig sett", seen, seeAll: "?tab=library&sort=played&order=desc")
        }
        return rows
    }

    private func search(_ text: String) -> [String: Any] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return ["movies": [Any](), "shows": [Any](), "episodes": [Any](), "people": [Any]()]
        }
        func matches(_ item: Item) -> Bool {
            item.title.localizedCaseInsensitiveContains(needle)
                || item.genres.contains { $0.localizedCaseInsensitiveContains(needle) }
        }
        let peopleHits = personOrder.compactMap { people[$0] }.filter { $0.name.localizedCaseInsensitiveContains(needle) }
        return [
            "movies": allOf("movie").filter(matches).map(summary),
            "shows": allOf("show").filter(matches).map(summary),
            "episodes": allOf("episode").filter { $0.title.localizedCaseInsensitiveContains(needle) }.map(summary),
            "people": peopleHits.map { hit -> [String: Any] in ["id": hit.id, "name": hit.name, "profileUrl": imagePath(.person, hit.id),
                                         "knownFor": "Stemmeskuespiller (oppdiktet)"] },
        ]
    }

    private func calendar(from: String?, to: String?) -> [[String: Any]] {
        let start = from ?? Self.day(offset: -7)
        let end = to ?? Self.day(offset: 14)
        var days: [String: [[String: Any]]] = [:]
        for episode in allOf("episode") {
            let day = String(episode.premiereDate.prefix(10))
            guard day >= start, day <= end else { continue }
            var entry = summary(episode)
            entry["premiere"] = episode.episodeNumber == 1
            entry["source"] = "library"
            days[day, default: []].append(entry)
        }
        return days.keys.sorted().map { date -> [String: Any] in ["date": date, "items": days[date] ?? []] }
    }

    /// Oppdiktede titler som ikke finnes i demoen («Kjent for» og filmografien på personsiden). Plakatene tegnes.
    private static let externalTitles: [(id: String, title: String, type: String, year: Int, seasons: Int?, hue: Int)] = [
        ("demo-ext-fjellbyen", "Fjellbyen", "show", 2024, 3, 3),
        ("demo-ext-nordlys", "Nordlys over Lyngen", "movie", 2025, nil, 5),
        ("demo-ext-saltvann", "Saltvann", "movie", 2021, nil, 1),
    ]

    private func person(_ id: String) -> [String: Any]? {
        guard let person = people[id] else { return nil }
        var credits: [[String: Any]] = []
        var watched: [[String: Any]] = []
        var filmography: [[String: Any]] = []
        var libraryCounts: [String: Int] = [:]
        for item in allOf("movie") + allOf("show") {
            let roles = item.type == "show"
                ? episodes(under: item.id).flatMap(\.cast).filter { $0.personId == id }
                : item.cast.filter { $0.personId == id }
            guard let role = roles.first else { continue }
            let libraryId = item.type == "show" ? "demo-serier" : "demo-filmer"
            var entry = summary(item)
            entry["role"] = role.role
            entry["libraryId"] = libraryId
            credits.append(entry)
            libraryCounts[libraryId, default: 0] += 1
            let started = item.type == "show"
                ? episodes(under: item.id).contains { (state[$0.id]?.played ?? false) || (state[$0.id]?.position ?? 0) > 0 }
                : (state[item.id]?.played ?? false) || (state[item.id]?.position ?? 0) > 0
            if started { watched.append(summary(item)) }
            filmography.append(["mediaType": item.type, "title": item.title, "year": item.year, "kind": "acting",
                                "role": role.role, "itemId": item.id, "tmdbId": NSNull(), "department": NSNull()])
        }
        let libraries = [("demo-serier", "Serier", "shows"), ("demo-filmer", "Filmer", "movies")]
            .filter { libraryCounts[$0.0] != nil }
            .map { lib -> [String: Any] in ["id": lib.0, "name": lib.1, "type": lib.2, "count": libraryCounts[lib.0] ?? 0] }

        // Den første personen har en hel personside (som Plex): kjente titler utenfor demoen, opptredener og videoer.
        var knownFor: [[String: Any]] = []
        var extras: [[String: Any]] = []
        if id == "demo-p1" {
            for (index, ext) in Self.externalTitles.enumerated() {
                filmography.append(["mediaType": ext.type, "title": ext.title, "year": ext.year, "kind": "acting",
                                    "role": ["Kari Lien", "Ingrid", "Marte"][index], "itemId": NSNull(), "tmdbId": 9000 + index,
                                    "department": NSNull()])
            }
            let appearances: [(String, Int, String)] = [
                ("Filmfestivalen i Haugesund 2025", 2025, "Self"), ("Kveldsshowet", 2025, "Self - Guest"),
                ("Bak kamera: Fjellbyen", 2024, "Self"), ("Nordiske stemmer", 2024, "Self"),
                ("Morgensofaen", 2023, "Self - Guest"), ("Animasjonsprisen 2022", 2022, "Self"),
                ("Lørdagsquiz", 2019, "Self - Guest"), ("Kulturnytt", 2012, "Self"),
            ]
            for (index, a) in appearances.enumerated() {
                filmography.append(["mediaType": "show", "title": a.0, "year": a.1, "kind": "self", "role": a.2,
                                    "itemId": NSNull(), "tmdbId": 9100 + index, "department": NSNull()])
            }
            let local = credits.prefix(2).compactMap { entry -> [String: Any]? in
                guard let itemId = entry["id"] as? String, let item = items[itemId] else { return nil }
                return ["tmdbId": 8000 + (entry["year"] as? Int ?? 0), "mediaType": item.type, "title": item.title,
                        "year": item.year, "posterUrl": imagePath(.poster, item.artworkId),
                        "seasonCount": item.type == "show" ? (children[item.id]?.count ?? 1) as Any : NSNull() as Any,
                        "itemId": item.id, "item": summary(item)]
            }
            knownFor = Array(local) + Self.externalTitles.enumerated().map { index, ext -> [String: Any] in
                ["tmdbId": 9000 + index, "mediaType": ext.type, "title": ext.title, "year": ext.year,
                 "posterUrl": imagePath(.poster, ext.id), "seasonCount": ext.seasons.map { $0 as Any } ?? NSNull(),
                 "itemId": NSNull(), "item": NSNull()]
            }
            if let trailer = items["demo-smakebiter-s1e1"], let film = items["demo-sintel"] {
                extras.append(["id": trailer.id, "title": "Trailer", "kind": "trailer", "runtime": trailer.runtime ?? 0,
                               "thumbUrl": imagePath(.backdrop, film.id), "premiereDate": film.premiereDate,
                               "parentId": film.id, "parentTitle": film.title])
            }
            if let clip = items["demo-open-movies-s1e3"], let show = items["demo-open-movies"] {
                extras.append(["id": clip.id, "title": "Sintel", "kind": "short", "runtime": clip.runtime ?? 0,
                               "thumbUrl": imagePath(.thumb, "demo-sintel"), "premiereDate": "2010-09-30",
                               "parentId": show.id, "parentTitle": show.title])
            }
        }
        filmography.sort { ($0["year"] as? Int ?? 0) > ($1["year"] as? Int ?? 0) }
        return [
            "id": person.id,
            "name": person.name,
            "profileUrl": imagePath(.person, person.id),
            "knownFor": "Stemmeskuespiller (oppdiktet)",
            "jobs": ["Skuespiller"],
            "biography": "\(person.name) er en oppdiktet skuespiller i Skjold-demoen. Navnet, rollene og titlene utenfor demoen er laget for å vise hvordan personsiden ser ut, og hører ikke til de ekte filmene fra Blender Foundation." + (id == "demo-p1" ? " På skjermen har hun gitt stemme til eventyrere, sjamaner og drager, og hun dukker stadig opp i talkshow og på festivaler." : ""),
            "birthday": id == "demo-p1" ? "1994-03-12" as Any : NSNull() as Any,
            "deathday": NSNull(),
            "placeOfBirth": "Demoland",
            "links": id == "demo-p1"
                ? [["kind": "instagram", "url": "https://www.eksempel.no/ingrid"], ["kind": "x", "url": "https://www.eksempel.no/ingrid-x"]]
                : [[String: String]](),
            "serverName": "Skjold-demo",
            "items": credits,
            "libraries": libraries,
            "knownForTitles": knownFor,
            "watched": watched,
            "extras": extras,
            "filmography": filmography,
        ]
    }

    // MARK: Avspilling

    /// AVPlayer går ikke gjennom URLProtocol, så svaret peker rett på filmen hos Blender eller Internet Archive.
    /// Spilleren prøver neste adresse av seg selv: feiler første, ber den om `noDirectPlay` (reserve), og feiler den også,
    /// om `forceTranscode` (siste reserve).
    private func playback(_ item: Item, body: [String: Any]) -> DemoResponse {
        guard !item.videos.isEmpty, let runtime = item.runtime else { return .notFound }
        var level = 0
        if body["noDirectPlay"] as? Bool == true { level = 1 }
        if body["forceTranscode"] as? Bool == true { level = 2 }
        let url = item.videos[min(level, item.videos.count - 1)]
        var start = (body["startPosition"] as? Double) ?? Double((body["startPosition"] as? Int) ?? 0)
        if body["resume"] != nil, !(body["resume"] is NSNull) {
            start = isResumable(item) ? (state[item.id]?.position ?? 0) : 0
        }
        if !start.isFinite || start < 0 || start >= runtime { start = 0 }
        return .json([
            "sessionId": "demo-\(UUID().uuidString)",
            "method": "direct",
            "url": url,
            "isHls": false,
            "duration": runtime,
            "startPosition": start,
            "mediaSourceId": "\(item.id)-kilde",
            "quality": "original",
            "audioTracks": [audioTrack],
            "subtitleTracks": [Any](),
            "selectedAudioIndex": 1,
            "selectedSubtitleId": NSNull(),
            "subtitleBurnedIn": false,
            "segments": [Any](),
            "nextEpisode": nextEpisode(after: item).map { summary($0) as Any } ?? NSNull(),
            "transcodeReasons": [String](),
            "trickplayUrl": NSNull(),
            "trickplay": NSNull(),
        ])
    }

    // MARK: Bilder

    /// `/api/images/demo/<type>/<id>` (og `/api/images/items/<id>/<type>`): tegnet i koden (DemoArtwork).
    private func image(_ route: [String]) -> DemoResponse {
        var kindName = ""
        var id = ""
        if route.count >= 3, route[0] == "demo" {
            kindName = route[1]
            id = route[2]
        } else if route.count >= 3, route[0] == "items" {
            id = route[1]
            kindName = route[2]
        }
        let kind = DemoArtwork.Kind(rawValue: kindName) ?? .poster
        guard let spec = lock.withLock({ artworkSpec(kind: kind, id: id) }),
              let data = DemoArtwork.data(for: spec, key: "\(kind.rawValue)/\(id)")
        else { return .notFound }
        return DemoResponse(status: 200, data: data, contentType: kind == .logo ? "image/png" : "image/jpeg")
    }

    private func artworkSpec(kind: DemoArtwork.Kind, id: String) -> DemoArtwork.Spec? {
        if let person = people[id] {
            return DemoArtwork.Spec(kind: .person, title: person.name, caption: nil, hue: person.hue)
        }
        if let ext = Self.externalTitles.first(where: { $0.id == id }) {
            return DemoArtwork.Spec(kind: kind, title: ext.title, caption: "\(ext.year)", hue: ext.hue)
        }
        guard let item = items[id] else { return nil }
        let genre = item.genres.first ?? ""
        switch item.type {
        case "season":
            return DemoArtwork.Spec(kind: kind, title: item.showTitle ?? item.title, caption: item.title, hue: item.hue)
        case "episode":
            let code = "S\(item.seasonNumber ?? 1) · E\(item.episodeNumber ?? 1)"
            return DemoArtwork.Spec(kind: kind, title: item.title, caption: code, hue: item.hue)
        default:
            return DemoArtwork.Spec(kind: kind, title: item.title, caption: "\(item.year) · \(genre)", hue: item.hue)
        }
    }
}
