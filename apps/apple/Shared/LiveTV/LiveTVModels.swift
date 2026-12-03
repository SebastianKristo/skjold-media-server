import Foundation
import SwiftUI

// Direkte-TV på iPhone, iPad og Apple TV (docs/DIREKTE-TV.md, API-et i docs/API.md § Direkte-TV og § Opptak).
// En kopi av nettversjonen (web/src/pages/LiveTvPage.tsx, Recordings.tsx og web/src/player/LivePlayer.tsx): «Nå»,
// «TV-guide», spilleren med kanalbytte og «Ta opp», og opptakslisten. Mac-appen har egne typer (Shared/Mac).
//
// Typene leses romslig: felt som mangler eller har feil type gir standardverdier, og nye felt fra serveren (for
// eksempel kvalitet og gjentakelse på opptak) blir ikke en feil.

/// `liveTv` i `/api/system/info`: «Direkte-TV» vises bare når serveren har kanaler.
struct LiveTVInfo: Codable, Hashable, Sendable {
    var channels: Int
    /// Opptak som feilet det siste døgnet.
    var failedRecordings: Int

    init(channels: Int = 0, failedRecordings: Int = 0) {
        self.channels = channels
        self.failedRecordings = failedRecordings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channels = c.value(.channels, 0)
        failedRecordings = c.value(.failedRecordings, 0)
    }
}

/// Ett program i tablået.
struct LiveProgram: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var channelId: String
    var title: String
    var episodeTitle: String?
    var overview: String?
    var start: Date
    var end: Date
    var genres: [String]
    var isNews: Bool
    var isKids: Bool
    var isSports: Bool
    var isMovie: Bool
    var isLive: Bool
    var isRepeat: Bool
    var isPremiere: Bool
    /// Kanalen har ingen tablå: «<kanal> – direkte»
    var placeholder: Bool
    var imageUrl: String?
    /// Opptak: "program" (denne sendingen tas opp) eller "series" (serien tas opp)
    var recording: String?

    private enum CodingKeys: String, CodingKey {
        case id, channelId, title, episodeTitle, overview, start, end, genres, isNews, isKids, isSports, isMovie, isLive,
             isRepeat, isPremiere, placeholder, imageUrl, recording
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        channelId = c.value(.channelId, "")
        title = c.value(.title, "")
        episodeTitle = c.optional(.episodeTitle)
        overview = c.optional(.overview)
        guard let s = LiveTime.parse(c.optional(.start)), let e = LiveTime.parse(c.optional(.end)) else {
            throw DecodingError.dataCorruptedError(forKey: .start, in: c, debugDescription: "Ugyldig tid")
        }
        start = s
        end = e
        genres = c.value(.genres, [])
        isNews = c.value(.isNews, false)
        isKids = c.value(.isKids, false)
        isSports = c.value(.isSports, false)
        isMovie = c.value(.isMovie, false)
        isLive = c.value(.isLive, false)
        isRepeat = c.value(.isRepeat, false)
        isPremiere = c.value(.isPremiere, false)
        placeholder = c.value(.placeholder, false)
        imageUrl = c.optional(.imageUrl)
        recording = c.optional(.recording)
    }

    func isAiring(at now: Date = Date()) -> Bool { start <= now && now < end }
    func hasEnded(at now: Date = Date()) -> Bool { end <= now }

    /// 0…1 av sendetiden som har gått.
    func progress(at now: Date = Date()) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / total))
    }

    /// «18:00–19:00»
    var span: String { "\(LiveTime.clock(start))–\(LiveTime.clock(end))" }

    /// Merkene i programdetaljene (som web): Nyheter, Barn, Sport, Film, Direkte, Premiere, Reprise og sjangrene.
    var tags: [String] {
        var list: [String] = []
        if isNews { list.append("Nyheter") }
        if isKids { list.append("Barn") }
        if isSports { list.append("Sport") }
        if isMovie { list.append("Film") }
        if isLive { list.append("Direkte") }
        if isPremiere { list.append("Premiere") }
        if isRepeat { list.append("Reprise") }
        for genre in genres where !list.contains(genre) { list.append(genre) }
        return list
    }

    /// Kan programmet tas opp (ikke for barneprofiler, plassholdere eller programmer som er over)?
    func canRecord(isKid: Bool) -> Bool { !isKid && !placeholder && !hasEnded() }
}

