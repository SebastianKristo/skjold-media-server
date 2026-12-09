#if os(macOS)
import SwiftUI
import AVKit

// Opptaksmaskinen på Mac, som på web (docs/DIREKTE-TV.md § Opptak): fanen «Opptak» i Direkte-TV med
//  - Oversikt: det som tar opp nå (fremdrift, «Se fra start», «Stopp»), lagring («Plass til ca. 42 timer i 720p»),
//    konfliktvarsler og de neste opptakene som en tidslinje per dag,
//  - Serier og gjentakelser: regelkort (rediger, pause, slett),
//  - Ferdige: rutenett med bilde, varighet, kvalitet, størrelse og reklame (spill, behold for alltid, slett).
// «Nytt opptak» er et ark med veiviseren (fra programoversikten, serie, manuelt) – kvalitet, komprimering og buffer i alle.
// Ferdige opptak har «Komprimer nå» i ⋯-menyen og viser «Komprimerer … 42 %» / «2,1 GB → 540 MB».
// Høyreklikk på en kanal gir fortsatt «Ta opp dette programmet» / «Ta opp serien».

// MARK: - Modeller

struct MacRecording: Decodable, Identifiable, Sendable {
    struct Commercials: Decodable, Sendable { var status: String?; var count: Int? }
    /// Komprimeringen: «Komprimerer … 42 %», så størrelsen før og etter
    struct Compression: Decodable, Sendable {
        var status: String?
        var progress: Double?
        var error: String?
        var originalSize: Double?
        var size: Double?
        var encoder: String?
        var codec: String?
    }
    struct Conflict: Decodable, Sendable { var withTitles: [String]?; var limit: Int? }
    var id: String
    var ruleId: String?
    var kind: String
    var channelId: String
    var channelName: String
    var logoUrl: String?
    var logoBackground: String?
    var title: String
    var episodeTitle: String?
    var imageUrl: String?
    var isRepeat: Bool?
    var start: String
    var end: String
    var recordFrom: String?
    var recordTo: String?
    var status: String
    var error: String?
    var size: Double?
    var commercials: Commercials?
    var itemId: String?
    var createdBy: String?
    var finishedAt: String?
    var durationSeconds: Double?
    var quality: String?
    var qualityOverride: String?
    var resolutionLabel: String?
    var estimatedBytes: Double?
    var estimatedBytesPerHour: Double?
    var keepForever: Bool?
    var `repeat`: String?
    var conflict: Conflict?
    var compress: String?
    var compressLabel: String?
    var compressOverride: String?
    var compressMbPerHour: Double?
    var compression: Compression?
}

struct MacRecordingRule: Decodable, Identifiable, Sendable {
    var id: String
    var kind: String?
    var channelId: String
    var allChannels: Bool?
    var channelName: String?
    var logoUrl: String?
    var logoBackground: String?
    var title: String
    var newOnly: Bool
    var prePad: Int?
    var postPad: Int?
    var keepCount: Int?
    var keepDays: Int?
    var enabled: Bool?
    var quality: String?
    var qualityOverride: String?
    var timeFrom: String?
    var timeTo: String?
    var `repeat`: String?
    var startTime: String?
    var durationMinutes: Int?
    var compress: String?
    var compressOverride: String?
    var compressMbPerHour: Double?
    var upcoming: Int
    var recorded: Int
    var nextStart: String?
    var createdBy: String?
}

struct MacRecordingsOverview: Decodable, Sendable {
    struct Status: Decodable, Sendable {
        struct Disk: Decodable, Sendable { var free: Double; var total: Double; var used: Double }
        struct Estimate: Decodable, Sendable { var quality: String; var bytesPerHour: Double; var hours: Double? }
        var folder: String
        var disk: Disk?
        var comskip: Bool
        var prePad: Int
        var postPad: Int
        var quality: String?
        var maxConcurrent: Int?
        var estimate: Estimate?
        var scheduledBytes: Double?
        var enoughSpace: Bool?
        var compression: Compression?
        struct Compression: Decodable, Sendable { var mode: String; var label: String; var bytesPerHour: Double? }
    }
    struct Conflict: Decodable, Sendable, Identifiable {
        var recordingId: String
        var title: String
        var withTitles: [String]
        var from: String
        var limit: Int
        var id: String { recordingId }
    }
    var status: Status
    var recordings: [MacRecording]
    var rules: [MacRecordingRule]
    var conflicts: [Conflict]?
}

/// Valgene for komprimering (fra /api/livetv/recordings/qualities)
struct MacCompressOptions: Decodable, Sendable {
    struct Option: Decodable, Sendable, Identifiable { var id: String; var label: String; var bytesPerHour: Double?; var mbPerHour: Double? }
    var `default`: String
    var codecLabel: String?
    var options: [Option]
}

struct MacQualityOption: Decodable, Identifiable, Sendable {
    var id: String
    var label: String
    var resolutionLabel: String?
    var estimatedBytesPerHour: Double
    var measured: Bool
}
private struct MacQualities: Decodable { var `default`: String; var qualities: [MacQualityOption]; var compress: MacCompressOptions? }

struct MacGuideHit: Decodable, Identifiable, Sendable {
    var id: String
    var channelId: String
    var title: String
    var episodeTitle: String?
    var start: String
    var end: String
    var isRepeat: Bool?
    var recording: String?
}
struct MacGuideSearch: Decodable, Sendable {
    struct Title: Decodable, Sendable, Identifiable {
        var title: String
        var count: Int
        var channelIds: [String]
        var nextStart: String
        var id: String { title }
    }
    var programs: [MacGuideHit]
    var titles: [Title]
}

/// Brødteksten for nye opptak (alle valgene i veiviseren; nil-felt sendes ikke)
struct MacNewRecording: Encodable {
    var programId: String? = nil
    var series: Bool? = nil
    var title: String? = nil
    var channelId: String? = nil
    var newOnly: Bool? = nil
    var keepCount: Int? = nil
    var keepDays: Int? = nil
    var timeFrom: String? = nil
    var timeTo: String? = nil
    var start: String? = nil
    var end: String? = nil
    var `repeat`: String? = nil
    var quality: String? = nil
    /// nil = standarden; «off» | «small» | «medium» | «custom»
    var compress: String? = nil
    var compressMbPerHour: Int? = nil
    var prePad: Int? = nil
    var postPad: Int? = nil
}
/// «Komprimer nå»
private struct MacCompressBody: Encodable { var compress: String? }
private struct MacCreated: Decodable { var overview: MacRecordingsOverview }
private struct MacRecPatch: Encodable { var quality: String?; var keepForever: Bool? }
private struct MacRulePatch: Encodable {
    var enabled: Bool? = nil
    var quality: String? = nil
    var compress: String? = nil
    var compressMbPerHour: Int? = nil
    var newOnly: Bool? = nil
    var keepCount: Int? = nil
    var keepDays: Int? = nil
    /// Fra redigeringen: kvalitet og behold / slett sendes også når de er nil (= standard, alle, aldri)
    var full = false

    private enum Keys: String, CodingKey { case enabled, quality, newOnly, keepCount, keepDays, compress, compressMbPerHour }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(enabled, forKey: .enabled)
        try c.encodeIfPresent(newOnly, forKey: .newOnly)
        if full {
            try c.encode(quality, forKey: .quality)
            try c.encode(compress, forKey: .compress)
            try c.encodeIfPresent(compressMbPerHour, forKey: .compressMbPerHour)
            try c.encode(keepCount, forKey: .keepCount)
            try c.encode(keepDays, forKey: .keepDays)
        } else {
            try c.encodeIfPresent(quality, forKey: .quality)
            try c.encodeIfPresent(keepCount, forKey: .keepCount)
            try c.encodeIfPresent(keepDays, forKey: .keepDays)
        }
    }
}
private struct MacWatch: Decodable { var url: String?; var itemId: String? }

extension APIClient {
    func macRecordings() async throws -> MacRecordingsOverview { try await get("/api/livetv/recordings") }

