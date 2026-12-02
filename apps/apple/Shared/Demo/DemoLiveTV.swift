import Foundation
import CoreGraphics
import CoreText
import ImageIO

// Direkte-TV i demoen («Prøv uten server» og skjermbildene fra simulatoren): seks oppdiktede kanaler med tegnede logoer
// (ingen ekte kanallogoer), et tablå som går i ring gjennom døgnet, opptak og serier. Avspillingen peker på de samme
// åpne Blender-filmene som resten av demoen (AVPlayer går ikke gjennom URLProtocol).
// Kalles under DemoServer-låsen.

final class DemoLiveTV: @unchecked Sendable {
    struct Show {
        let title: String
        let minutes: Int
        var episode: String? = nil
        var overview: String
        var kind: Kind = .series
        var live = false
        enum Kind { case series, news, sports, movie, kids }
    }

    struct Channel {
        let index: Int
        let id: String
        let skjoldId: String
        let name: String
        let color: String
        let logoBackground: String
        /// Logoen tegnes i kanalfargen på lys brikke, ellers hvit.
        let lightChip: Bool
        let geoLabel: String?
        let kids: Bool
        let shows: [Show]
        let video: String
    }

    private static let videos = [
        "https://download.blender.org/demo/movies/ToS/tears_of_steel_720p.mov",
        "https://archive.org/download/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4",
        "https://archive.org/download/Sintel/sintel-2048-surround.mp4",
        "https://download.blender.org/ED/elephantsdream-720-h264-st-aac.mov",
    ]

    static let channels: [Channel] = [
        Channel(index: 0, id: "demokanal0000000000000000000001", skjoldId: "demo-skjold1", name: "Skjold 1", color: "#B8852A",
                logoBackground: "#F2F2EE", lightChip: true, geoLabel: nil, kids: false, shows: [
                    Show(title: "Morgenkaffe", minutes: 90, overview: "Rolig morgen med gjester, vær og musikk."),
                    Show(title: "Været", minutes: 10, overview: "Været for hele landet.", kind: .news),
                    Show(title: "Fjellstuen", minutes: 45, episode: "Snøstorm", overview: "Vertskapet på fjellstuen får uventet besøk når stormen stenger veien.", kind: .series),
                    Show(title: "Kokkekamp", minutes: 60, episode: "Semifinale", overview: "Fire amatørkokker lager tre retter av sesongens råvarer.", kind: .series),
                    Show(title: "Kveldsnytt", minutes: 30, overview: "Dagens viktigste nyheter.", kind: .news, live: true),
                    Show(title: "Hytteliv", minutes: 45, episode: "Vedfyring", overview: "Små og store prosjekter på hytta.", kind: .series),
                    Show(title: "Nattkino: Stille vann", minutes: 110, overview: "Et mysterium ved en fjellsjø en sen høstnatt.", kind: .movie),
                ], video: videos[0]),
        Channel(index: 1, id: "demokanal0000000000000000000002", skjoldId: "demo-fjord", name: "Fjord", color: "#1F6F8B",
                logoBackground: "#1F6F8B", lightChip: false, geoLabel: "bare i Norge", kids: false, shows: [
                    Show(title: "Kystlinjen", minutes: 50, episode: "Lofoten", overview: "En reise langs kysten, fra fyr til fyr."),
                    Show(title: "Båtliv", minutes: 40, overview: "Alt om sommerens båtturer."),
                    Show(title: "Havets folk", minutes: 55, episode: "Fiskerne", overview: "Dokumentar om livet på havet."),
                    Show(title: "Fyrvokteren", minutes: 45, episode: "Episode 6", overview: "Drama om en fyrvokter og en hemmelighet."),
                ], video: videos[1]),
        Channel(index: 2, id: "demokanal0000000000000000000003", skjoldId: "demo-nordlys", name: "Nordlys Nyheter", color: "#3B3F9E",
                logoBackground: "#F2F2EE", lightChip: true, geoLabel: nil, kids: false, shows: [
                    Show(title: "Nyhetene", minutes: 30, overview: "Siste nytt fra inn- og utland.", kind: .news, live: true),
                    Show(title: "Debatten", minutes: 60, overview: "Ukens store spørsmål.", kind: .news, live: true),
                    Show(title: "Verden i dag", minutes: 30, overview: "Utenriksmagasin.", kind: .news),
                    Show(title: "Økonomi", minutes: 30, overview: "Børs, renter og arbeidsliv.", kind: .news),
                ], video: videos[2]),
        Channel(index: 3, id: "demokanal0000000000000000000004", skjoldId: "demo-arena", name: "Arena Sport", color: "#C0392B",
                logoBackground: "#C0392B", lightChip: false, geoLabel: nil, kids: false, shows: [
                    Show(title: "Fotball: Seriekamp", minutes: 120, overview: "Direkte fra serierunden.", kind: .sports, live: true),
                    Show(title: "Sportsstudio", minutes: 30, overview: "Analyse og høydepunkter.", kind: .sports),
                    Show(title: "Skiskyting: Sprint", minutes: 90, overview: "Verdenscupen direkte.", kind: .sports, live: true),
                    Show(title: "Målshow", minutes: 60, overview: "Alle målene fra runden.", kind: .sports),
                ], video: videos[3]),
        Channel(index: 4, id: "demokanal0000000000000000000005", skjoldId: "demo-kino", name: "Kino Klassisk", color: "#6C3483",
                logoBackground: "#141414", lightChip: false, geoLabel: nil, kids: false, shows: [
                    Show(title: "Den lange vinteren", minutes: 110, overview: "En familie holder ut gjennom en vinter langt mot nord.", kind: .movie),
                    Show(title: "Sommer ved fjorden", minutes: 95, overview: "Lett komedie om en sommer som går helt galt.", kind: .movie),
                    Show(title: "Byen sover aldri", minutes: 105, overview: "Krim i storbyen.", kind: .movie),
                ], video: videos[2]),
        Channel(index: 5, id: "demokanal0000000000000000000006", skjoldId: "demo-barn", name: "Barnekanalen", color: "#E67E22",
                logoBackground: "#F2F2EE", lightChip: true, geoLabel: nil, kids: true, shows: [
                    Show(title: "Bamse og venner", minutes: 15, overview: "Bamse lærer å sykle.", kind: .kids),
                    Show(title: "Tegnefilmtimen", minutes: 30, overview: "Korte tegnefilmer.", kind: .kids),
                    Show(title: "Lekeland", minutes: 25, overview: "Lek og moro i parken.", kind: .kids),
                    Show(title: "Superhelten Siv", minutes: 20, overview: "Siv redder dagen – igjen.", kind: .kids),
                ], video: videos[1]),
    ]

