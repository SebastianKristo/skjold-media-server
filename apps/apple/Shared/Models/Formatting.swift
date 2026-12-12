import Foundation

enum Format {
    /// "1 t 52 min", "45 min"
    static func runtime(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "\(h) t" : "\(h) t \(m) min"
        }
        return "\(max(minutes, 1)) min"
    }

    /// "23 min igjen"
    static func remaining(position: Double, runtime: Double?) -> String? {
        guard let runtime, runtime > 0 else { return nil }
        let left = max(0, runtime - position)
        guard let text = Self.runtime(left) else { return nil }
        return "\(text) igjen"
    }

    /// "1:02:03" / "2:03"
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Playback speed: "1×", "1,25×", "0,5×".
    static func rate(_ rate: Float) -> String {
        var text = String(format: "%.2f", Double(rate))
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: ",") + "×"
    }

    /// "1:23.4" for segment editing.
    static func preciseClock(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let m = Int(total) / 60
        let s = total - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func rating(_ value: Double?) -> String? {
        guard let value, value > 0 else { return nil }
        return String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// "★ 7,3"
    static func stars(_ value: Double?) -> String? {
        rating(value).map { "★ \($0)" }
    }

    static func channels(_ count: Int) -> String {
        switch count {
        case 1: "Mono"
        case 2: "Stereo"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(count) kan."
        }
    }

    /// Jellyfin gir sesongtitlene på engelsk («Season 1», «Specials»). Vis «Sesong 1» og «Spesialepisoder».
    /// Egne titler (for eksempel «Sesong 1» fra skanneren eller et navn som «Del 2») står som de er.
    static func seasonTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed.compare("Specials", options: .caseInsensitive) == .orderedSame { return "Spesialepisoder" }
        if let match = trimmed.wholeMatch(of: /[Ss]eason\s+(\d+)/), let number = Int(match.1) {
            return number == 0 ? "Spesialepisoder" : "Sesong \(number)"
        }
        return title
    }

    /// Tittelen er bare «Episode 3», «Ep. 3», «Del 3», «Part 3» eller tom (samme regel som serveren og web).
    static func isGenericEpisodeTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t.wholeMatch(of: /(?i)(episode|episod|ep\.?|del|part)\s*\d+/) != nil
    }

    /// Episodelister og episodekort: nummer først, så navnet – «3. Brevet». Er navnet generisk, bare «Episode 3»
    /// (aldri «3. Episode 3»). Dobbeltepisoder: «3–4. Navn». Uten nummer: bare tittelen.
    static func episodeTitle(_ title: String, number: Int?, end: Int? = nil, isGeneric: Bool? = nil) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number else { return name.isEmpty ? "Episode" : name }
        var n = "\(number)"
        if let end, end > number { n += "–\(end)" }
        let generic = (isGeneric ?? false) || isGenericEpisodeTitle(name)
        return generic ? "Episode \(n)" : "\(n). \(name)"
    }

    /// Samme som over, for en episode fra API-et.
    static func episodeTitle(_ item: ItemSummary) -> String {
        episodeTitle(item.title, number: item.episodeNumber, end: item.episodeEnd, isGeneric: item.titleIsGeneric)
    }

    /// "S1:E3"
    static func episodeCode(season: Int?, episode: Int?) -> String? {
        switch (season, episode) {
        case let (s?, e?): "S\(s):E\(e)"
        case let (nil, e?): "E\(e)"
        case let (s?, nil): "S\(s)"
        default: nil
        }
    }

    static func offset(_ seconds: Double) -> String {
        let sign = seconds > 0 ? "+" : (seconds < 0 ? "−" : "±")
        return sign + String(format: "%.1f s", abs(seconds)).replacingOccurrences(of: ".", with: ",")
    }

    // Formaterne lages én gang og gjenbrukes (å lage en DateFormatter per kall er tregt i lister).
    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let longDateOut: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateStyle = .long
        return f
    }()
    private static let mediumDateOut: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateStyle = .medium
        return f
    }()

    static func date(_ iso: String?) -> String? {
        guard let iso, !iso.isEmpty else { return nil }
        let day = String(iso.prefix(10))
        guard let date = dayParser.date(from: day) else { return day }
        return longDateOut.string(from: date)
    }

    /// "20. nov. 2026"
    static func shortDate(_ iso: String?) -> String? {
        guard let iso, !iso.isEmpty else { return nil }
        guard let date = dayParser.date(from: String(iso.prefix(10))) else { return nil }
        return mediumDateOut.string(from: date)
    }

    /// "39m", "1t 52m"
    static func compactRuntime(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)t \(minutes % 60)m" : "\(minutes)m"
    }

    /// Parses "1:23.4", "01:02:03,5" or "83.4" into seconds.
    static func parseTime(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }
}