    /// Tar opp programmet (eller serien: alle sendinger med samme tittel på kanalen, `newOnly` = bare nye).
    func macRecord(programId: String, series: Bool = false, newOnly: Bool = true) async throws -> MacRecordingsOverview {
        try await macCreateRecording(MacNewRecording(programId: programId, series: series ? true : nil, newOnly: series ? newOnly : nil))
    }

    func macCreateRecording(_ body: MacNewRecording) async throws -> MacRecordingsOverview {
        let r: MacCreated = try await send("POST", "/api/livetv/recordings", body: body)
        return r.overview
    }

    func macCancelRecording(_ id: String) async throws -> MacRecordingsOverview {
        try await send("POST", "/api/livetv/recordings/\(APIClient.pathComponent(id))/cancel")
    }

    func macDeleteRecording(_ id: String) async throws -> MacRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/\(APIClient.pathComponent(id))")
    }

    func macKeepForever(_ id: String, _ keep: Bool) async throws -> MacRecordingsOverview {
        try await send("PATCH", "/api/livetv/recordings/\(APIClient.pathComponent(id))", body: MacRecPatch(quality: nil, keepForever: keep))
    }

    func macDeleteRecordingRule(_ id: String) async throws -> MacRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/rules/\(APIClient.pathComponent(id))")
    }

    fileprivate func macPatchRule(_ id: String, _ patch: MacRulePatch) async throws -> MacRecordingsOverview {
        try await send("PATCH", "/api/livetv/recordings/rules/\(APIClient.pathComponent(id))", body: patch)
    }

    func macRecordingQualities(channelId: String?) async throws -> (String, [MacQualityOption], MacCompressOptions?) {
        let q: MacQualities = try await get("/api/livetv/recordings/qualities", query: channelId.map { [URLQueryItem(name: "channelId", value: $0)] } ?? [])
        return (q.default, q.qualities, q.compress)
    }

    /// «Komprimer nå» på et ferdig opptak (nil = opptakets valg, ellers «small» / «medium» / «custom»)
    func macCompressRecording(_ id: String, _ mode: String?) async throws -> MacRecordingsOverview {
        try await send("POST", "/api/livetv/recordings/\(APIClient.pathComponent(id))/compress", body: MacCompressBody(compress: mode))
    }

    /// Stopper komprimeringen (originalen beholdes)
    func macStopCompress(_ id: String) async throws -> MacRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/\(APIClient.pathComponent(id))/compress")
    }

    func macSearchGuide(_ text: String) async throws -> MacGuideSearch {
        try await get("/api/livetv/guide/search", query: [URLQueryItem(name: "q", value: text)])
    }

    /// «Se fra start»: adressen til opptaket som pågår (signert, uten nøkkelen)
    func macWatchRecording(_ id: String) async throws -> URL? {
        let w: MacWatch = try await get("/api/livetv/recordings/\(APIClient.pathComponent(id))/watch")
        return w.url.flatMap { url($0) }
    }
}

// MARK: - Formatering

enum MacRecordingFormat {
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return f
    }()
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMM"
        return f
    }()
    static let short: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEE d. MMM"
        return f
    }()

    static func time(_ iso: String?) -> String {
        guard let iso, let d = MacRelative.parse(iso) else { return "" }
        return clock.string(from: d)
    }

    /// «I dag», «I morgen», «Fredag 5. des.»
    static func dayLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "I dag" }
        if cal.isDateInTomorrow(date) { return "I morgen" }
        if cal.isDateInYesterday(date) { return "I går" }
        let s = day.string(from: date).replacingOccurrences(of: ".", with: "")
        return s.prefix(1).uppercased() + s.dropFirst() + "."
    }

    static func shortDay(_ iso: String) -> String {
        guard let d = MacRelative.parse(iso) else { return "" }
        let s = short.string(from: d)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// «45 min», «1 t», «1 t 30 min»
    static func duration(_ seconds: Double) -> String {
        let m = max(1, Int((seconds / 60).rounded()))
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) t" : "\(m / 60) t \(m % 60) min"
    }

    static func bytes(_ n: Double?) -> String {
        guard let n else { return "–" }
        return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .decimal)
    }

    static func quality(_ id: String?) -> String {
        switch id {
        case "best": "Beste"
        case "low": "Spar plass"
        case let q?: q
        default: "Standard"
        }
    }

    /// Målet per time for Liten / Middels (samme tall som serveren, MB = 1 000 000 byte)
    static func compressBytesPerHour(_ id: String) -> Double { id == "medium" ? 1.5e9 : 840e6 }

    static func compressLabel(_ id: String?) -> String {
        switch id {
        case "off": "Av"
        case "small": "Liten"
        case "medium": "Middels"
        case "custom": "Egendefinert"
        default: "Standard"
        }
    }

    /// «Komprimerer … 42 %», «Venter på komprimering», «2,1 GB → 540 MB» (nil = ingenting å vise)
    static func compression(_ c: MacRecording.Compression?) -> String? {
        switch c?.status {
        case "pending": "Venter på komprimering"
        case "running": "Komprimerer … \(Int(((c?.progress ?? 0) * 100).rounded())) %"
        case "failed": "Komprimeringen feilet – originalen er beholdt"
        case "skipped": "Ble ikke mindre – originalen er beholdt"
        case "done":
            if let a = c?.originalSize, let b = c?.size { "\(bytes(a)) → \(bytes(b))" } else { "Komprimert" }
        default: nil
        }
    }

    static func repeatLabel(_ id: String?) -> String {
        switch id {
        case "daily": "Daglig"
        case "weekdays": "Ukedager"
        case "weekly": "Ukentlig"
        default: "Én gang"
        }
    }

    /// «Plass til ca. 42 timer i 720p»
    static func space(_ hours: Double?, _ quality: String?) -> String {
        guard let hours else { return "Ukjent plass" }
        let q = Self.quality(quality)
        if hours < 1 { return "Plass til under én time i \(q)" }
        let h = Int(hours)
        return "Plass til ca. \(h) \(h == 1 ? "time" : "timer") i \(q)"
    }

    static func ads(_ c: MacRecording.Commercials?) -> String? {
        switch c?.status {
        case "pending", "running": return "Leter etter reklame …"
        case "failed": return "Reklamesøket feilet"
        case "done":
            let n = c?.count ?? 0
            return n == 0 ? "Ingen reklame funnet" : "Reklame merket: \(n) \(n == 1 ? "pause" : "pauser")"
        default: return nil
        }
    }

    static let red = Color(macHex: 0xE5484D)
}

// MARK: - Siden

