import SwiftUI

// «Medieinfo» i «…»-menyen på detaljsiden (iPhone, iPad, Mac og Apple TV), docs/API.md «Medieinfo»:
// filen med full sti, sammendraget («Media»), delen/filen, videospor, alle lydspor og alle undertekster – én gruppe per
// fil når elementet har flere utgaver. Serier og sesonger viser episodene med lenke til hver episodes medieinfo.
// «Slett filer» (administrator, «Tillat sletting av media» på) spør alltid først og bruker
// DELETE /api/admin/items/:id/media.

// MARK: - Modeller (GET /api/items/:id/mediainfo; ukjente felt er null)

struct MediaInfoVideo: Decodable, Hashable, Sendable {
    var index: Int?
    var displayTitle: String
    var codec: String?
    var title: String?
    var bitrate: Int?
    var bitDepth: Int?
    var chromaLocation: String?
    var chromaSubsampling: String?
    var codedWidth: Int?
    var codedHeight: Int?
    var colorPrimaries: String?
    var colorRange: String?
    var colorSpace: String?
    var colorTransfer: String?
    var frameRate: Double?
    var width: Int?
    var height: Int?
    var level: String?
    var profile: String?
    var refFrames: Int?
    var scanType: String?
    var hdr: String?
    var pixelFormat: String?
    var aspectRatio: String?
}

struct MediaInfoAudio: Decodable, Hashable, Sendable {
    var index: Int?
    var displayTitle: String
    var codec: String?
    var title: String?
    var channels: Int?
    var channelLayout: String?
    var bitrate: Int?
    var bitDepth: Int?
    var language: String?
    var languageCode: String?
    var profile: String?
    var sampleRate: Int?
    var `default`: Bool?
    var forced: Bool?
}

struct MediaInfoSubtitle: Decodable, Hashable, Sendable {
    var index: Int?
    var displayTitle: String
    var codec: String?
    var format: String?
    var title: String?
    var language: String?
    var languageCode: String?
    var hearingImpaired: Bool?
    var forced: Bool?
    var `default`: Bool?
    var external: Bool?
    var textBased: Bool?
    var source: String?
    var provider: String?
    var path: String?
}

struct MediaInfoFile: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String?
    var edition: String?
    var path: String
    var fileName: String
    var size: Int64?
    var container: String?
    var duration: Double?
    var bitrate: Int?
    var width: Int?
    var height: Int?
    var aspectRatio: Double?
    var videoResolution: String?
    var videoFrameRate: String?
    var videoCodec: String?
    var videoProfile: String?
    var audioCodec: String?
    var audioChannels: String?
    var audioProfile: String?
    var video: [MediaInfoVideo]
    var audio: [MediaInfoAudio]
    var subtitles: [MediaInfoSubtitle]
}

struct MediaInfoEpisode: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var seasonNumber: Int?
    var episodeNumber: Int?
    var fileCount: Int?
    var size: Int64?
    var videoResolution: String?
}

struct MediaInfo: Decodable, Hashable, Sendable {
    var id: String
    var type: String
    var title: String
    var showTitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var files: [MediaInfoFile]
    var episodes: [MediaInfoEpisode]?
    var canDelete: Bool?
}

extension APIClient {
    /// «Medieinfo»: filer, spor og undertekster (filmer/episoder) eller episodelisten (serier/sesonger).
    func mediaInfo(_ id: String) async throws -> MediaInfo {
        try await get("/api/items/\(APIClient.pathComponent(id))/mediainfo")
    }

    /// «Slett filer» (administrator, krever «Tillat sletting av media»): alle filene til elementet.
    func deleteItemMedia(_ id: String) async throws {
        try await perform("DELETE", "/api/admin/items/\(APIClient.pathComponent(id))/media")
    }
}

// MARK: - Formatering

/// Delt med Medieinfo-dialogen på Mac (Mac/MacEditDialogs.swift).
enum MediaInfoFormat {
    static func number(_ value: Double, digits: Int = 0) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.numberStyle = .decimal
        f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// «9,8 Mbit/s» / «640 kbit/s»
    static func bitrate(_ bps: Int?) -> String? {
        guard let bps, bps > 0 else { return nil }
        return bps >= 1_000_000 ? "\(number(Double(bps) / 1_000_000, digits: 1)) Mbit/s" : "\(number((Double(bps) / 1000).rounded())) kbit/s"
    }