/// En kanal, med det som går nå og neste program (`GET /api/livetv/channels`).
struct LiveChannel: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var number: Int?
    var name: String
    /// Kanalens egen logo (Skjolds bildeproxy); nil = navnet på kanalfargen
    var logoUrl: String?
    /// Bakgrunnen logoen vises på (#RRGGBB): lys brikke, kanalfargen eller logoens egen bakgrunn
    var logoBackground: String?
    var color: String?
    var skjoldId: String?
    var geoLabel: String?
    var kids: Bool
    var now: LiveProgram?
    var next: LiveProgram?

    private enum CodingKeys: String, CodingKey {
        case id, number, name, logoUrl, logoBackground, color, skjoldId, geoLabel, kids, now, next
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        number = c.optional(.number)
        name = c.value(.name, "Kanal")
        logoUrl = c.optional(.logoUrl)
        logoBackground = c.optional(.logoBackground)
        color = c.optional(.color)
        skjoldId = c.optional(.skjoldId)
        geoLabel = c.optional(.geoLabel)
        kids = c.value(.kids, false)
        now = c.optional(.now)
        next = c.optional(.next)
    }

    /// «1 NRK1»
    var numberedName: String { [number.map(String.init), name].compactMap { $0 }.joined(separator: " ") }
}

/// `GET /api/livetv/guide`
struct LiveGuide: Decodable, Sendable {
    var channels: [LiveChannel]
    var programs: [LiveProgram]

    private enum CodingKeys: String, CodingKey { case channels, programs }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channels = (c.optional(.channels) as LenientList<LiveChannel>?)?.values ?? []
        programs = (c.optional(.programs) as LenientList<LiveProgram>?)?.values ?? []
    }
}

/// `POST /api/livetv/channels/:id/playback`
struct LivePlayback: Decodable, Sendable {
    /// nil ved direkte avspilling (ingen Jellyfin-økt å stoppe)
    var sessionId: String?
    var url: String
    /// "direct" = kringkasterens HLS via Skjold (uten omkoding); "remux"/"transcode" = Jellyfin
    var method: String

    private enum CodingKeys: String, CodingKey { case sessionId, url, method }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = c.optional(.sessionId)
        url = try c.decode(String.self, forKey: .url)
        method = c.value(.method, "transcode")
    }

    var isDirect: Bool { method == "direct" }
}

// MARK: - Opptak

/// Et opptak (`Recording` i docs/API.md § Opptak).
struct LiveRecording: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var kind: String
    var channelName: String
    var logoUrl: String?
    var logoBackground: String?
    var color: String?
    var title: String
    var episodeTitle: String?
    var start: Date
    var end: Date
    /// scheduled | recording | done | failed | cancelled
    var status: String
    var error: String?
    var size: Double?
    /// Episoden i biblioteket «Opptak» (spilles som en vanlig tittel)
    var itemId: String?
    var commercials: Int
    var isRepeat: Bool

    private enum CodingKeys: String, CodingKey {
        case id, kind, channelName, logoUrl, logoBackground, color, title, episodeTitle, start, end, status, error, size,
             itemId, commercials, isRepeat
    }
    private struct Commercials: Decodable { var count: Int? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = c.value(.kind, "program")
        channelName = c.value(.channelName, "")
        logoUrl = c.optional(.logoUrl)
        logoBackground = c.optional(.logoBackground)
        color = c.optional(.color)
        title = c.value(.title, "Opptak")
        episodeTitle = c.optional(.episodeTitle)
        start = LiveTime.parse(c.optional(.start)) ?? Date()
        end = LiveTime.parse(c.optional(.end)) ?? start
        status = c.value(.status, "scheduled")
        error = c.optional(.error)
        size = c.optional(.size)
        itemId = c.optional(.itemId)
        commercials = (c.optional(.commercials) as Commercials?)?.count ?? 0
        isRepeat = c.value(.isRepeat, false)
    }

    /// Kanalen som `LiveChannel`-lignende brikke (logo eller navnet på kanalfargen).
    var chip: LiveChannelChipData {
        LiveChannelChipData(name: channelName, logoUrl: logoUrl, logoBackground: logoBackground, color: color)
    }

    /// «Ons 3. des. · 18:00–19:00»
    var when: String { LiveTime.when(start, end) }

    var statusText: String {
        switch status {
        case "scheduled": "Planlagt"
        case "recording": "Tar opp nå"
        case "done": "Ferdig"
        case "failed": "Feilet"
        case "cancelled": "Avbrutt"
        default: status
        }
    }
}