/// Fanen «Opptak»: Oversikt / Serier og gjentakelser / Ferdige, og «Nytt opptak».
struct MacRecordingsView: View {
    @Environment(AppModel.self) private var model
    @State private var data: MacRecordingsOverview?
    @State private var tab = "overview"
    @State private var error: String?
    @State private var showNew = false
    @State private var editRule: MacRecordingRule?
    @State private var watching: MacRecording?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                ForEach([("overview", "Oversikt"), ("rules", "Serier og gjentakelser"), ("done", "Ferdige")], id: \.0) { id, label in
                    Button {
                        tab = id
                    } label: {
                        HStack(spacing: 6) {
                            if id == "overview", !live.isEmpty { MacRecPulse() }
                            Text(label)
                            if count(id) > 0 { Text("\(count(id))").opacity(0.6) }
                        }
                    }
                    .buttonStyle(WebButtonStyle(height: 32, pill: true, isOn: tab == id))
                }
                Spacer()
                Button {
                    showNew = true
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(MacRecordingFormat.red).frame(width: 10, height: 10)
                        Text("Nytt opptak")
                    }
                }
                .buttonStyle(.webPrimary)
                .disabled(data == nil)
            }
            if let error, data == nil {
                WebErrorState(message: error) { Task { await load() } }
            } else if let data {
                switch tab {
                case "rules": rules(data)
                case "done": done(data)
                default: overview(data)
                }
                Text("Opptakene lagres i \(data.status.folder) og spilles fra biblioteket «Opptak». \(copyText(data.status.compression)) Buffer som standard: \(data.status.prePad) min før og \(data.status.postPad) min etter. \(data.status.comskip ? "Reklame finnes med Comskip." : "Reklame finnes med svart bilde og stillhet.")")
                    .font(.web(WebUI.fsCaption))
                    .foregroundStyle(WebUI.text3)
            } else {
                WebLoader()
            }
        }
        .padding(.horizontal, WebUI.gutter)
        .task {
            while !Task.isCancelled {
                await load()
                // Oftere mens noe komprimeres (fremdriften står på opptaket)
                let busy = (data?.recordings ?? []).contains { ["pending", "running"].contains($0.compression?.status ?? "") }
                try? await Task.sleep(for: .seconds(busy ? 3 : 15))
            }
        }
        .sheet(isPresented: $showNew) {
            MacNewRecordingSheet(defaults: (data?.status.prePad ?? 1, data?.status.postPad ?? 5)) { data = $0 }
                .environment(model)
        }
        .sheet(item: $editRule) { rule in
            MacRuleEditSheet(rule: rule) { data = $0 }.environment(model)
        }
        .sheet(item: $watching) { r in
            MacWatchFromStartSheet(recording: r).environment(model)
        }
    }

    private var live: [MacRecording] { (data?.recordings ?? []).filter { $0.status == "recording" } }
    private var scheduled: [MacRecording] { (data?.recordings ?? []).filter { $0.status == "scheduled" }.sorted { $0.start < $1.start } }
    private var finished: [MacRecording] {
        (data?.recordings ?? []).filter { $0.status == "done" || ($0.status == "cancelled" && ($0.size ?? 0) > 0) }.sorted { $0.start > $1.start }
    }

    private func count(_ id: String) -> Int {
        switch id {
        case "rules": data?.rules.count ?? 0
        case "done": finished.count
        default: scheduled.count + live.count
        }
    }

    private func load() async {
        do {
            data = try await model.api.macRecordings()
            error = nil
        } catch is CancellationError {
        } catch {
            if data == nil { self.error = error.localizedDescription }
        }
    }

    private func act(_ fn: @escaping () async throws -> MacRecordingsOverview) {
        Task {
            do { data = try await fn() } catch { self.error = error.localizedDescription }
        }
    }

    private func canChange(_ createdBy: String?) -> Bool {
        model.user?.isAdmin == true || (createdBy != nil && createdBy == model.user?.id)
    }

    // MARK: Oversikt

    @ViewBuilder private func overview(_ data: MacRecordingsOverview) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 12) {
                if live.isEmpty {
                    idleCard
                } else {
                    ForEach(live) { r in nowCard(r) }
                }
            }
            .frame(maxWidth: .infinity)
            diskCard(data.status)
                .frame(width: 340)
        }
        ForEach(data.conflicts ?? []) { c in
            notice(tone: WebUI.warning, title: "«\(c.title)» får ikke plass – grensen er \(c.limit) samtidig",
                  text: "\(MacRecordingFormat.time(c.from)): kolliderer med \(c.withTitles.map { "«\($0)»" }.joined(separator: " og ")). Det starter når et av dem er ferdig.")
        }
        if data.status.enoughSpace == false {
            notice(tone: WebUI.danger, title: "For lite plass",
                  text: "De planlagte opptakene trenger ca. \(MacRecordingFormat.bytes(data.status.scheduledBytes)), men det er bare \(MacRecordingFormat.bytes(data.status.disk?.free)) ledig.")
        }
        if let failed = data.recordings.first(where: { $0.status == "failed" && recent($0.finishedAt) }) {
            notice(tone: WebUI.danger, title: "Opptaket «\(failed.title)» feilet", text: failed.error ?? "Ukjent feil")
        }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Neste opptak").font(.web(WebUI.fsHeading, .bold))
            if !scheduled.isEmpty { Text("\(scheduled.count)").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3) }
        }
        .padding(.top, 6)
        if scheduled.isEmpty {
            HStack {
                Text("Ingen planlagte opptak.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                Spacer()
                Button { showNew = true } label: { Label("Nytt opptak", systemImage: "plus") }.buttonStyle(WebButtonStyle(height: 32))
            }
            .padding(16)
            .background(card)
        } else {
            ForEach(days, id: \.0) { label, items in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(label).font(.web(WebUI.fsHeadline, .semibold))
                        Text("\(items.count) opptak").font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
                    }
                    ForEach(items) { r in timelineRow(r) }
                }
            }
        }
    }

    private var days: [(String, [MacRecording])] {
        var out: [(String, [MacRecording])] = []
        for r in scheduled {
            guard let d = MacRelative.parse(r.start) else { continue }
            let label = MacRecordingFormat.dayLabel(d)
            if out.last?.0 == label { out[out.count - 1].1.append(r) } else { out.append((label, [r])) }
        }
        return out
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2)
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
    }

    private var idleCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "record.circle")
                .font(.system(size: 20))
                .foregroundStyle(WebUI.text3)
                .frame(width: 48, height: 48)
                .background(Circle().fill(WebUI.surface3))
            VStack(alignment: .leading, spacing: 4) {
                Text("Ingenting tas opp nå").font(.web(WebUI.fsHeadline, .semibold))
                if let next = scheduled.first {
                    Text("Neste: \(next.title) på \(next.channelName) \(MacRelative.text(next.recordFrom ?? next.start) ?? "")")
                        .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                } else {
                    Text("Ingen planlagte opptak. Velg «Nytt opptak» for å planlegge.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        .background(card)
    }

    private func nowCard(_ r: MacRecording) -> some View {
        let from = MacRelative.parse(r.recordFrom ?? r.start) ?? Date()
        let to = MacRelative.parse(r.recordTo ?? r.end) ?? Date()
        let progress = min(1, max(0, Date().timeIntervalSince(from) / max(1, to.timeIntervalSince(from))))
        return ZStack(alignment: .topLeading) {
            if let img = model.api.imageURL(r.imageUrl, width: 960) {
                RemoteImage(url: img, contentMode: .fill, placeholderSymbol: nil)
                    .opacity(0.5)
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing))
                    .allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    logo(r.channelId, r.channelName, r.logoUrl, r.logoBackground)
                    Text(r.channelName).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                    Spacer()
                    HStack(spacing: 6) {
                        MacRecPulse()
                        Text("TAR OPP").font(.webMono(WebUI.fsLabel)).tracking(1)
                    }
                    .foregroundStyle(Color(macHex: 0xFF8A8D))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(MacRecordingFormat.red.opacity(0.16)))
                }
                Text(r.title).font(.web(WebUI.fsHeading, .bold))
                if let ep = r.episodeTitle { Text(ep).font(.web(WebUI.fsBody)).foregroundStyle(WebUI.text2) }
                ProgressView(value: progress).tint(MacRecordingFormat.red).frame(maxWidth: 520)
                HStack(spacing: 14) {
                    Text("\(MacRecordingFormat.time(r.recordFrom))–\(MacRecordingFormat.time(r.recordTo))")
                    Text("\(MacRecordingFormat.duration(max(60, to.timeIntervalSinceNow))) igjen")
                    if let q = r.resolutionLabel ?? r.quality { WebPill(text: MacRecordingFormat.quality(q)) }
                    if let b = r.estimatedBytes { Text("≈ \(MacRecordingFormat.bytes(b))") }
                }
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text2)
                HStack(spacing: 8) {
                    Button { watching = r } label: { Label("Se fra start", systemImage: "play.fill") }
                        .buttonStyle(.webPlay)
                    if canChange(r.createdBy) {
                        Button { act { try await model.api.macCancelRecording(r.id) } } label: { Label("Stopp", systemImage: "stop.fill") }
                            .buttonStyle(.web)
                    }
                }
                .padding(.top, 6)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous))
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(MacRecordingFormat.red.opacity(0.35), lineWidth: 1))
    }

    private func diskCard(_ s: MacRecordingsOverview.Status) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LAGRING").font(.webMono(WebUI.fsLabel)).tracking(1.5).foregroundStyle(WebUI.text3)
            if let d = s.disk {
                Text(MacRecordingFormat.space(s.estimate?.hours, s.estimate?.quality ?? s.quality))
                    .font(.web(WebUI.fsSubtitle, .bold))
                Text("\(MacRecordingFormat.bytes(d.free)) ledig av \(MacRecordingFormat.bytes(d.total))")
                    .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                GeometryReader { geo in
                    let other = max(0, (d.total - d.free - d.used) / max(1, d.total))
                    let rec = d.used / max(1, d.total)
                    let plan = min(1 - other - rec, (s.scheduledBytes ?? 0) / max(1, d.total))
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.white.opacity(0.2)).frame(width: geo.size.width * other)
                        Rectangle().fill(WebUI.accent).frame(width: geo.size.width * rec)
                        Rectangle().fill(WebUI.accent.opacity(0.4)).frame(width: geo.size.width * max(0, plan))
                        Spacer(minLength: 0)
                    }
                    .background(WebUI.surface3)
                    .clipShape(Capsule())
                }
                .frame(height: 8)
                .padding(.vertical, 4)
                HStack(spacing: 14) {
                    legend(WebUI.accent, "Opptak \(MacRecordingFormat.bytes(d.used))")
                    if let p = s.scheduledBytes, p > 0 { legend(WebUI.accent.opacity(0.4), "Planlagt ≈ \(MacRecordingFormat.bytes(p))") }
                }
                Divider().overlay(WebUI.line).padding(.top, 4)
                HStack {
                    Text((s.maxConcurrent ?? 0) > 0 ? "Inntil \(s.maxConcurrent ?? 0) opptak samtidig" : "Ingen grense for samtidige opptak")
                    Spacer()
                    Text("Standard: \(MacRecordingFormat.quality(s.quality))")
                }
                .font(.web(WebUI.fsCaption))
                .foregroundStyle(WebUI.text3)
            } else {
                Text("Opptaksmappen finnes ikke. Velg den under Innstillinger › Direkte-TV › Opptak.")
                    .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(text)
        }
        .font(.web(WebUI.fsCaption))
        .foregroundStyle(WebUI.text2)
    }

    private func notice(tone: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(tone)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.web(WebUI.fsSmall, .semibold))
                Text(text).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(tone.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(tone.opacity(0.35), lineWidth: 1))
    }

    private func timelineRow(_ r: MacRecording) -> some View {
        let dur = (MacRelative.parse(r.end) ?? Date()).timeIntervalSince(MacRelative.parse(r.start) ?? Date())
        return HStack(spacing: 0) {
            VStack(alignment: .trailing, spacing: 0) {
                Text(MacRecordingFormat.time(r.start)).font(.web(WebUI.fsBody, .semibold))
                Text(MacRecordingFormat.time(r.end)).font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
            }
            .monospacedDigit()
            .frame(width: 56, alignment: .trailing)
            ZStack {
                Rectangle().fill(WebUI.lineStrong).frame(width: 2)
                Circle().strokeBorder(r.conflict != nil ? WebUI.warning : MacRecordingFormat.red, lineWidth: 2)
                    .background(Circle().fill(WebUI.bg))
                    .frame(width: 12, height: 12)
            }
            .frame(width: 32)
            HStack(spacing: 12) {
                logo(r.channelId, r.channelName, r.logoUrl, r.logoBackground)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 0) {
                        Text(r.title).font(.web(WebUI.fsBody, .semibold))
                        if let ep = r.episodeTitle { Text(" · \(ep)").font(.web(WebUI.fsBody)).foregroundStyle(WebUI.text2) }
                    }
                    .lineLimit(1)
                    HStack(spacing: 10) {
                        WebPill(text: MacRecordingFormat.quality(r.qualityOverride ?? r.quality))
                        if let c = r.compress, c != "off" { Label(r.compressLabel ?? MacRecordingFormat.compressLabel(c), systemImage: "arrow.down.right.and.arrow.up.left") }
                        Text(MacRecordingFormat.duration(dur))
                        if let b = r.estimatedBytes { Text("≈ \(MacRecordingFormat.bytes(b))") }
                        if r.kind == "series" { Label("Serie", systemImage: "square.stack") }
                        if let rep = r.repeat, rep != "once" { Label(MacRecordingFormat.repeatLabel(rep), systemImage: "repeat") }
                        if r.isRepeat == true { Text("Reprise") }
                        if r.conflict != nil { WebPill(text: "Konflikt", tone: WebUI.warning) }
                    }
                    .font(.web(WebUI.fsCaption))
                    .foregroundStyle(WebUI.text2)
                }
                Spacer(minLength: 0)
                if canChange(r.createdBy) {
                    Menu {
                        Section("Kvalitet") {
                            Button { patchQuality(r, nil) } label: { qualityLabel("Standard", on: r.qualityOverride == nil) }
                            ForEach(["best", "1080p", "720p", "540p", "low"], id: \.self) { q in
                                Button { patchQuality(r, q) } label: { qualityLabel(MacRecordingFormat.quality(q), on: r.qualityOverride == q) }
                            }
                        }
                        Section("Komprimering") {
                            Button { patchCompress(r, nil) } label: { qualityLabel("Standard", on: r.compressOverride == nil) }
                            ForEach(["off", "small", "medium"], id: \.self) { c in
                                Button { patchCompress(r, c) } label: { qualityLabel(MacRecordingFormat.compressLabel(c), on: r.compressOverride == c) }
                            }
                        }
                        Divider()
                        Button(role: .destructive) { act { try await model.api.macCancelRecording(r.id) } } label: {
                            Label(r.kind == "series" ? "Ikke ta opp denne episoden" : "Avbryt opptaket", systemImage: "xmark")
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 28, height: 28)
                    }
                    .menuStyle(.button)
                    .skjoldPlainButton()
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(r.conflict != nil ? WebUI.warning.opacity(0.45) : WebUI.line, lineWidth: 1))
        }
    }

    @ViewBuilder private func qualityLabel(_ text: String, on: Bool) -> some View {
        if on { Label(text, systemImage: "checkmark") } else { Text(text) }
    }

    private func patchQuality(_ r: MacRecording, _ q: String?) {
        act { try await model.api.send("PATCH", "/api/livetv/recordings/\(APIClient.pathComponent(r.id))", body: MacQualityPatch(quality: q)) }
    }

    private func copyText(_ c: MacRecordingsOverview.Status.Compression?) -> String {
        guard let c, c.mode != "off" else { return "Strømmen kopieres uten omkoding." }
        return "Strømmen kopieres og komprimeres etterpå (\(c.label))."
    }

    private func patchCompress(_ r: MacRecording, _ c: String?) {
        act { try await model.api.send("PATCH", "/api/livetv/recordings/\(APIClient.pathComponent(r.id))", body: MacCompressPatch(compress: c)) }
    }

    private func logo(_ id: String, _ name: String, _ url: String?, _ bg: String?) -> some View {
        MacChannelLogo(channel: MacLiveChannel(id: id, number: nil, name: name, logoUrl: url, logoBackground: bg, color: nil), width: 48, height: 30)
    }

    private func recent(_ iso: String?) -> Bool {
        guard let iso, let d = MacRelative.parse(iso) else { return false }
        return Date().timeIntervalSince(d) < 7 * 86400
    }

    // MARK: Regler

    @ViewBuilder private func rules(_ data: MacRecordingsOverview) -> some View {
        if data.rules.isEmpty {
            WebEmptyState(systemImage: "square.stack", title: "Ingen serier eller gjentakelser",
                          message: "Velg «Serie» i «Nytt opptak» for å ta opp alle episoder av et program, eller «Manuelt» med gjentakelse.")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 16) {
                ForEach(data.rules) { rule in ruleCard(rule) }
            }
        }
    }

    private func ruleCard(_ rule: MacRecordingRule) -> some View {
        let manual = rule.kind == "manual"
        let enabled = rule.enabled != false
        var facts: [String] = []
        if manual {
            facts = ["\(MacRecordingFormat.repeatLabel(rule.repeat)) \(rule.startTime ?? "")", rule.durationMinutes.map { MacRecordingFormat.duration(Double($0 * 60)) } ?? ""]
        } else {
            facts.append(rule.newOnly ? "Bare nye episoder" : "Alle sendinger")
            if let f = rule.timeFrom, let t = rule.timeTo { facts.append("\(f)–\(t)") } else { facts.append("Hele døgnet") }
            if let n = rule.keepCount { facts.append("Behold de siste \(n)") }
            if let d = rule.keepDays { facts.append("Slett etter \(d) dager") }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if rule.allChannels == true {
                    Image(systemName: "square.grid.2x2").foregroundStyle(WebUI.accent)
                        .frame(width: 48, height: 30)
                        .background(RoundedRectangle(cornerRadius: WebUI.rSM).fill(WebUI.accentSoft))
                } else {
                    logo(rule.channelId, rule.channelName ?? "", rule.logoUrl, rule.logoBackground)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.title).font(.web(WebUI.fsHeadline, .semibold)).lineLimit(1)
                    Text("\(rule.channelName ?? "Kanalen finnes ikke") · \(manual ? "Gjentatt opptak" : "Serie")")
                        .font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
                }
                Spacer(minLength: 0)
                if !enabled { WebPill(text: "Pause", tone: WebUI.warning) }
            }
            HStack(spacing: 10) {
                WebPill(text: MacRecordingFormat.quality(rule.qualityOverride ?? rule.quality))
                Text(facts.filter { !$0.isEmpty }.joined(separator: " · ")).font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text2).lineLimit(2)
            }
            Divider().overlay(WebUI.line)
            HStack(alignment: .bottom, spacing: 20) {
                stat("\(rule.recorded)", "ligger")
                stat("\(rule.upcoming)", "kommer")
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Neste").font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
                    Text(rule.nextStart.flatMap { iso in MacRelative.parse(iso).map { "\(MacRecordingFormat.dayLabel($0)) \(MacRecordingFormat.clock.string(from: $0))" } } ?? (enabled ? "Ikke i guiden ennå" : "–"))
                        .font(.web(WebUI.fsSmall, .semibold))
                }
            }
            Divider().overlay(WebUI.line)
            if canChange(rule.createdBy) {
                HStack(spacing: 8) {
                    Button { editRule = rule } label: { Label("Rediger", systemImage: "pencil") }.buttonStyle(WebButtonStyle(height: 32))
                    Button { act { try await model.api.macPatchRule(rule.id, MacRulePatch(enabled: !enabled)) } } label: {
                        Label(enabled ? "Pause" : "Fortsett", systemImage: enabled ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(WebButtonStyle(height: 32))
                    Spacer()
                    WebIconButton(systemImage: "trash", label: "Slett regelen", size: 32, iconSize: 13) {
                        act { try await model.api.macDeleteRecordingRule(rule.id) }
                    }
                }
            }
        }
        .padding(16)
        .background(card)
        .opacity(enabled ? 1 : 0.75)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.web(WebUI.fsSubtitle, .bold)).monospacedDigit()
            Text(label).font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
        }
    }

    // MARK: Ferdige

    @ViewBuilder private func done(_ data: MacRecordingsOverview) -> some View {
        if finished.isEmpty {
            WebEmptyState(systemImage: "record.circle", title: "Ingen ferdige opptak", message: "Ferdige opptak havner her og i biblioteket «Opptak».")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16, alignment: .top)], spacing: 16) {
                ForEach(finished) { r in doneCard(r) }
            }
        }
        let failed = data.recordings.filter { $0.status == "failed" }
        if !failed.isEmpty {
            Text("Feilet").font(.web(WebUI.fsHeading, .bold)).padding(.top, 8)
            ForEach(failed.prefix(10)) { r in
                HStack(spacing: 12) {
                    logo(r.channelId, r.channelName, r.logoUrl, r.logoBackground)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).font(.web(WebUI.fsSmall, .semibold))
                        Text("\(MacRecordingFormat.shortDay(r.start)) \(MacRecordingFormat.time(r.start)) · \(r.error ?? "Opptaket feilet")")
                            .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if canChange(r.createdBy) {
                        WebIconButton(systemImage: "xmark", label: "Fjern", size: 28, iconSize: 12) { act { try await model.api.macDeleteRecording(r.id) } }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.danger.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(WebUI.danger.opacity(0.25), lineWidth: 1))
            }
        }
    }

    private func doneCard(_ r: MacRecording) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if let id = r.itemId { model.play(id, startPosition: nil) }
            } label: {
                ZStack {
                    WebUI.surface3
                    if let img = model.api.imageURL(r.imageUrl, width: 480) {
                        RemoteImage(url: img, contentMode: .fill, placeholderSymbol: nil)
                    } else {
                        logo(r.channelId, r.channelName, r.logoUrl, r.logoBackground)
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipped()
                .overlay(alignment: .topLeading) {
                    if let q = r.resolutionLabel ?? r.quality { WebPill(text: MacRecordingFormat.quality(q)).padding(8) }
                }
                .overlay(alignment: .topTrailing) {
                    if r.keepForever == true {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(WebUI.accent)
                            .frame(width: 22, height: 22).background(Circle().fill(Color.black.opacity(0.66))).padding(8)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(MacRecordingFormat.duration(r.durationSeconds ?? 0))
                        .font(.web(WebUI.fsCaption)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Capsule().fill(Color.black.opacity(0.66))).padding(8)
                }
            }
            .skjoldPlainButton()
            .disabled(r.itemId == nil)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.title).font(.web(WebUI.fsBody, .semibold)).lineLimit(1)
                if let ep = r.episodeTitle { Text(ep).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).lineLimit(1) }
                Text("\(MacRecordingFormat.shortDay(r.start)) · \(r.channelName)").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                HStack(spacing: 10) {
                    Text(MacRecordingFormat.bytes(r.size))
                    if let ads = MacRecordingFormat.ads(r.commercials) {
                        Text(ads).foregroundStyle((r.commercials?.count ?? 0) > 0 ? Color(macHex: 0x6FD1C2) : WebUI.text3)
                    }
                    if r.itemId == nil, r.status == "done" { Text("Venter på biblioteket") }
                }
                .font(.web(WebUI.fsCaption))
                .foregroundStyle(WebUI.text3)
                .padding(.top, 2)
                if let text = MacRecordingFormat.compression(r.compression) {
                    compressionLine(r, text)
                }
                HStack(spacing: 6) {
                    if let id = r.itemId {
                        Button { model.play(id, startPosition: nil) } label: { Label("Spill av", systemImage: "play.fill") }
                            .buttonStyle(WebButtonStyle(kind: .play, height: 32))
                    }
                    Spacer()
                    if canChange(r.createdBy) {
                        WebIconButton(systemImage: r.keepForever == true ? "lock.fill" : "lock", label: r.keepForever == true ? "Ikke behold for alltid" : "Behold for alltid",
                                      size: 32, iconSize: 13, isOn: r.keepForever == true) {
                            act { try await model.api.macKeepForever(r.id, !(r.keepForever ?? false)) }
                        }
                        WebIconButton(systemImage: "trash", label: "Slett", size: 32, iconSize: 13) {
                            act { try await model.api.macDeleteRecording(r.id) }
                        }
                        compressMenu(r)
                    }
                }
                .padding(.top, 10)
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous))
        .background(card)
    }

    /// «Komprimerer … 42 %» med stripe, eller «2,1 GB → 540 MB» og kodeken (kapsel med fyll og kant, som web)
    private func compressionLine(_ r: MacRecording, _ text: String) -> some View {
        let c = r.compression
        let tone: Color = c?.status == "failed" ? WebUI.danger : c?.status == "done" ? WebUI.accent : WebUI.text2
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: c?.status == "failed" ? "exclamationmark.circle" : "arrow.down.right.and.arrow.up.left").font(.system(size: 10, weight: .semibold))
                Text(text).monospacedDigit()
                if c?.status == "done", let codec = c?.codec { Text(codec == "hevc" ? "H.265" : "H.264").font(.webMono(WebUI.fsLabel)) }
            }
            .font(.web(WebUI.fsCaption, .medium))
            .foregroundStyle(tone)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(tone.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tone.opacity(0.3), lineWidth: 1))
            .help(c?.error ?? c?.encoder ?? "")
            if c?.status == "running" {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(WebUI.surface3)
                        Capsule().fill(WebUI.accent).frame(width: geo.size.width * min(1, max(0, c?.progress ?? 0)))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.top, 6)
    }

    /// Menyen på et ferdig opptak: «Komprimer nå» (Liten / Middels / Egendefinert) eller «Stopp komprimeringen»
    private func compressMenu(_ r: MacRecording) -> some View {
        let busy = ["pending", "running"].contains(r.compression?.status ?? "")
        let dur = r.durationSeconds ?? 0
        return Menu {
            if busy {
                Button(role: .destructive) { act { try await model.api.macStopCompress(r.id) } } label: {
                    Label(r.compression?.status == "running" ? "Stopp komprimeringen" : "Ta ut av komprimeringskøen", systemImage: "xmark")
                }
            } else {
                Section(r.compression?.status == "done" ? "Komprimer mer" : "Komprimer nå") {
                    ForEach(["small", "medium"], id: \.self) { mode in
                        let bph = MacRecordingFormat.compressBytesPerHour(mode)
                        Button {
                            act { try await model.api.macCompressRecording(r.id, mode) }
                        } label: {
                            Text("\(MacRecordingFormat.compressLabel(mode)) – ≈ \(MacRecordingFormat.bytes(bph * dur / 3600))")
                        }
                        .disabled(bph * dur / 3600 >= (r.size ?? 0) * 0.95)
                    }
                    Button("Egendefinert (størrelsen fra innstillingene)") { act { try await model.api.macCompressRecording(r.id, "custom") } }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 32)
                .background(Circle().fill(WebUI.fill))
                .overlay(Circle().strokeBorder(WebUI.line, lineWidth: 1))
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Komprimer")
    }
}

/// nil = standarden for komprimering (sendes som null)
private struct MacCompressPatch: Encodable {
    var compress: String?
    private enum Keys: String, CodingKey { case compress }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(compress, forKey: .compress)
    }
}