    /// «2,1 GB (2 147 483 648 byte)»
    static func size(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return "\(Format.bytes(bytes)) (\(number(Double(bytes))) byte)"
    }

    /// «1:44:13»
    static func clock(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let s = Int(seconds.rounded())
        let h = s / 3600, m = (s % 3600) / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    static func yesNo(_ value: Bool?) -> String { value == true ? "Ja" : "Nei" }

    static func int(_ value: Int?) -> String? { value.map { String($0) } }

    static func upper(_ value: String?) -> String? { value.map { $0.uppercased() } }

    static func source(_ value: String?) -> String? {
        switch value {
        case "embedded": "Innebygd i filen"
        case "external": "Egen fil"
        case "downloaded": "Lastet ned"
        case "uploaded": "Lastet opp"
        default: value
        }
    }

    static func scan(_ value: String?) -> String? {
        switch value {
        case "progressive": "Progressiv"
        case "interlaced": "Linjeflettet"
        default: nil
        }
    }

    static func episodeCode(_ season: Int?, _ episode: Int?) -> String {
        Format.episodeCode(season: season, episode: episode) ?? episode.map { "E\($0)" } ?? ""
    }

    /// Visningsnavnet, med tittelen bak når den sier noe mer.
    static func withTitle(_ display: String, _ title: String?) -> String {
        guard let title, !title.isEmpty, !display.localizedCaseInsensitiveContains(title) else { return display }
        return "\(display) – \(title)"
    }
}

private typealias MIF = MediaInfoFormat

struct InfoRowData: Identifiable {
    let label: String
    let value: String?
    var mono = true
    var id: String { label }
}

func videoRows(_ v: MediaInfoVideo) -> [InfoRowData] {
    return [
        .init(label: "Kodek", value: MIF.upper(v.codec)),
        .init(label: "Visningsnavn", value: v.displayTitle, mono: false),
        .init(label: "Bitrate", value: MIF.bitrate(v.bitrate)),
        .init(label: "Bitdybde", value: v.bitDepth.map { "\($0) bit" }),
        .init(label: "Chroma-plassering", value: v.chromaLocation),
        .init(label: "Chroma-subsampling", value: v.chromaSubsampling),
        .init(label: "Kodet høyde", value: MIF.int(v.codedHeight)),
        .init(label: "Kodet bredde", value: MIF.int(v.codedWidth)),
        .init(label: "Fargeprimærer", value: v.colorPrimaries),
        .init(label: "Fargeområde", value: v.colorRange),
        .init(label: "Fargerom", value: v.colorSpace),
        .init(label: "Fargeoverføring", value: v.colorTransfer),
        .init(label: "Bildefrekvens", value: v.frameRate.map { "\(MIF.number($0, digits: 3)) fps" }),
        .init(label: "Høyde", value: MIF.int(v.height)),
        .init(label: "Bredde", value: MIF.int(v.width)),
        .init(label: "Bildeforhold", value: v.aspectRatio),
        .init(label: "Nivå", value: v.level),
        .init(label: "Profil", value: v.profile),
        .init(label: "Referansebilder", value: MIF.int(v.refFrames)),
        .init(label: "Skanning", value: MIF.scan(v.scanType), mono: false),
        .init(label: "HDR-type", value: v.hdr, mono: false),
        .init(label: "Pikselformat", value: v.pixelFormat),
        .init(label: "Tittel", value: v.title, mono: false),
        .init(label: "Strømindeks", value: MIF.int(v.index)),
    ]
}

func audioRows(_ a: MediaInfoAudio) -> [InfoRowData] {
    return [
        .init(label: "Kodek", value: MIF.upper(a.codec)),
        .init(label: "Kanaler", value: MIF.int(a.channels)),
        .init(label: "Kanaloppsett", value: a.channelLayout),
        .init(label: "Bitrate", value: MIF.bitrate(a.bitrate)),
        .init(label: "Bitdybde", value: a.bitDepth.map { "\($0) bit" }),
        .init(label: "Språk", value: a.language, mono: false),
        .init(label: "Språkkode", value: a.languageCode),
        .init(label: "Profil", value: a.profile),
        .init(label: "Samplingsfrekvens", value: a.sampleRate.map { "\(MIF.number(Double($0))) Hz" }),
        .init(label: "Tittel", value: a.title, mono: false),
        .init(label: "Visningsnavn", value: a.displayTitle, mono: false),
        .init(label: "Standard", value: MIF.yesNo(a.default), mono: false),
        .init(label: "Tvunget", value: MIF.yesNo(a.forced), mono: false),
        .init(label: "Strømindeks", value: MIF.int(a.index)),
    ]
}

func subtitleRows(_ s: MediaInfoSubtitle) -> [InfoRowData] {
    return [
        .init(label: "Format", value: MIF.upper(s.format)),
        .init(label: "Kodek", value: s.codec),
        .init(label: "Språk", value: s.language, mono: false),
        .init(label: "Språkkode", value: s.languageCode),
        .init(label: "Hørselshemmede (SDH)", value: MIF.yesNo(s.hearingImpaired), mono: false),
        .init(label: "Tvunget", value: MIF.yesNo(s.forced), mono: false),
        .init(label: "Standard", value: MIF.yesNo(s.default), mono: false),
        .init(label: "Plassering", value: s.external == true ? "Ekstern fil" : "Innebygd", mono: false),
        .init(label: "Kilde", value: MIF.source(s.source), mono: false),
        .init(label: "Leverandør", value: s.provider, mono: false),
        .init(label: "Tekstbasert", value: MIF.yesNo(s.textBased), mono: false),
        .init(label: "Tittel", value: s.title, mono: false),
        .init(label: "Sti", value: s.path),
        .init(label: "Visningsnavn", value: s.displayTitle, mono: false),
        .init(label: "Strømindeks", value: MIF.int(s.index)),
    ]
}

// MARK: - Rader

private enum MediaInfoMetrics {
    #if os(tvOS)
    static let mono: CGFloat = 24
    #else
    static let mono: CGFloat = 14
    #endif
}

/// Etikett til venstre, verdi til høyre (tekniske verdier i IBM Plex Mono). Tomme verdier (ukjent) hoppes over.
private struct InfoRows: View {
    let rows: [InfoRowData]

