#if os(macOS)
import SwiftUI

// Opptak (DVR) for Direkte-TV på Mac, som på web (docs/DIREKTE-TV.md § Opptak): «Ta opp dette programmet» og
// «Ta opp serien» på kanalkortene, og siden «Opptak» med Planlagt / Tar opp nå / Ferdige. Ferdige opptak ligger i
// biblioteket «Opptak» og spilles som vanlige titler – med «Hopp over reklame».

struct MacRecording: Decodable, Identifiable, Sendable {
    struct Commercials: Decodable, Sendable { var status: String?; var count: Int? }
    var id: String
    var kind: String
    var channelId: String
    var channelName: String
    var logoUrl: String?
    var logoBackground: String?
    var title: String
    var episodeTitle: String?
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
}

struct MacRecordingRule: Decodable, Identifiable, Sendable {
    var id: String
    var channelId: String
    var channelName: String?
    var logoUrl: String?
    var logoBackground: String?
    var title: String
    var newOnly: Bool
    var keepCount: Int?
    var keepDays: Int?
    var upcoming: Int
    var recorded: Int
    var createdBy: String?
}

struct MacRecordingsOverview: Decodable, Sendable {
    struct Status: Decodable, Sendable {
        struct Disk: Decodable, Sendable { var free: Double; var total: Double; var used: Double }
        var folder: String
        var disk: Disk?
        var comskip: Bool
        var prePad: Int
        var postPad: Int
    }
    var status: Status
    var recordings: [MacRecording]
    var rules: [MacRecordingRule]
}

private struct MacNewRecording: Encodable {
    var programId: String
    var series: Bool?
    var newOnly: Bool?
}
private struct MacCreated: Decodable { var overview: MacRecordingsOverview }

extension APIClient {
    func macRecordings() async throws -> MacRecordingsOverview { try await get("/api/livetv/recordings") }

    /// Tar opp programmet (eller serien: alle sendinger med samme tittel på kanalen, `newOnly` = bare nye).
    func macRecord(programId: String, series: Bool = false, newOnly: Bool = true) async throws -> MacRecordingsOverview {
        let r: MacCreated = try await send("POST", "/api/livetv/recordings",
                                           body: MacNewRecording(programId: programId, series: series ? true : nil, newOnly: series ? newOnly : nil))
        return r.overview
    }

    func macCancelRecording(_ id: String) async throws -> MacRecordingsOverview {
        try await send("POST", "/api/livetv/recordings/\(APIClient.pathComponent(id))/cancel")
    }

    func macDeleteRecording(_ id: String) async throws -> MacRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/\(APIClient.pathComponent(id))")
    }

    func macDeleteRecordingRule(_ id: String) async throws -> MacRecordingsOverview {
        try await send("DELETE", "/api/livetv/recordings/rules/\(APIClient.pathComponent(id))")
    }
}

enum MacRecordingFormat {
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEE d. MMM"
        return f
    }()
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func when(_ start: String, _ end: String) -> String {
        guard let s = MacRelative.parse(start), let e = MacRelative.parse(end) else { return "" }
        return "\(day.string(from: s).capitalized) · \(clock.string(from: s))–\(clock.string(from: e))"
    }

    static func bytes(_ n: Double?) -> String {
        guard let n else { return "–" }
        return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .decimal)
    }
}