/// nil = standardkvaliteten (sendes som null)
private struct MacQualityPatch: Encodable {
    var quality: String?
    private enum Keys: String, CodingKey { case quality }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(quality, forKey: .quality)
    }
}

/// Den røde, pulserende prikken («tar opp nå»).
struct MacRecPulse: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(MacRecordingFormat.red)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(MacRecordingFormat.red.opacity(on ? 0 : 0.6), lineWidth: on ? 6 : 0).scaleEffect(on ? 1.9 : 1))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { on = true }
            }
    }
}

// MARK: - Veiviseren (ark)

/// «Nytt opptak»: fra programoversikten, serie eller manuelt – med kvalitet og buffer.
struct MacNewRecordingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let defaults: (Int, Int)
    let onSaved: (MacRecordingsOverview) -> Void

    @State private var kind: String?
    @State private var text = ""
    @State private var search: MacGuideSearch?
    @State private var channels: [MacLiveChannel] = []
    @State private var program: MacGuideHit?
    @State private var title: String?
    @State private var seriesChannel = "*"
    @State private var newOnly = true
    @State private var keepCount = 0
    @State private var keepDays = 0
    @State private var window = "all"
    @State private var manualChannel = ""
    @State private var manualStart = Date().addingTimeInterval(300)
    @State private var manualEnd = Date().addingTimeInterval(3900)
    @State private var manualName = ""
    @State private var repeatMode = "once"
    @State private var quality: String?
    @State private var compress: String?
    @State private var compressMb: Int?
    @State private var pre = 1
    @State private var post = 5
    @State private var busy = false
    @State private var error: String?

    private static let windows: [(String, String, String?, String?)] = [
        ("all", "Hele døgnet", nil, nil), ("evening", "Kvelder", "18:00", "23:59"), ("day", "Dagtid", "06:00", "17:59"), ("night", "Natt", "00:00", "05:59"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "record.circle").foregroundStyle(WebUI.accent)
                Text(kindTitle).font(.web(WebUI.fsHeading, .bold))
                Spacer()
                WebIconButton(systemImage: "xmark", label: "Lukk", size: 32, iconSize: 13) { dismiss() }
            }
            .padding(20)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch kind {
                    case "program": programStep
                    case "series": seriesStep
                    case "manual": manualStep
                    default: pickStep
                    }
                    if let error {
                        Label(error, systemImage: "info.circle").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.danger)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            if kind != nil {
                Divider().overlay(WebUI.line)
                HStack {
                    Button { kind = nil; error = nil } label: { Label("Tilbake", systemImage: "chevron.left") }.buttonStyle(.webGhost)
                    Spacer()
                    Button { save() } label: {
                        HStack(spacing: 8) {
                            Circle().fill(MacRecordingFormat.red).frame(width: 10, height: 10)
                            Text(busy ? "Lagrer …" : kind == "series" ? "Ta opp serien" : "Planlegg opptak")
                        }
                    }
                    .buttonStyle(.webPrimary)
                    .disabled(!ready || busy)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(16)
            }
        }
        .frame(width: 720, height: kind == nil ? 380 : 640)
        .background(WebUI.surfacePop)
        .task {
            channels = (try? await model.api.macLiveChannels()) ?? []
            if manualChannel.isEmpty { manualChannel = channels.first?.id ?? "" }
        }
        .task(id: text) {
            let q = text.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { search = nil; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            search = try? await model.api.macSearchGuide(q)
        }
    }

    private var kindTitle: String {
        switch kind {
        case "program": "Fra programoversikten"
        case "series": "Serie"
        case "manual": "Manuelt"
        default: "Nytt opptak"
        }
    }

    private var ready: Bool {
        switch kind {
        case "program": program != nil
        case "series": title != nil
        case "manual": !manualChannel.isEmpty
        default: false
        }
    }

    private func channelName(_ id: String) -> String { channels.first { $0.id == id }?.name ?? id }

    private var pickStep: some View {
        VStack(spacing: 10) {
            kindRow("program", "calendar", "Fra programoversikten", "Søk etter en tittel på alle kanalene og velg sendingen.")
            kindRow("series", "square.stack", "Serie", "Alle episoder av et program – bare nye, på én kanal eller alle.")
            kindRow("manual", "clock", "Manuelt", "Kanal, dato, start og slutt. Én gang, daglig, ukedager eller ukentlig.")
        }
    }

    private func kindRow(_ id: String, _ icon: String, _ title: String, _ text: String) -> some View {
        Button {
            kind = id
            pre = id == "manual" ? 0 : defaults.0
            post = id == "manual" ? 0 : defaults.1
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(WebUI.accent)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WebUI.accentSoft))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.web(WebUI.fsHeadline, .semibold))
                    Text(text).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(WebUI.text3)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(WebUI.text2)
            TextField(kind == "series" ? "Søk etter serien, f.eks. Debatten" : "Søk etter tittel, f.eks. Dagsrevyen", text: $text)
                .textFieldStyle(.plain)
                .font(.web(WebUI.fsBody))
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Capsule().fill(WebUI.surface3))
        .overlay(Capsule().strokeBorder(WebUI.lineStrong, lineWidth: 1))
    }

    @ViewBuilder private var programStep: some View {
        searchField
        if let hits = search?.programs {
            if hits.isEmpty {
                Text("Fant ingen sendinger de neste 8 dagene.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
            }
            VStack(spacing: 4) {
                ForEach(hits.prefix(30)) { p in
                    Button { program = p } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(MacRecordingFormat.time(p.start)).font(.web(WebUI.fsBody, .semibold)).monospacedDigit()
                                Text(MacRelative.parse(p.start).map(MacRecordingFormat.dayLabel) ?? "").font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
                            }
                            .frame(width: 70, alignment: .leading)
                            Text(channelName(p.channelId)).font(.web(WebUI.fsSmall, .semibold)).frame(width: 60, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.title).font(.web(WebUI.fsBody, .semibold))
                                if let ep = p.episodeTitle { Text(ep).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2) }
                            }
                            Spacer()
                            if p.recording != nil { WebPill(text: "Tas opp", tone: WebUI.danger) }
                            if program?.id == p.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(WebUI.accent) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(program?.id == p.id ? WebUI.surface3 : .clear))
                        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(program?.id == p.id ? WebUI.accent : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .skjoldPlainButton()
                    .disabled(p.recording != nil)
                }
            }
        }
        if let program {
            MacQualityPicker(channelId: program.channelId, value: $quality, compress: $compress, compressMb: $compressMb, seconds: programSeconds(program))
            padPicker
        }
    }

    @ViewBuilder private var seriesStep: some View {
        searchField
        if let title {
            HStack {
                Image(systemName: "square.stack")
                Text(title).font(.web(WebUI.fsHeadline, .semibold))
                Spacer()
                Button("Bytt") { self.title = nil }.buttonStyle(.webGhost)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.surface2))
            label("Kanal")
            FlowChips(items: channelItems(for: title), selected: seriesChannel) { seriesChannel = $0 }
            Toggle(isOn: $newOnly) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bare nye episoder").font(.web(WebUI.fsControl, .semibold))
                    Text("Ikke reprise, og ikke en episode som allerede er tatt opp").font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
                }
            }
            .toggleStyle(.switch)
            .tint(WebUI.accent)
            HStack(spacing: 16) {
                Picker("Behold", selection: $keepCount) {
                    ForEach([0, 3, 5, 10, 20], id: \.self) { n in Text(n == 0 ? "alle" : "de siste \(n)").tag(n) }
                }
                .frame(width: 200)
                Picker("Slett etter", selection: $keepDays) {
                    ForEach([0, 7, 14, 30, 90], id: \.self) { n in Text(n == 0 ? "aldri" : "\(n) dager").tag(n) }
                }
                .frame(width: 220)
            }
            label("Tidsrom")
            FlowChips(items: windowItems, selected: window) { window = $0 }
            MacQualityPicker(channelId: seriesChannel == "*" ? nil : seriesChannel, value: $quality, compress: $compress, compressMb: $compressMb)
            padPicker
        } else if let titles = search?.titles {
            if titles.isEmpty {
                Text("Fant ingen titler de neste 8 dagene.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
            }
            VStack(spacing: 4) {
                ForEach(titles) { t in
                    Button {
                        title = t.title
                        seriesChannel = t.channelIds.count == 1 ? t.channelIds[0] : "*"
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "square.stack").frame(width: 34, height: 34)
                                .background(RoundedRectangle(cornerRadius: 10).fill(WebUI.surface3))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).font(.web(WebUI.fsBody, .semibold))
                                Text("\(t.count) \(t.count == 1 ? "sending" : "sendinger") · \(t.channelIds.map(channelName).joined(separator: ", "))")
                                    .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(WebUI.text3)
                        }
                        .padding(8)
                        .contentShape(Rectangle())
                    }
                    .skjoldPlainButton()
                }
            }
        }
    }

    /// Varigheten med buffer (for «Ventet størrelse … for 40 min»)
    private func programSeconds(_ p: MacGuideHit) -> Double? {
        guard let a = MacRelative.parse(p.start), let b = MacRelative.parse(p.end) else { return nil }
        return b.timeIntervalSince(a) + Double((pre + post) * 60)
    }

    private var manualSeconds: Double {
        let cal = Calendar.current
        var end = cal.date(bySettingHour: cal.component(.hour, from: manualEnd), minute: cal.component(.minute, from: manualEnd), second: 0, of: manualStart) ?? manualEnd
        if end <= manualStart { end = end.addingTimeInterval(86400) }
        return end.timeIntervalSince(manualStart)
    }

    @ViewBuilder private var manualStep: some View {
        Picker("Kanal", selection: $manualChannel) {
            ForEach(channels) { c in Text("\(c.number.map { "\($0) " } ?? "")\(c.name)").tag(c.id) }
        }
        HStack(spacing: 16) {
            DatePicker("Start", selection: $manualStart, displayedComponents: [.date, .hourAndMinute])
            DatePicker("Slutt", selection: $manualEnd, displayedComponents: [.hourAndMinute])
        }
        TextField("Navn (valgfritt), f.eks. Fotballkamp", text: $manualName)
            .textFieldStyle(.roundedBorder)
        label("Gjentakelse")
        Picker("Gjentakelse", selection: $repeatMode) {
            ForEach(["once", "daily", "weekdays", "weekly"], id: \.self) { r in Text(MacRecordingFormat.repeatLabel(r)).tag(r) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 420)
        MacQualityPicker(channelId: manualChannel.isEmpty ? nil : manualChannel, value: $quality, compress: $compress, compressMb: $compressMb, seconds: manualSeconds)
        padPicker
    }

    private var windowItems: [(String, String)] {
        Self.windows.map { w in
            if let from = w.2, let to = w.3 { return (w.0, "\(w.1) \(from)–\(to)") }
            return (w.0, w.1)
        }
    }

    /// «Alle kanaler», så kanalene tittelen går på, så de andre
    private func channelItems(for title: String) -> [(String, String)] {
        let onAir: [String] = search?.titles.first(where: { $0.title == title })?.channelIds ?? []
        let rest: [String] = channels.map(\.id).filter { !onAir.contains($0) }
        let ids: [String] = Array((onAir + rest).prefix(8))
        var out: [(String, String)] = [("*", "Alle kanaler")]
        for id in ids { out.append((id, channelName(id))) }
        return out
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.web(WebUI.fsControl, .semibold))
    }

    private var padPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Buffer")
            HStack(spacing: 16) {
                Picker("Før", selection: $pre) { ForEach(Array(Set([0, 1, 2, 3, 5, 10, 15, 30, pre])).sorted(), id: \.self) { Text("\($0) min").tag($0) } }
                    .frame(width: 160)
                Picker("Etter", selection: $post) { ForEach(Array(Set([0, 1, 2, 3, 5, 10, 15, 30, post])).sorted(), id: \.self) { Text("\($0) min").tag($0) } }
                    .frame(width: 170)
            }
        }
    }

    private func save() {
        busy = true
        error = nil
        let iso = ISO8601DateFormatter()
        var body = MacNewRecording(quality: quality, compress: compress, compressMbPerHour: compress == "custom" ? compressMb : nil, prePad: pre, postPad: post)
        switch kind {
        case "program":
            body.programId = program?.id
        case "series":
            let w = Self.windows.first { $0.0 == window }
            body.series = true
            body.title = title
            body.channelId = seriesChannel
            body.newOnly = newOnly
            body.keepCount = keepCount == 0 ? nil : keepCount
            body.keepDays = keepDays == 0 ? nil : keepDays
            body.timeFrom = w?.2
            body.timeTo = w?.3
        default:
            // Slutt på klokkeslettet etter start (over midnatt: neste dag)
            let cal = Calendar.current
            var end = cal.date(bySettingHour: cal.component(.hour, from: manualEnd), minute: cal.component(.minute, from: manualEnd), second: 0, of: manualStart) ?? manualEnd
            if end <= manualStart { end = end.addingTimeInterval(86400) }
            body.channelId = manualChannel
            body.start = iso.string(from: manualStart)
            body.end = iso.string(from: end)
            body.title = manualName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : manualName
            body.repeat = repeatMode
        }
        Task {
            do {
                let o = try await model.api.macCreateRecording(body)
                onSaved(o)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Kvalitet som kort med oppløsning og anslått størrelse per time (nil = standardkvaliteten), og under den
/// komprimeringen (Av / Liten / Middels / Egendefinert) med ventet størrelse («≈ 560 MB for 40 min»).
struct MacQualityPicker: View {
    @Environment(AppModel.self) private var model
    let channelId: String?
    @Binding var value: String?
    var compress: Binding<String?>? = nil
    var compressMb: Binding<Int?>? = nil
    /// Varigheten med buffer (for ventet størrelse); nil = per time
    var seconds: Double? = nil
    @State private var options: [MacQualityOption] = []
    @State private var standard = "best"
    @State private var compressOptions: MacCompressOptions?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Kvalitet").font(.web(WebUI.fsControl, .semibold))
                Text("Standard: \(MacRecordingFormat.quality(standard)) · ingen omkoding").font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
            }
            HStack(spacing: 8) {
                ForEach(["best", "1080p", "720p", "540p", "low"], id: \.self) { q in
                    let o = options.first { $0.id == q }
                    let on = (value ?? standard) == q
                    Button { value = q == standard ? nil : q } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(MacRecordingFormat.quality(q)).font(.web(WebUI.fsSmall, .semibold))
                            Text((o?.resolutionLabel ?? q).uppercased()).font(.webMono(WebUI.fsLabel)).foregroundStyle(WebUI.text3)
                            Text(o.map { "≈ \(MacRecordingFormat.bytes($0.estimatedBytesPerHour))/t" } ?? "…").font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(on ? WebUI.accent.opacity(0.1) : WebUI.surface2))
                        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(on ? WebUI.accent : WebUI.line, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .skjoldPlainButton()
                }
            }
            if let compress, let opts = compressOptions {
                compressSection(compress, opts)
                    .padding(.top, 8)
            }
        }
        .task(id: channelId ?? "") {
            if let r = try? await model.api.macRecordingQualities(channelId: channelId) {
                standard = r.0
                options = r.1
                compressOptions = r.2
            }
        }
    }

    private func codecHint(_ label: String?) -> String {
        guard let label, label != "Automatisk" else { return "H.265 når maskinvaren kan, ellers H.264" }
        return label
    }

    private func expectText(_ bph: Double, off: Bool) -> String {
        let size = MacRecordingFormat.bytes(seconds.map { bph * $0 / 3600 } ?? bph)
        let span = seconds.map { " for \(MacRecordingFormat.duration($0))" } ?? " per time"
        return off
            ? "Ventet størrelse: ≈ \(size)\(span)."
            : "Ventet størrelse etter komprimering: ≈ \(size)\(span). Komprimeres etter opptaket og reklamesøket, én om gangen."
    }

    @ViewBuilder private func compressSection(_ compress: Binding<String?>, _ opts: MacCompressOptions) -> some View {
        let mode = compress.wrappedValue ?? opts.default
        let customDefault = Int(opts.options.first { $0.id == "custom" }?.mbPerHour ?? 900)
        let mb = compressMb?.wrappedValue ?? customDefault
        let target: Double? = mode == "off" ? nil : mode == "custom" ? Double(mb) * 1e6 : MacRecordingFormat.compressBytesPerHour(mode)
        let variant = options.first { $0.id == (value ?? standard) }?.estimatedBytesPerHour
        let bph = [target, variant].compactMap { $0 }.min()
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Komprimer opptaket").font(.web(WebUI.fsControl, .semibold))
                Text("Standard: \(MacRecordingFormat.compressLabel(opts.default)) · \(codecHint(opts.codecLabel))")
                    .font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3)
            }
            HStack(spacing: 8) {
                    ForEach(["off", "small", "medium", "custom"], id: \.self) { c in
                        let on = mode == c
                        let per = opts.options.first { $0.id == c }?.bytesPerHour
                        Button {
                            compress.wrappedValue = c == opts.default && c != "custom" ? nil : c
                            if c == "custom", let compressMb, compressMb.wrappedValue == nil { compressMb.wrappedValue = mb }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(MacRecordingFormat.compressLabel(c)).font(.web(WebUI.fsSmall, .semibold))
                                Text(c == "off" ? "KOPI" : c == "custom" ? "MB PER TIME" : "HEVC/H.264").font(.webMono(WebUI.fsLabel)).foregroundStyle(WebUI.text3)
                                Text(c == "off" ? "Som sendt" : c == "custom" ? "≈ \(mb) MB/t" : per.map { "≈ \(MacRecordingFormat.bytes($0))/t" } ?? "…")
                                    .font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(on ? WebUI.accentSoft : WebUI.fill))
                            .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(on ? WebUI.accent : WebUI.line, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .skjoldPlainButton()
                    }
            }
            if mode == "custom", let compressMb {
                HStack(spacing: 8) {
                    Text("MB per time").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                    TextField("900", value: Binding(get: { compressMb.wrappedValue ?? mb }, set: { compressMb.wrappedValue = $0 }), format: .number)
                        .textFieldStyle(.plain)
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .frame(width: 110, height: 30)
                        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.surface3))
                        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(WebUI.lineStrong, lineWidth: 1))
                }
            }
            if let bph {
                Label(expectText(bph, off: mode == "off"), systemImage: "info.circle")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text)
            }
        }
    }
}