    var body: some View {
        ForEach(rows.filter { !($0.value ?? "").isEmpty }) { row in
            LabeledContent {
                Text(row.value ?? "")
                    .font(row.mono ? Font.plexMono(MediaInfoMetrics.mono) : Font.body)
                    .multilineTextAlignment(.trailing)
                    .selectableText()
            } label: {
                Text(row.label)
            }
        }
    }
}

private extension View {
    /// Merkbar tekst der det finnes (ikke på Apple TV).
    @ViewBuilder
    func selectableText() -> some View {
        #if os(tvOS)
        self
        #else
        self.textSelection(.enabled)
        #endif
    }
}

/// Ett spor: sammenfoldbart på iPhone, iPad og Mac; på Apple TV vises radene rett under overskriften.
private struct TrackGroup: View {
    let kind: String
    let title: String
    var tags: [String] = []
    let rows: [InfoRowData]
    var expanded = false
    @State private var open: Bool

    init(kind: String, title: String, tags: [String] = [], rows: [InfoRowData], expanded: Bool = false) {
        self.kind = kind
        self.title = title
        self.tags = tags
        self.rows = rows
        self.expanded = expanded
        _open = State(initialValue: expanded)
    }

    var body: some View {
        #if os(tvOS)
        label
        InfoRows(rows: rows)
        #else
        DisclosureGroup(isExpanded: $open) {
            InfoRows(rows: rows)
        } label: {
            label
        }
        #endif
    }

    private var label: some View {
        HStack(spacing: 8) {
            Text(kind.uppercased())
                .font(.plexMono(MediaInfoMetrics.mono - 3, medium: true))
                .foregroundStyle(Theme.accent)
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            ForEach(tags, id: \.self) { tag in
                Text(tag.uppercased())
                    .font(.plexMono(MediaInfoMetrics.mono - 4, medium: true))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.12)))
            }
        }
    }
}

// MARK: - Skjermen