    private struct Program {
        let id: String
        let channel: Channel
        let show: Show
        let start: Date
        let end: Date
    }

    private var recordings: [[String: Any]] = []
    private var rules: [[String: Any]] = []
    private var seeded = false

    func reset() {
        recordings = []
        rules = []
        seeded = false
    }

    // MARK: Tablå

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        if let ms = Double(text), ms > 1_000_000_000_000 { return Date(timeIntervalSince1970: ms / 1000) }
        return iso.date(from: text) ?? isoPlain.date(from: text)
    }

    /// Programmene på kanalen mellom `from` og `to`. Tablået starter i går kl. 00 og går i ring.
    private func schedule(_ channel: Channel, from: Date, to: Date) -> [Program] {
        let origin = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-86_400)
        var t = origin
        var i = 0
        var result: [Program] = []
        while t < to {
            let show = channel.shows[i % channel.shows.count]
            let end = t.addingTimeInterval(Double(show.minutes) * 60)
            if end > from {
                result.append(Program(id: "demo-p-\(channel.index)-\(Int(t.timeIntervalSince1970))", channel: channel, show: show,
                                      start: t, end: end))
            }
            t = end
            i += 1
        }
        return result
    }

    private func program(id: String) -> Program? {
        let parts = id.split(separator: "-")
        guard parts.count == 4, let index = Int(parts[2]), let start = Double(parts[3]),
              let channel = Self.channels.first(where: { $0.index == index }) else { return nil }
        let at = Date(timeIntervalSince1970: start)
        return schedule(channel, from: at, to: at.addingTimeInterval(1)).first { $0.id == id }
    }

    private func recordingMark(_ p: Program) -> Any {
        if rules.contains(where: { ($0["channelId"] as? String) == p.channel.skjoldId && ($0["title"] as? String) == p.show.title }) {
            return "series"
        }
        if recordings.contains(where: { ($0["programId"] as? String) == p.id && ["scheduled", "recording"].contains($0["status"] as? String ?? "") }) {
            return "program"
        }
        return NSNull()
    }

    private func json(_ p: Program) -> [String: Any] {
        let show = p.show
        return [
            "id": p.id, "channelId": p.channel.id, "title": show.title,
            "episodeTitle": show.episode.map { $0 as Any } ?? NSNull(),
            "overview": show.overview,
            "start": Self.iso.string(from: p.start), "end": Self.iso.string(from: p.end),
            "genres": [String](),
            "isNews": show.kind == .news, "isKids": show.kind == .kids, "isSports": show.kind == .sports,
            "isMovie": show.kind == .movie, "isSeries": show.kind == .series, "isLive": show.live,
            "isRepeat": false, "isPremiere": false, "placeholder": false,
            "seasonNumber": NSNull(), "episodeNumber": NSNull(), "officialRating": NSNull(), "imageUrl": NSNull(),
            "recording": recordingMark(p),
        ]
    }

    private func json(_ c: Channel, withNow: Bool) -> [String: Any] {
        var object: [String: Any] = [
            "id": c.id, "number": c.index + 1, "name": c.name,
            "logoUrl": "/api/images/livetv/\(c.skjoldId)?v=2", "logoBackground": c.logoBackground, "color": c.color,
            "skjoldId": c.skjoldId, "presetId": NSNull(), "geo": c.geoLabel == nil ? NSNull() as Any : "NO" as Any,
            "geoLabel": c.geoLabel.map { $0 as Any } ?? NSNull(), "kids": c.kids,
        ]
        if withNow {
            let now = Date()
            let list = schedule(c, from: now, to: now.addingTimeInterval(4 * 3600))
            object["now"] = list.first.map { json($0) as Any } ?? NSNull()
            object["next"] = list.dropFirst().first.map { json($0) as Any } ?? NSNull()
        }
        return object
    }

    // MARK: Opptak

    private func recordingJSON(_ p: Program, status: String, ruleId: String? = nil, size: Double? = nil) -> [String: Any] {
        [
            "id": "demo-opptak-\(p.id)", "ruleId": ruleId.map { $0 as Any } ?? NSNull(),
            "kind": ruleId == nil ? "program" : "series",
            "channelId": p.channel.skjoldId, "channelName": p.channel.name,
            "logoUrl": "/api/images/livetv/\(p.channel.skjoldId)?v=2", "logoBackground": p.channel.logoBackground, "color": NSNull(),
            "programId": p.id, "title": p.show.title, "episodeTitle": p.show.episode.map { $0 as Any } ?? NSNull(),
            "overview": p.show.overview, "imageUrl": NSNull(), "isRepeat": false,
            "start": Self.iso.string(from: p.start), "end": Self.iso.string(from: p.end), "prePad": 1, "postPad": 5,
            "recordFrom": Self.iso.string(from: p.start.addingTimeInterval(-60)),
            "recordTo": Self.iso.string(from: p.end.addingTimeInterval(300)),
            "status": status, "error": NSNull(), "fileName": NSNull(), "size": size.map { $0 as Any } ?? NSNull(), "restarts": 0,
            "commercials": ["status": NSNull(), "tool": NSNull(), "count": 0, "breaks": [Any]()],
            "itemId": NSNull(), "createdBy": "demo-bruker", "startedAt": NSNull(), "finishedAt": NSNull(),
        ]
    }

    /// Eksempelopptakene: et ferdig, ett som tas opp nå, to planlagte og en serie.
    private func seedIfNeeded() {
        guard !seeded else { return }
        seeded = true
        let now = Date()
        let c = Self.channels
        if let done = schedule(c[4], from: now.addingTimeInterval(-86_400), to: now).first {
            recordings.append(recordingJSON(done, status: "done", size: 2_400_000_000))
        }
        if let live = schedule(c[3], from: now, to: now.addingTimeInterval(1)).first {
            recordings.append(recordingJSON(live, status: "recording", size: 640_000_000))
        }
        for p in schedule(c[0], from: now, to: now.addingTimeInterval(86_400)).dropFirst() where p.show.title == "Kveldsnytt" {
            recordings.append(recordingJSON(p, status: "scheduled"))
            break
        }
        let ruleId = "demo-serie-fjellstuen"
        rules.append([
            "id": ruleId, "kind": "series", "channelId": c[0].skjoldId, "channelName": c[0].name,
            "logoUrl": "/api/images/livetv/\(c[0].skjoldId)?v=2", "logoBackground": c[0].logoBackground,
            "title": "Fjellstuen", "newOnly": true, "prePad": 1, "postPad": 5, "keepCount": 5, "keepDays": NSNull(),
            "enabled": true, "upcoming": 2, "recorded": 3, "createdBy": "demo-bruker",
        ])
        for p in schedule(c[0], from: now, to: now.addingTimeInterval(86_400)) where p.show.title == "Fjellstuen" && p.start > now {
            recordings.append(recordingJSON(p, status: "scheduled", ruleId: ruleId))
            break
        }
    }

    private func overview() -> [String: Any] {
        let active = recordings.filter { ($0["status"] as? String) != "cancelled" || $0["size"] is Double }
        return [
            "status": [
                "folder": "/media/opptak", "disk": ["free": 412_000_000_000.0, "total": 1_000_000_000_000.0, "used": 3_040_000_000.0],
                "comskip": true, "commercials": "auto", "prePad": 1, "postPad": 5,
                "recordingNow": active.filter { ($0["status"] as? String) == "recording" }.count,
                "scheduled": active.filter { ($0["status"] as? String) == "scheduled" }.count, "failedRecently": 0,
            ],
            "recordings": active,
            "rules": rules,
        ]
    }

    // MARK: Ruting

    /// `/api/livetv/…` (ruten uten «livetv»).
    func respond(method: String, route: [String], query: [String: String], body: [String: Any]) -> DemoResponse {
        seedIfNeeded()
        switch (method, route.first ?? "", route.count) {
        case ("GET", "channels", 1):
            return .json(Self.channels.map { json($0, withNow: true) })
        case ("POST", "channels", 3) where route[2] == "playback":
            guard let channel = Self.channels.first(where: { $0.id == route[1] }) else { return .notFound }
            return .json([
                "sessionId": NSNull(), "channelId": channel.id, "live": true, "method": "direct", "url": channel.video,
                "isHls": true, "quality": "original", "transcodeReasons": [String](),
                "directPlay": ["url": channel.video, "codecs": ["avc1.64001f", "mp4a.40.2"], "variants": 1,
                               "resolution": "1280x720", "encryption": NSNull()],
            ])
        case ("GET", "guide", 1):
            let from = Self.parse(query["from"]) ?? Date().addingTimeInterval(-3600)
            let to = Self.parse(query["to"]) ?? Date().addingTimeInterval(6 * 3600)
            let programs = Self.channels.flatMap { schedule($0, from: from, to: to) }.map { json($0) }
            return .json([
                "from": Self.iso.string(from: from), "to": Self.iso.string(from: to),
                "channels": Self.channels.map { json($0, withNow: false) }, "programs": programs,
            ])
        case ("GET", "programs", 2):
            guard let p = program(id: route[1]) else { return .notFound }
            var object = json(p)
            object["channel"] = json(p.channel, withNow: false)
            return .json(object)
        case ("GET", "recordings", 1):
            return .json(overview())
        case ("POST", "recordings", 1):
            return create(body)
        case ("POST", "recordings", 3) where route[2] == "cancel":
            if let i = recordings.firstIndex(where: { ($0["id"] as? String) == route[1] }) {
                recordings[i]["status"] = "cancelled"
            }
            return .json(overview())
        case ("DELETE", "recordings", 3) where route[1] == "rules":
            let id = route[2]
            rules.removeAll { ($0["id"] as? String) == id }
            recordings.removeAll { ($0["ruleId"] as? String) == id && ($0["status"] as? String) == "scheduled" }
            return .json(overview())
        case ("DELETE", "recordings", 2):
            recordings.removeAll { ($0["id"] as? String) == route[1] }
            return .json(overview())
        default:
            return .unavailable
        }
    }

    private func create(_ body: [String: Any]) -> DemoResponse {
        guard let id = body["programId"] as? String, let p = program(id: id) else {
            return .json(["error": "Fant ikke programmet."], status: 400)
        }
        guard p.end > Date() else { return .json(["error": "Programmet er over."], status: 400) }
        if body["series"] as? Bool == true {
            if rules.contains(where: { ($0["channelId"] as? String) == p.channel.skjoldId && ($0["title"] as? String) == p.show.title }) {
                return .json(["error": "«\(p.show.title)» tas allerede opp på denne kanalen."], status: 409)
            }
            let ruleId = "demo-serie-\(p.id)"
            let rule: [String: Any] = [
                "id": ruleId, "kind": "series", "channelId": p.channel.skjoldId, "channelName": p.channel.name,
                "logoUrl": "/api/images/livetv/\(p.channel.skjoldId)?v=2", "logoBackground": p.channel.logoBackground,
                "title": p.show.title, "newOnly": body["newOnly"] as? Bool ?? true, "prePad": 1, "postPad": 5,
                "keepCount": body["keepCount"] ?? NSNull(), "keepDays": body["keepDays"] ?? NSNull(),
                "enabled": true, "upcoming": 1, "recorded": 0, "createdBy": "demo-bruker",
            ]
            rules.append(rule)
            recordings.append(recordingJSON(p, status: p.start <= Date() ? "recording" : "scheduled", ruleId: ruleId))
            return .json(["rule": rule, "overview": overview()])
        }
        if recordings.contains(where: { ($0["programId"] as? String) == id && ($0["status"] as? String) != "cancelled" }) {
            return .json(["error": "Programmet tas allerede opp."], status: 409)
        }
        let recording = recordingJSON(p, status: p.start <= Date() ? "recording" : "scheduled")
        recordings.append(recording)
        return .json(["recording": recording, "overview": overview()])
    }

    // MARK: Logoer (tegnet i koden)

    private static let logoCache = NSCache<NSString, NSData>()

    /// `/api/images/livetv/<skjoldId>`: kanalnavnet i Sora (to linjer for navn med flere ord) og en kort stripe under,
    /// gjennomsiktig PNG i brikkens format (1,6 : 1). Oppdiktet – ingen ekte kanallogoer.
    static func logo(_ skjoldId: String) -> Data? {
        if let hit = logoCache.object(forKey: skjoldId as NSString) { return hit as Data }
        guard let channel = channels.first(where: { $0.skjoldId == skjoldId }) else { return nil }
        let size = CGSize(width: 640, height: 400)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.clear(CGRect(origin: .zero, size: size))
        let ink = channel.lightChip ? rgb(channel.color) : CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let accent = channel.lightChip ? CGColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1) : rgb("#F0C46A")

        let words = channel.name.uppercased().split(separator: " ").map(String.init)
        let lines = words.count > 1 ? [words[0], words.dropFirst().joined(separator: " ")] : words
        var fontSize: CGFloat = 190
        func built(_ size: CGFloat) -> [CTLine] { lines.map { makeLine($0, size: size, color: ink) } }
        var made = built(fontSize)
        while fontSize > 30, made.map(lineWidth).max() ?? 0 > size.width - 60 || CGFloat(lines.count) * fontSize * 0.95 > 270 {
            fontSize -= 6
            made = built(fontSize)
        }
        let lineHeight = fontSize * 0.95
        let stripe: CGFloat = 18
        let content = lineHeight * CGFloat(made.count) + 26 + stripe
        // CoreGraphics teller fra bunnen: første grunnlinje øverst i blokken, stripen nederst
        var y = (size.height + content) / 2 - fontSize * 0.74
        for line in made {
            ctx.textPosition = CGPoint(x: (size.width - lineWidth(line)) / 2, y: y)
            CTLineDraw(line, ctx)
            y -= lineHeight
        }
        // Stripen under navnet (ulik bredde per kanal)
        let w = 120 + CGFloat(channel.index % 3) * 50
        let stripeY = (size.height - content) / 2
        ctx.setFillColor(accent)
        ctx.addPath(CGPath(roundedRect: CGRect(x: (size.width - w) / 2, y: stripeY, width: w, height: stripe),
                           cornerWidth: stripe / 2, cornerHeight: stripe / 2, transform: nil))
        ctx.fillPath()

        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        logoCache.setObject(data, forKey: skjoldId as NSString)
        return data as Data
    }

    private static func rgb(_ hex: String) -> CGColor {
        let value = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0xFFFFFF
        return CGColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private static func makeLine(_ text: String, size: CGFloat, color: CGColor) -> CTLine {
        let font = CTFontCreateWithName("Sora-SemiBold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): NSNumber(value: 2.0),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
    }

    private static func lineWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}