extension ItemSummary {
    /// "2019 · 1 t 52 min · 15"
    var metadataLine: String {
        var parts: [String] = []
        if let year { parts.append(String(year)) }
        if let r = Format.runtime(runtime), type == .movie || type == .episode { parts.append(r) }
        if type == .show, let count = childCount, count > 0 { parts.append(count == 1 ? "1 sesong" : "\(count) sesonger") }
        if let officialRating, !officialRating.isEmpty { parts.append(officialRating) }
        return parts.joined(separator: " · ")
    }

    /// Episodens ekte navn, eller nil når tittelen bare er «Episode 3» (kort med «S1:E3» viser da ikke tittelen).
    var episodeName: String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if titleIsGeneric == true || Format.isGenericEpisodeTitle(name) { return nil }
        return name
    }

    /// Episodelister: «3. Brevet» (bare «Episode 3» når navnet er generisk).
    var episodeListTitle: String { type == .episode ? Format.episodeTitle(self) : title }

    /// Title used on cards: show title for episodes.
    var cardTitle: String {
        if type == .episode, let showTitle { return showTitle }
        if type == .episode, let parsed = fileNameEpisode { return parsed.show }
        return title
    }

    /// Episoder uten treff har ofte filnavnet som tittel («House - S04E13 - No More Mr. Nice Guy»):
    /// del det opp i serie, sesong, episode og navn, så kortet ikke viser det samme to ganger.
    var fileNameEpisode: (show: String, season: Int, episode: Int, name: String?)? {
        guard type == .episode,
              let m = title.firstMatch(of: /^(.+?)\s*[-–.]\s*[Ss](\d{1,2})[Ee](\d{1,3})(?:\s*[-–.]\s*(.+))?$/),
              let season = Int(m.2), let episode = Int(m.3) else { return nil }
        let show = String(m.1).trimmingCharacters(in: .whitespaces)
        let name = m.4.map { String($0).trimmingCharacters(in: .whitespaces) }
        return show.isEmpty ? nil : (show, season, episode, name?.isEmpty == true ? nil : name)
    }

    /// Secondary card text: "S1:E3 · Pilot" for episodes, year otherwise.
    var cardSubtitle: String? {
        switch type {
        case .episode:
            let parsed = showTitle == nil ? fileNameEpisode : nil
            let code = Format.episodeCode(season: seasonNumber ?? parsed?.season, episode: episodeNumber ?? parsed?.episode)
            let name = parsed.map { $0.name } ?? episodeName
            // Ikke gjenta tittelen på kortet
            let shown = name == cardTitle ? nil : name
            let line = [code, shown].compactMap { $0 }.joined(separator: " · ")
            return line.isEmpty ? nil : line
        case .season:
            return showTitle
        default:
            return year.map(String.init)
        }
    }

    /// 16:9 artwork for continue watching / episode rows.
    var landscapeImagePath: String? {
        // Episoder uten eget bilde: seriens bakgrunn, ellers plakaten (bedre enn et tomt kort)
        type == .episode ? (thumbUrl ?? backdropUrl ?? posterUrl) : (backdropUrl ?? thumbUrl ?? posterUrl)
    }

    /// «★ 7,3» – TMDB/Jellyfin rating, also for episodes (nil without one).
    var ratingText: String? { Format.stars(rating) }

    /// Episode lists and «Neste episode»: «52 min · ★ 7,3».
    var episodeFacts: String? {
        let parts = [Format.runtime(runtime), ratingText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Subtle poster caption for movies/shows: «2024 · ★ 7,3».
    var posterCaption: String? {
        let parts = [year.map(String.init), ratingText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// «Sesong 1 · Episode 3» (multi-episode files: «Episode 3–4»).
    var seasonEpisodeText: String? {
        var parts: [String] = []
        if let s = seasonNumber { parts.append("Sesong \(s)") }
        if let e = episodeNumber {
            if let end = episodeEnd, end > e { parts.append("Episode \(e)–\(end)") } else { parts.append("Episode \(e)") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension Credit {
    /// Role under the portrait: «Tuco (gjest)» for an episode's guest stars, «Skapt av» for creators.
    var displayRole: String {
        let base: String = {
            switch role.lowercased() {
            case "director": return "Regi"
            case "writer", "screenplay": return "Manus"
            case "creator", "skaper": return "Skapt av"
            case "producer": return "Produsent"
            default: return role
            }
        }()
        guard guest else { return base }
        return base.isEmpty ? "Gjesterolle" : "\(base) (gjest)"
    }
}

struct CrewLine: Identifiable, Hashable, Sendable {
    let label: String
    let names: String
    var id: String { label }
}

extension ItemDetail {
    /// «Regi» – both engines send Norwegian crew roles; English kept for older servers.
    var directors: [Credit] { crew.filter { ["regi", "director", "regissør"].contains($0.role.lowercased()) } }
    /// «Manus»
    var writers: [Credit] {
        crew.filter { ["manus", "writer", "screenplay", "roman", "novel", "historie", "story"].contains($0.role.lowercased()) }
    }
    /// «Skapt av»
    var creators: [Credit] { crew.filter { ["skaper", "creator"].contains($0.role.lowercased()) } }

    /// «Regi: …», «Manus: …», «Skapt av: …» lines (names joined, at most three each).
    var crewLines: [CrewLine] {
        var lines: [CrewLine] = []
        func add(_ label: String, _ list: [Credit]) {
            let names = list.map(\.name).uniqued().prefix(3)
            if !names.isEmpty { lines.append(CrewLine(label: label, names: names.joined(separator: ", "))) }
        }
        add("Regi", directors)
        add("Manus", writers)
        add("Skapt av", creators)
        return lines
    }

    /// Studio for movies, channel/network for shows, seasons and episodes.
    var studioLabel: String { summary.type == .movie ? "Studio" : "Kanal" }
}

/// ISO 639-2/B helpers. The server uses 639-2/B ("nor", "eng", "ger" ...), but media files
/// often carry 639-1 or 639-2/T codes – everything is normalised before comparing.
enum Lang {
    static func normalize(_ code: String?) -> String? {
        guard let raw = code?.lowercased().trimmingCharacters(in: .whitespaces), !raw.isEmpty, raw != "und" else {
            return nil
        }
        let base = String(raw.split(separator: "-").first ?? Substring(raw))
        switch base {
        case "no", "nb", "nob", "nn", "nno", "nor": return "nor"
        case "en", "eng": return "eng"
        case "sv", "swe": return "swe"
        case "da", "dan": return "dan"
        case "fi", "fin": return "fin"
        case "is", "ice", "isl": return "ice"
        case "de", "deu", "ger": return "ger"
        case "fr", "fra", "fre": return "fre"
        case "es", "spa": return "spa"
        case "it", "ita": return "ita"
        case "nl", "nld", "dut": return "dut"
        case "pt", "por": return "por"
        case "pl", "pol": return "pol"
        case "ru", "rus": return "rus"
        case "ja", "jpn": return "jpn"
        case "ko", "kor": return "kor"
        case "zh", "zho", "chi": return "chi"
        case "ar", "ara": return "ara"
        case "tr", "tur": return "tur"
        default: return base
        }
    }

    struct Option: Identifiable, Hashable, Sendable {
        let code: String
        let name: String
        var id: String { code }

        init(_ code: String, _ name: String) {
            self.code = code
            self.name = name
        }
    }

    static let common: [Option] = [
        .init("nor", "Norsk"), .init("eng", "Engelsk"), .init("swe", "Svensk"), .init("dan", "Dansk"), .init("fin", "Finsk"),
        .init("ice", "Islandsk"), .init("ger", "Tysk"), .init("fre", "Fransk"), .init("spa", "Spansk"), .init("ita", "Italiensk"),
        .init("dut", "Nederlandsk"), .init("por", "Portugisisk"), .init("pol", "Polsk"), .init("rus", "Russisk"),
        .init("jpn", "Japansk"), .init("kor", "Koreansk"), .init("chi", "Kinesisk"), .init("ara", "Arabisk"), .init("tur", "Tyrkisk"),
    ]

    static func name(_ code: String?) -> String {
        guard let normalized = normalize(code) else { return "Ukjent språk" }
        if let match = common.first(where: { $0.code == normalized }) { return match.name }
        if let localized = Locale(identifier: "nb_NO").localizedString(forLanguageCode: normalized) {
            return localized.prefix(1).uppercased() + localized.dropFirst()
        }
        return normalized.uppercased()
    }

    static func matches(_ a: String?, _ b: String?) -> Bool {
        guard let a = normalize(a), let b = normalize(b) else { return false }
        return a == b
    }
}

extension Array where Element: Hashable {
    /// Removes duplicates while keeping the original order.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

// MARK: - Skuespillere og team

extension Credit {
    /// Order behind the camera: regi (0), skapt av (1), manus (2); nil for other crew jobs.
    var crewRank: Int? {
        let r = role.lowercased()
        if r.contains("direct") || r.contains("regi") { return 0 }
        if r.contains("creator") || r.contains("skaper") || r.contains("skapt") { return 1 }
        if ["writ", "screenplay", "manus", "novel", "story"].contains(where: { r.contains($0) }) { return 2 }
        return nil
    }
}

extension ItemDetail {
    /// «Skuespillere og team» split in two (owner's choice 30.11.2026): the people behind the camera first – regi,
    /// skapt av, manus, once per person – then the cast (regulars before guest stars, as the server sends them).
    var creditGroups: (crew: [Credit], cast: [Credit]) {
        var seen = Set<String>()
        let crew = self.crew
            .compactMap { c in c.crewRank.map { (c, $0) } }
            .sorted { $0.1 < $1.1 }
            .map { $0.0 }
            .filter { seen.insert($0.personId).inserted }
        return (crew, Array(cast.prefix(40)))
    }
}