/// Siden «Opptak»: fanene Planlagt / Tar opp nå / Ferdige, seriene som tas opp og diskplassen.
struct MacRecordingsView: View {
    @Environment(AppModel.self) private var model
    @State private var data: MacRecordingsOverview?
    @State private var tab = "scheduled"
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach([("scheduled", "Planlagt"), ("recording", "Tar opp nå"), ("done", "Ferdige")], id: \.0) { id, label in
                    Button {
                        tab = id
                    } label: {
                        HStack(spacing: 6) {
                            if id == "recording", !(list("recording").isEmpty) { Circle().fill(Color.red).frame(width: 7, height: 7) }
                            Text(label)
                            if !list(id).isEmpty { Text("\(list(id).count)").opacity(0.7) }
                        }
                    }
                    .buttonStyle(WebButtonStyle(height: 32, pill: true, isOn: tab == id))
                }
                Spacer()
                if let disk = data?.status.disk {
                    Label("\(MacRecordingFormat.bytes(disk.free)) ledig · opptak \(MacRecordingFormat.bytes(disk.used))", systemImage: "internaldrive")
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.text2)
                }
            }
            if let failed = data?.recordings.first(where: { $0.status == "failed" && recent($0.finishedAt) }) {
                Label("Opptaket «\(failed.title)» feilet – \(failed.error ?? "ukjent feil")", systemImage: "exclamationmark.circle.fill")
                    .font(.web(WebUI.fsControl))
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(Color.red.opacity(0.18)))
            }
            if let error {
                WebErrorState(message: error) { Task { await load() } }
            } else if data == nil {
                WebLoader()
            } else if list(tab).isEmpty {
                WebEmptyState(systemImage: "record.circle", title: tab == "scheduled" ? "Ingen planlagte opptak" : tab == "recording" ? "Ingenting tas opp nå" : "Ingen ferdige opptak",
                              message: tab == "scheduled" ? "Høyreklikk på en kanal og velg «Ta opp dette programmet» eller «Ta opp serien»." : "Ferdige opptak havner her og i biblioteket «Opptak».")
            } else {
                VStack(spacing: 8) {
                    ForEach(list(tab)) { r in row(r) }
                }
            }
            if let rules = data?.rules, !rules.isEmpty {
                Text("Serier som tas opp").font(.web(WebUI.fsHeadline, .semibold)).padding(.top, 8)
                VStack(spacing: 8) {
                    ForEach(rules) { rule in ruleRow(rule) }
                }
            }
            if let s = data?.status {
                Text("Opptakene lagres i \(s.folder) og spilles fra biblioteket «Opptak». Buffer: \(s.prePad) min før og \(s.postPad) min etter. \(s.comskip ? "Reklame finnes med Comskip." : "Reklame finnes med svart bilde og stillhet.")")
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text3)
            }
        }
        .padding(.horizontal, WebUI.gutter)
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func recent(_ iso: String?) -> Bool {
        guard let iso, let d = MacRelative.parse(iso) else { return false }
        return Date().timeIntervalSince(d) < 7 * 86400
    }

    private func list(_ id: String) -> [MacRecording] {
        let all = data?.recordings ?? []
        switch id {
        case "scheduled": return all.filter { $0.status == "scheduled" }
        case "recording": return all.filter { $0.status == "recording" }
        default: return all.filter { ["done", "failed", "cancelled"].contains($0.status) }.sorted { $0.start > $1.start }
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

    private func row(_ r: MacRecording) -> some View {
        HStack(spacing: 14) {
            MacChannelLogo(channel: MacLiveChannel(id: r.channelId, number: nil, name: r.channelName, logoUrl: r.logoUrl, logoBackground: r.logoBackground, color: nil),
                           width: 56, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(r.title).font(.web(WebUI.fsBody, .semibold))
                    if let ep = r.episodeTitle { Text("· \(ep)").font(.web(WebUI.fsBody)).foregroundStyle(WebUI.text2) }
                    if r.status == "recording" {
                        Label("TAR OPP", systemImage: "record.circle.fill").font(.webMono(WebUI.fsSmall)).foregroundStyle(.red)
                    }
                }
                Text([r.channelName, MacRecordingFormat.when(r.start, r.end), details(r)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.web(WebUI.fsControl))
                    .foregroundStyle(WebUI.text2)
                if r.status == "failed" {
                    Text(r.error ?? "Opptaket feilet").font(.web(WebUI.fsControl)).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 0)
            if let itemId = r.itemId, r.status == "done" {
                Button { model.play(itemId, startPosition: nil) } label: { Label("Spill av", systemImage: "play.fill") }
                    .buttonStyle(WebButtonStyle(kind: .play, height: 32))
            }
            if canChange(r.createdBy), r.status == "scheduled" || r.status == "recording" {
                Button(r.status == "recording" ? "Stopp" : "Avbryt") { act { try await model.api.macCancelRecording(r.id) } }
                    .buttonStyle(WebButtonStyle(height: 32))
            } else if canChange(r.createdBy) {
                WebIconButton(systemImage: "trash", label: "Slett", size: 32, iconSize: 13) {
                    act { try await model.api.macDeleteRecording(r.id) }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(r.status == "failed" ? Color.red.opacity(0.5) : WebUI.line, lineWidth: 1))
    }

    private func details(_ r: MacRecording) -> String {
        guard r.status == "done" else { return "" }
        var parts = [MacRecordingFormat.bytes(r.size)]
        if r.commercials?.status == "done" {
            let n = r.commercials?.count ?? 0
            parts.append(n == 0 ? "ingen reklame funnet" : "\(n) reklamepause\(n == 1 ? "" : "r")")
        } else if r.commercials?.status == "pending" || r.commercials?.status == "running" {
            parts.append("leter etter reklame …")
        }
        return parts.joined(separator: " · ")
    }

    private func ruleRow(_ rule: MacRecordingRule) -> some View {
        HStack(spacing: 14) {
            MacChannelLogo(channel: MacLiveChannel(id: rule.channelId, number: nil, name: rule.channelName ?? "", logoUrl: rule.logoUrl, logoBackground: rule.logoBackground, color: nil),
                           width: 56, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(rule.title + (rule.newOnly ? " · bare nye" : "")).font(.web(WebUI.fsBody, .semibold))
                Text("\(rule.channelName ?? "") · \(rule.upcoming) planlagt · \(rule.recorded) tatt opp\(rule.keepCount.map { " · behold de siste \($0)" } ?? "")\(rule.keepDays.map { " · slett etter \($0) dager" } ?? "")")
                    .font(.web(WebUI.fsControl))
                    .foregroundStyle(WebUI.text2)
            }
            Spacer(minLength: 0)
            if canChange(rule.createdBy) {
                WebIconButton(systemImage: "trash", label: "Slutt å ta opp serien", size: 32, iconSize: 13) {
                    act { try await model.api.macDeleteRecordingRule(rule.id) }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
    }
}
#endif