/// Valg som kapsler (kanal og tidsrom).
private struct FlowChips: View {
    let items: [(String, String)]
    let selected: String
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.0) { id, label in
                    WebChip(title: label, isActive: id == selected) { onSelect(id) }
                }
            }
        }
    }
}

// MARK: - Redigere en regel (ark)

struct MacRuleEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let rule: MacRecordingRule
    let onSaved: (MacRecordingsOverview) -> Void
    @State private var quality: String?
    @State private var compress: String?
    @State private var compressMb: Int?
    @State private var newOnly = true
    @State private var keepCount = 0
    @State private var keepDays = 0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: rule.kind == "manual" ? "clock" : "square.stack").foregroundStyle(WebUI.accent)
                Text(rule.title).font(.web(WebUI.fsHeading, .bold))
                Spacer()
                WebIconButton(systemImage: "xmark", label: "Lukk", size: 32, iconSize: 13) { dismiss() }
            }
            Text("\(rule.channelName ?? "") · endringene gjelder også det som er planlagt.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
            if rule.kind != "manual" {
                Toggle("Bare nye episoder", isOn: $newOnly).toggleStyle(.switch).tint(WebUI.accent)
                HStack(spacing: 16) {
                    Picker("Behold", selection: $keepCount) { ForEach([0, 3, 5, 10, 20], id: \.self) { n in Text(n == 0 ? "alle" : "de siste \(n)").tag(n) } }
                        .frame(width: 200)
                    Picker("Slett etter", selection: $keepDays) { ForEach([0, 7, 14, 30, 90], id: \.self) { n in Text(n == 0 ? "aldri" : "\(n) dager").tag(n) } }
                        .frame(width: 220)
                }
            }
            MacQualityPicker(channelId: rule.allChannels == true ? nil : rule.channelId, value: $quality, compress: $compress, compressMb: $compressMb)
            if let error { Label(error, systemImage: "info.circle").foregroundStyle(WebUI.danger).font(.web(WebUI.fsSmall)) }
            HStack {
                Spacer()
                Button("Avbryt") { dismiss() }.buttonStyle(.webGhost)
                Button("Lagre") { save() }.buttonStyle(.webPrimary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .background(WebUI.surfacePop)
        .onAppear {
            quality = rule.qualityOverride
            compress = rule.compressOverride
            compressMb = rule.compressMbPerHour.map { Int($0) }
            newOnly = rule.newOnly
            keepCount = rule.keepCount ?? 0
            keepDays = rule.keepDays ?? 0
        }
    }

    private func save() {
        var patch = MacRulePatch(quality: quality, compress: compress, compressMbPerHour: compress == "custom" ? compressMb : nil, full: true)
        if rule.kind != "manual" {
            patch.newOnly = newOnly
            patch.keepCount = keepCount == 0 ? nil : keepCount
            patch.keepDays = keepDays == 0 ? nil : keepDays
        }
        Task {
            do {
                onSaved(try await model.api.macPatchRule(rule.id, patch))
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - «Se fra start» (ark)

struct MacWatchFromStartSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let recording: MacRecording
    @State private var player: AVPlayer?
    @State private var error: String?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            if let player {
                VideoPlayer(player: player)
            } else if let error {
                Text(error).foregroundStyle(.white).padding()
            } else {
                ProgressView().tint(.white)
            }
            WebIconButton(systemImage: "xmark", label: "Lukk", size: 36, iconSize: 14) { dismiss() }
                .padding(12)
        }
        .frame(minWidth: 960, minHeight: 540)
        .task {
            // Bare én avspilling: en film eller episode i minispilleren stoppes (posisjonen lagres).
            MacPlayerHost.shared.close()
            do {
                guard let url = try await model.api.macWatchRecording(recording.id) else {
                    error = "Opptaket er ferdig – spill det fra biblioteket «Opptak»."
                    return
                }
                let p = AVPlayer(url: url)
                _ = await p.seek(to: .zero)
                p.play()
                player = p
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onDisappear { player?.pause() }
    }
}
#endif