/// En serie som tas opp (`RecordingRule`).
struct LiveRecordingRule: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var channelName: String
    var logoUrl: String?
    var logoBackground: String?
    var title: String
    var newOnly: Bool
    var keepCount: Int?
    var keepDays: Int?
    var upcoming: Int
    var recorded: Int

    private enum CodingKeys: String, CodingKey {
        case id, channelName, logoUrl, logoBackground, title, newOnly, keepCount, keepDays, upcoming, recorded
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        channelName = c.value(.channelName, "")
        logoUrl = c.optional(.logoUrl)
        logoBackground = c.optional(.logoBackground)
        title = c.value(.title, "")
        newOnly = c.value(.newOnly, false)
        keepCount = c.optional(.keepCount)
        keepDays = c.optional(.keepDays)
        upcoming = c.value(.upcoming, 0)
        recorded = c.value(.recorded, 0)
    }

    var chip: LiveChannelChipData {
        LiveChannelChipData(name: channelName, logoUrl: logoUrl, logoBackground: logoBackground, color: nil)
    }

    /// «Bare nye · behold de siste 5 · 3 planlagt · 2 tatt opp»
    var summary: String {
        var parts: [String] = []
        if newOnly { parts.append("Bare nye") }
        if let keepCount { parts.append("Behold de siste \(keepCount)") }
        if let keepDays { parts.append("Slett etter \(keepDays) dager") }
        parts.append("\(upcoming) planlagt")
        parts.append("\(recorded) tatt opp")
        return parts.joined(separator: " · ")
    }
}

/// `GET /api/livetv/recordings`
struct LiveRecordingsOverview: Decodable, Sendable {
    struct Disk: Decodable, Sendable { var free: Double; var total: Double }
    var disk: Disk?
    var recordings: [LiveRecording]
    var rules: [LiveRecordingRule]

    private enum CodingKeys: String, CodingKey { case status, recordings, rules }
    private struct Status: Decodable { var disk: Disk? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        disk = (c.optional(.status) as Status?)?.disk
        recordings = (c.optional(.recordings) as LenientList<LiveRecording>?)?.values ?? []
        rules = (c.optional(.rules) as LenientList<LiveRecordingRule>?)?.values ?? []
    }

    /// «12 GB ledig av 500 GB»
    var diskText: String? {
        guard let disk, disk.total > 0 else { return nil }
        let free = ByteCountFormatter.string(fromByteCount: Int64(disk.free), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(disk.total), countStyle: .file)
        return "\(free) ledig av \(total)"
    }
}

/// Det som trengs for å tegne en kanalbrikke (kanal, opptak eller serie).
struct LiveChannelChipData: Hashable, Sendable {
    var name: String
    var logoUrl: String?
    var logoBackground: String?
    var color: String?
}

extension LiveChannel {
    var chip: LiveChannelChipData {
        LiveChannelChipData(name: name, logoUrl: logoUrl, logoBackground: logoBackground, color: color)
    }
}

// MARK: - Tid