/// Arket/siden «Medieinfo». Vises i en `NavigationStack` (ark fra detaljsiden); episodene i en serie/sesong åpnes
/// som nye sider i samme stabel (`isRoot` = false), så navigasjonen i appen ikke røres.
struct MediaInfoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemId: String
    var isRoot = true
    /// Kalles etter «Slett filer» (detaljsiden lukker seg / går videre).
    var onDeleted: (() -> Void)?

    @State private var info: MediaInfo?
    @State private var errorMessage: String?
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var copied = false
    @State private var deleteError: String?

    var body: some View {
        Group {
            if let info {
                content(info)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .navigationTitle("Medieinfo")
        .inlineNavigationTitle()
        .toolbar {
            if isRoot {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Ferdig") { dismiss() }
                }
            }
        }
        .task(id: "\(itemId)-\(model.libraryVersion)") { await load() }
        .alert(deleteError ?? "", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(deleteQuestion, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Slett for godt", role: .destructive) { Task { await delete() } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Filene slettes fra disken og kan ikke gjenopprettes.")
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 640)
        #endif
    }

    private var deleteQuestion: String {
        guard let info else { return "Slette filene?" }
        return info.files.count == 1 ? "Slette filen for «\(info.title)»?" : "Slette alle \(info.files.count) filene for «\(info.title)»?"
    }

    private func subtitle(_ info: MediaInfo) -> String {
        switch info.type {
        case "episode":
            return [info.showTitle, MediaInfoFormat.episodeCode(info.seasonNumber, info.episodeNumber), info.title]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case "season":
            return [info.showTitle, info.title].compactMap { $0 }.joined(separator: " · ")
        default:
            return info.title
        }
    }

    @ViewBuilder
    private func content(_ info: MediaInfo) -> some View {
        Form {
            Section {
                Text(subtitle(info))
                    .font(.headline)
            }
            if let episodes = info.episodes {
                episodeSections(episodes)
            } else if info.files.isEmpty {
                Section { Text("Ingen filer for dette elementet.").foregroundStyle(.secondary) }
            } else {
                ForEach(Array(info.files.enumerated()), id: \.element.id) { index, file in
                    fileSections(file, index: index, count: info.files.count)
                }
                deleteSection(info)
            }
        }
        .formStyle(.grouped)
        .skjoldGlassListBackground()
        .skjoldSoftScrollEdge()
    }

    // MARK: Én fil

    @ViewBuilder
    private func fileSections(_ file: MediaInfoFile, index: Int, count: Int) -> some View {
        Section {
            Text(file.path)
                .font(.plexMono(MediaInfoMetrics.mono))
                .selectableText()
            #if !os(tvOS)
            Button {
                PartyPasteboard.copy(file.path)
                copied = true
            } label: {
                Label(copied ? "Stien er kopiert" : "Kopier sti", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            #endif
        } header: {
            Text(count > 1 ? "Fil \(index + 1) av \(count) · \(file.name ?? file.fileName)" : "Fil")
        }
        Section("Media") {
            InfoRows(rows: [
                .init(label: "Varighet", value: MIF.clock(file.duration)),
                .init(label: "Bitrate", value: MIF.bitrate(file.bitrate)),
                .init(label: "Bredde", value: MIF.int(file.width)),
                .init(label: "Høyde", value: MIF.int(file.height)),
                .init(label: "Bildeforhold", value: file.aspectRatio.map { MIF.number($0, digits: 2) }),
                .init(label: "Videooppløsning", value: file.videoResolution),
                .init(label: "Beholder", value: MIF.upper(file.container)),
                .init(label: "Bildefrekvens", value: file.videoFrameRate),
                .init(label: "Videokodek", value: MIF.upper(file.videoCodec)),
                .init(label: "Videoprofil", value: file.videoProfile),
                .init(label: "Lydkodek", value: MIF.upper(file.audioCodec)),
                .init(label: "Lydkanaler", value: file.audioChannels),
                .init(label: "Lydprofil", value: file.audioProfile),
            ])
        }
        Section("Del") {
            InfoRows(rows: [
                .init(label: "Varighet", value: MIF.clock(file.duration)),
                .init(label: "Filnavn", value: file.fileName),
                .init(label: "Størrelse", value: MIF.size(file.size)),
                .init(label: "Beholder", value: MIF.upper(file.container)),
            ])
        }
        if !file.video.isEmpty {
            Section("Video") {
                ForEach(Array(file.video.enumerated()), id: \.offset) { i, v in
                    TrackGroup(kind: "Video", title: v.displayTitle,
                               tags: v.hdr.map { $0 == "SDR" ? [] : [$0] } ?? [],
                               rows: videoRows(v), expanded: i == 0)
                }
            }
        }
        if !file.audio.isEmpty {
            Section("Lyd (\(file.audio.count))") {
                ForEach(Array(file.audio.enumerated()), id: \.offset) { _, a in
                    TrackGroup(kind: "Lyd", title: MIF.withTitle(a.displayTitle, a.title),
                               tags: a.default == true ? ["Standard"] : [], rows: audioRows(a))
                }
            }
        }
        if !file.subtitles.isEmpty {
            Section("Undertekster (\(file.subtitles.count))") {
                ForEach(Array(file.subtitles.enumerated()), id: \.offset) { _, s in
                    TrackGroup(kind: "Tekst", title: MIF.withTitle(s.displayTitle, s.title),
                               tags: [s.default == true ? "Standard" : nil, s.external == true ? "Ekstern" : nil].compactMap { $0 },
                               rows: subtitleRows(s))
                }
            }
        }
    }

    // MARK: Slett filer

    @ViewBuilder
    private func deleteSection(_ info: MediaInfo) -> some View {
        if info.canDelete == true {
            Section {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    HStack {
                        Label("Slett filer …", systemImage: "trash")
                        if deleting { Spacer(); ProgressView() }
                    }
                }
                .disabled(deleting)
            } footer: {
                Text("Sletter \(info.files.count == 1 ? "filen" : "alle filene") fra disken. Du blir spurt før noe slettes.")
            }
        } else if model.isAdmin {
            Section {
                Text("«Slett filer» er slått av. Slå på «Tillat sletting av media» i Innstillinger › Biblioteker.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Episodene (serier og sesonger)

    @ViewBuilder
    private func episodeSections(_ episodes: [MediaInfoEpisode]) -> some View {
        if episodes.isEmpty {
            Section { Text("Ingen episoder.").foregroundStyle(.secondary) }
        } else {
            let total = episodes.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
            let seasons = episodes.map(\.seasonNumber).reduce(into: [Int?]()) { if !$0.contains($1) { $0.append($1) } }
            ForEach(Array(seasons.enumerated()), id: \.offset) { _, season in
                Section {
                    ForEach(episodes.filter { $0.seasonNumber == season }) { episode in
                        NavigationLink {
                            MediaInfoSheet(itemId: episode.id, isRoot: false, onDeleted: nil)
                        } label: {
                            episodeRow(episode)
                        }
                    }
                } header: {
                    Text(seasons.count > 1 ? seasonTitle(season) : "\(episodes.count) episoder")
                } footer: {
                    if season == seasons.last, total > 0 {
                        Text("Til sammen \(Format.bytes(total))")
                    }
                }
            }
        }
    }

    private func seasonTitle(_ season: Int?) -> String {
        guard let season else { return "Uten sesong" }
        return season == 0 ? "Spesialepisoder" : "Sesong \(season)"
    }

    private func episodeRow(_ e: MediaInfoEpisode) -> some View {
        HStack(spacing: 12) {
            Text(MediaInfoFormat.episodeCode(e.seasonNumber, e.episodeNumber))
                .font(.plexMono(MediaInfoMetrics.mono - 1))
                .foregroundStyle(.secondary)
                .frame(minWidth: 56, alignment: .leading)
            Text(e.title)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(e.fileCount == 0 ? "Ingen fil" : [e.videoResolution, e.size.map { Format.bytes($0) }].compactMap { $0 }.joined(separator: " · "))
                .font(.plexMono(MediaInfoMetrics.mono - 2))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Lasting og sletting

    private func load() async {
        do {
            info = try await model.api.mediaInfo(itemId)
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if info == nil { errorMessage = error.localizedDescription }
        }
    }

    private func delete() async {
        deleting = true
        defer { deleting = false }
        do {
            try await model.api.deleteItemMedia(itemId)
            model.libraryVersion += 1
            dismiss()
            // Siden bak (detaljsiden) går videre når arket er lukket
            if let onDeleted {
                try? await Task.sleep(for: .milliseconds(400))
                onDeleted()
            }
        } catch {
            deleteError = error.localizedDescription
        }
    }
}