enum LiveTime {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        return fractional.date(from: text) ?? plain.date(from: text)
    }

    /// ISO-8601 for spørringene (`from`/`to`).
    static func iso(_ date: Date) -> String { plain.string(from: date) }

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let shortDay = formatter("EEEd")
    private static let longDay = formatter("EEEEdMMMM")
    private static let mediumDay = formatter("EEEdMMM")

    /// «18:00»
    static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }

    /// «Onsdag 3. desember»
    static func long(_ date: Date) -> String { capitalized(longDay.string(from: date)) }

    /// «Ons 3. des. · 18:00–19:00»
    static func when(_ start: Date, _ end: Date) -> String {
        "\(capitalized(mediumDay.string(from: start))) · \(clock(start))–\(clock(end))"
    }

    /// Dagvelgeren i TV-guiden: «I dag», «I morgen», «Fre 5.»
    static func dayLabel(_ index: Int, _ date: Date) -> String {
        switch index {
        case 0: "I dag"
        case 1: "I morgen"
        default: capitalized(shortDay.string(from: date))
        }
    }

    static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "nb_NO")
        c.timeZone = .current
        return c
    }

    static func startOfDay(_ date: Date = Date()) -> Date { calendar.startOfDay(for: date) }
}

// MARK: - API

private struct LivePlayBody: Encodable {
    var quality: String
    var direct: Bool
    var fallbackReason: String?
}

private struct LiveRecordBody: Encodable {
    var programId: String
    var series: Bool?
    var newOnly: Bool?
    var keepCount: Int?
    var keepDays: Int?
}

private struct LiveOverviewEnvelope: Decodable { var overview: LiveRecordingsOverview }

extension APIClient {
    func liveChannels() async throws -> [LiveChannel] {
        let list: LenientList<LiveChannel> = try await get("/api/livetv/channels")
        return list.values
    }

    /// Tablået mellom `from` og `to` (høyst 50 timer).
    func liveGuide(from: Date, to: Date) async throws -> LiveGuide {
        try await get("/api/livetv/guide", query: [
            URLQueryItem(name: "from", value: LiveTime.iso(from)),
            URLQueryItem(name: "to", value: LiveTime.iso(to)),
        ])
    }

    /// Detaljene for ett program (beskrivelsen kan mangle i listene).
    func liveProgram(_ id: String) async throws -> LiveProgram {
        try await get("/api/livetv/programs/\(APIClient.pathComponent(id))")
    }

    /// Starter en kanal: `direct` = direkte via Skjold når kanalen kan det; `direct: false` = Jellyfin (med grunnen til at
    /// direkte avspilling feilet, så den står i serverloggen).
    func livePlayback(channelId: String, quality: String, direct: Bool, fallbackReason: String? = nil) async throws -> LivePlayback {
        try await send("POST", "/api/livetv/channels/\(APIClient.pathComponent(channelId))/playback",
                       body: LivePlayBody(quality: quality, direct: direct, fallbackReason: fallbackReason))
    }

    func liveRecordings() async throws -> LiveRecordingsOverview { try await get("/api/livetv/recordings") }

    /// «Ta opp dette programmet» eller «Ta opp serien» (alle sendinger med samme tittel på kanalen).
    func liveRecord(programId: String, series: Bool, newOnly: Bool = true, keepCount: Int? = nil,
                    keepDays: Int? = nil) async throws -> LiveRecordingsOverview {
        let body = series
            ? LiveRecordBody(programId: programId, series: true, newOnly: newOnly, keepCount: keepCount, keepDays: keepDays)
            : LiveRecordBody(programId: programId)
        let envelope: LiveOverviewEnvelope = try await send("POST", "/api/livetv/recordings", body: body)
        return envelope.overview
    }

    func liveCancelRecording(_ id: String) async throws -> LiveRecordingsOverview {
        try await send("POST", "/api/livetv/recordings/\(APIClient.pathComponent(id))/cancel")
    }

    func liveDeleteRecording(_ id: String) async throws -> LiveRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/\(APIClient.pathComponent(id))")
    }

    func liveDeleteRule(_ id: String) async throws -> LiveRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/rules/\(APIClient.pathComponent(id))")
    }
}

extension AppModel {
    /// «Direkte-TV» vises bare når serveren har kanaler (som web).
    var liveTVEnabled: Bool { (serverInfo?.liveTv?.channels ?? 0) > 0 }

    /// Opptak: ikke for barneprofiler (serveren svarer 403).
    var canRecordLiveTV: Bool { liveTVEnabled && user?.isKid != true }
}

// MARK: - Kanalbrikken

/// Kanalbrikken som på web: kanalens egen logo på bakgrunnen serveren har valgt (lys brikke, kanalfargen eller logoens
/// egen bakgrunn, så lyse logoer er lesbare). Uten logo (eller hvis den ikke lastes) står kanalnavnet på kanalfargen.
struct LiveChannelChip: View {
    @Environment(AppModel.self) private var model
    let chip: LiveChannelChipData
    /// Høyden; bredden er 1,6 × høyden (som web).
    var height: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(6, height * 0.2), style: .continuous)
        ZStack {
            if let url = logoURL {
                shape.fill(LiveColor.hex(chip.logoBackground) ?? Color.white.opacity(0.1))
                RemoteImage(url: url, contentMode: .fit, placeholderSymbol: nil)
                    .padding(max(3, height * 0.12))
            } else {
                shape.fill(LiveColor.hex(chip.color) ?? Color.white.opacity(0.12))
                Text(LiveColor.mark(chip.name))
                    .font(.system(size: max(10, height * (LiveColor.mark(chip.name).count > 4 ? 0.28 : 0.36)), weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 4)
            }
        }
        .frame(width: (height * 1.6).rounded(), height: height)
        .clipShape(shape)
        .accessibilityLabel(chip.name)
    }

    private var logoURL: URL? {
        guard let logo = chip.logoUrl else { return nil }
        return model.api.imageURL(logo, width: 160)
    }
}

enum LiveColor {
    /// «#RRGGBB» → farge.
    static func hex(_ text: String?) -> Color? {
        guard var text, !text.isEmpty else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    /// Tekstmerket når kanalen ikke har logo (som `channelMark` på web): «NRK1», «SVT2», ellers forbokstavene.
    static func mark(_ name: String) -> String {
        let compact = name.replacingOccurrences(of: " ", with: "")
        if compact.count <= 5 { return compact.uppercased() }
        let words = name.split(separator: " ")
        if words.count > 1 { return words.prefix(3).compactMap { $0.first.map(String.init) }.joined().uppercased() }
        return String(compact.prefix(4)).uppercased()
    }

    /// Rødt for «tas opp» og «DIREKTE».
    static let live = Color(red: 0.95, green: 0.27, blue: 0.23)
}

/// «DIREKTE» (grå når man ser litt etter sendingen) og «NÅ».
struct LiveBadge: View {
    var text = "DIREKTE"
    var behind = false
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: size * 0.4) {
            Circle().fill(behind ? Color.white.opacity(0.6) : Color.white).frame(width: size * 0.55, height: size * 0.55)
            Text(text).font(.system(size: size, weight: .bold)).tracking(size * 0.06)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, size * 0.7)
        .padding(.vertical, size * 0.3)
        .background(Capsule().fill(behind ? Color.white.opacity(0.22) : LiveColor.live))
        .accessibilityLabel(behind ? "Du ser litt etter sendingen" : "Du ser sendingen direkte")
    }
}

/// Liten pille («bare i Norge», sjangre).
struct LivePill: View {
    let text: String
    var size: CGFloat = 11

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.25)
            .background(Capsule().fill(Color.white.opacity(0.12)))
    }
}

/// Programmets fremdrift (gull på mørk skinne).
struct LiveProgressBar: View {
    let value: Double
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(Brand.goldLight).frame(width: geo.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Rød prikk for «tas opp».
struct LiveRecDot: View {
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(LiveColor.live).frame(width: size, height: size).accessibilityLabel("Tas opp")
    }
}

/// Spilleren åpnes for en kanal (fullskjerm).
struct LivePlayRequest: Identifiable, Hashable {
    let id = UUID()
    let channelId: String
}

/// Programdetaljene (med kanalen, hvis vi har den).
struct LiveProgramSelection: Identifiable, Hashable {
    var id: String { program.id }
    var program: LiveProgram
    var channel: LiveChannel?
}
