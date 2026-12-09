#if os(macOS)
import SwiftUI

// «Medieinfo» på Mac, som MediaInfoDialog.tsx og mediainfo.css på web (Mac-appen følger webklienten uten Liquid Glass,
// eierens beslutning 9.12.2026): én seksjon per fil med navn og merker, stien med «Kopier sti», «Media» og «Del» i
// kompakte rader (to kolonner, tekniske verdier i IBM Plex Mono) og sammenfoldbare spor. Serier og sesonger viser
// episodene; et klikk viser episodens medieinfo i samme dialog. «Slett filer» (administrator med «Tillat sletting av
// media») spør i bunnlinjen før noe slettes. Samme endepunkter og modeller som MediaInfoSheet (Screens/MediaInfoView.swift).

struct MacMediaInfoDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemId: String
    /// Kalles etter «Slett filer» (detaljsiden går videre).
    var onDeleted: (() -> Void)?

    /// Episodene som er åpnet fra serien/sesongen (den siste vises).
    @State private var path: [String] = []
    @State private var info: MediaInfo?
    @State private var loadError: String?
    @State private var confirming = false
    @State private var deleting = false
    @State private var deleteError: String?

    private var currentId: String { path.last ?? itemId }

    /// Bunnlinjen bare for administratorer når elementet har filer (som på web).
    private var showsFooter: Bool {
        guard let info else { return false }
        return !info.files.isEmpty && model.isAdmin
    }

    var body: some View {
        Group {
            if showsFooter {
                MacDialogShell(title: "Medieinfo", systemImage: "info.circle", width: 760, height: 700, onClose: { dismiss() }) {
                    content
                } footer: {
                    footer
                }
            } else {
                MacDialogShell(title: "Medieinfo", systemImage: "info.circle", width: 760, height: 700, onClose: { dismiss() }) {
                    content
                }
            }
        }
        .task(id: currentId) { await load() }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !path.isEmpty {
                    Button {
                        path.removeLast()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                            Text("Tilbake")
                        }
                    }
                    .buttonStyle(WebButtonStyle(kind: .ghost, height: 32))
                }
                if let info {
                    MacMediaInfoContent(info: info) { path.append($0) }
                } else if let loadError {
                    WebErrorState(message: loadError) { Task { await load() } }
                } else {
                    ProgressView().tint(WebUI.text2).frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .macDialogBody()
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let info, !info.files.isEmpty, model.isAdmin {
            if info.canDelete == true {
                if confirming {
                    Text("Slette \(info.files.count == 1 ? "filen" : "alle \(info.files.count) filene") for «\(info.title)» fra disken? Dette kan ikke angres.")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Avbryt") { confirming = false }
                        .buttonStyle(.web)
                        .disabled(deleting)
                    Button {
                        Task { await delete() }
                    } label: {
                        HStack(spacing: 6) {
                            if deleting { ProgressView().controlSize(.small) } else { Image(systemName: "trash") }
                            Text("Slett for godt")
                        }
                    }
                    .buttonStyle(WebButtonStyle(kind: .danger))
                    .disabled(deleting)
                } else {
                    Button {
                        confirming = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                            Text("Slett filer …")
                        }
                    }
                    .buttonStyle(WebButtonStyle(kind: .danger, height: 32))
                    if let deleteError {
                        Text(deleteError).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.danger)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text("«Slett filer» er slått av. Slå på «Tillat sletting av media» i Innstillinger › Biblioteker.")
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func load() async {
        confirming = false
        deleteError = nil
        if info?.id != currentId { info = nil }
        loadError = nil
        do {
            info = try await model.api.mediaInfo(currentId)
        } catch is CancellationError {
        } catch {
            if info == nil { loadError = error.localizedDescription }
        }
    }

    private func delete() async {
        deleting = true
        defer { deleting = false }
        do {
            try await model.api.deleteItemMedia(currentId)
            model.libraryVersion += 1
            // En episode åpnet fra serien/sesongen: tilbake til listen
            if !path.isEmpty {
                path.removeLast()
                return
            }
            dismiss()
            if let onDeleted {
                try? await Task.sleep(for: .milliseconds(400))
                onDeleted()
            }
        } catch {
            deleteError = error.localizedDescription
            confirming = false
        }
    }
}

/// Medieinfo uten dialog: «Info» i «Rediger …» (filen og sporene, som `MediaInfo` i metadataEditorParts.tsx).
struct MacMediaInfoLoader: View {
    @Environment(AppModel.self) private var model
    let itemId: String
    @State private var info: MediaInfo?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let info {
                MacMediaInfoContent(info: info, onOpenEpisode: nil)
            } else if let loadError {
                Text(loadError).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.danger)
            } else {
                ProgressView().tint(WebUI.text2).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: itemId) {
            do {
                info = try await model.api.mediaInfo(itemId)
            } catch is CancellationError {
            } catch {
                loadError = error.localizedDescription
            }
        }
    }
}

// MARK: - Innholdet

private typealias MacMIF = MediaInfoFormat

struct MacMediaInfoContent: View {
    let info: MediaInfo
    /// Åpner en episode (serier og sesonger). nil = episodene vises uten lenke.
    let onOpenEpisode: ((String) -> Void)?

    init(info: MediaInfo, onOpenEpisode: ((String) -> Void)?) {
        self.info = info
        self.onOpenEpisode = onOpenEpisode
    }

    private var subtitle: String {
        switch info.type {
        case "episode":
            return [info.showTitle, MacMIF.episodeCode(info.seasonNumber, info.episodeNumber), info.title]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case "season":
            return [info.showTitle, info.title].compactMap { $0 }.joined(separator: " · ")
        default:
            return info.title
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(subtitle)
                .font(.web(WebUI.fsControl))
                .foregroundStyle(WebUI.text2)
            if let episodes = info.episodes {
                MacMediaInfoEpisodes(episodes: episodes, onOpen: onOpenEpisode)
            } else if info.files.isEmpty {
                Text("Ingen filer for dette elementet.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3)
            } else {
                ForEach(Array(info.files.enumerated()), id: \.element.id) { index, file in
                    if index > 0 {
                        Rectangle().fill(WebUI.lineStrong).frame(height: 1).padding(.vertical, 4)
                    }
                    MacMediaInfoFile(file: file, index: index, count: info.files.count)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `.minfo__file`: navnet og merkene, stien, «Media», «Del» og sporene.
private struct MacMediaInfoFile: View {
    let file: MediaInfoFile
    let index: Int
    let count: Int
    @State private var copied = false

    private var pills: [String] {
        [file.videoResolution, MacMIF.upper(file.videoCodec), file.audioChannels, MacMIF.upper(file.container)]
            .compactMap { $0 }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(count > 1 ? (file.name ?? "Fil \(index + 1)") : file.fileName)
                    .font(.web(WebUI.fsHeadline, .semibold))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    ForEach(pills, id: \.self) { MacDialogPill(text: $0) }
                }
            }
            label("Fil")
            HStack(spacing: 12) {
                Text(file.path)
                    .font(.webMono(WebUI.fsSmall, medium: false))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    PartyPasteboard.copy(file.path)
                    copied = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 12))
                        Text(copied ? "Kopiert" : "Kopier sti")
                    }
                }
                .buttonStyle(WebButtonStyle(height: 32))
            }
            .padding(.vertical, 10)
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.surface2))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
            label("Media")
            MacInfoRows(rows: [
                .init(label: "Varighet", value: MacMIF.clock(file.duration)),
                .init(label: "Bitrate", value: MacMIF.bitrate(file.bitrate)),
                .init(label: "Bredde", value: MacMIF.int(file.width)),
                .init(label: "Høyde", value: MacMIF.int(file.height)),
                .init(label: "Bildeforhold", value: file.aspectRatio.map { MacMIF.number($0, digits: 2) }),
                .init(label: "Videooppløsning", value: file.videoResolution),
                .init(label: "Beholder", value: MacMIF.upper(file.container)),
                .init(label: "Bildefrekvens", value: file.videoFrameRate),
                .init(label: "Videokodek", value: MacMIF.upper(file.videoCodec)),
                .init(label: "Videoprofil", value: file.videoProfile),
                .init(label: "Lydkodek", value: MacMIF.upper(file.audioCodec)),
                .init(label: "Lydkanaler", value: file.audioChannels),
                .init(label: "Lydprofil", value: file.audioProfile),
            ])
            label("Del")
            MacInfoRows(rows: [
                .init(label: "Varighet", value: MacMIF.clock(file.duration)),
                .init(label: "Filnavn", value: file.fileName),
                .init(label: "Størrelse", value: MacMIF.size(file.size)),
                .init(label: "Beholder", value: MacMIF.upper(file.container)),
            ])
            label("Spor")
            VStack(spacing: 6) {
                ForEach(Array(file.video.enumerated()), id: \.offset) { i, v in
                    MacInfoTrack(kind: "Video", title: v.displayTitle, tags: v.hdr.map { $0 == "SDR" ? [] : [$0] } ?? [],
                                 rows: videoRows(v), initiallyOpen: i == 0)
                }
                ForEach(Array(file.audio.enumerated()), id: \.offset) { _, a in
                    MacInfoTrack(kind: "Lyd", title: MacMIF.withTitle(a.displayTitle, a.title),
                                 tags: a.default == true ? ["Standard"] : [], rows: audioRows(a))
                }
                ForEach(Array(file.subtitles.enumerated()), id: \.offset) { _, s in
                    MacInfoTrack(kind: "Tekst", title: MacMIF.withTitle(s.displayTitle, s.title),
                                 tags: [s.default == true ? "Standard" : nil, s.external == true ? "Ekstern" : nil].compactMap { $0 },
                                 rows: subtitleRows(s))
                }
                if file.video.isEmpty && file.audio.isEmpty && file.subtitles.isEmpty {
                    Text("Ingen spor funnet i filen.")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// `.minfo__label`: mono-versaler.
    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.webMono(WebUI.fsLabel))
            .tracking(1.5)
            .foregroundStyle(WebUI.text3)
            .padding(.top, 8)
    }
}

/// `.minfo__dl`: etikett til venstre, verdi til høyre, i to kolonner. Tomme verdier (ukjent) hoppes over.
private struct MacInfoRows: View {
    let rows: [InfoRowData]
    var framed = true

    var body: some View {
        let shown = rows.filter { !($0.value ?? "").isEmpty }
        if shown.isEmpty {
            Text("Ingen opplysninger.")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(framed ? 0 : 12)
        } else {
            let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)], spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.label)
                            .font(.web(WebUI.fsSmall))
                            .foregroundStyle(WebUI.text2)
                        Spacer(minLength: 8)
                        Text(row.value ?? "")
                            .font(row.mono ? .webMono(WebUI.fsCaption, medium: false) : .web(WebUI.fsSmall))
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { Rectangle().fill(WebUI.line).frame(height: 1) }
                    .overlay(alignment: .trailing) {
                        if i % 2 == 0 { Rectangle().fill(WebUI.line).frame(width: 1) }
                    }
                }
            }
            .background(framed ? WebUI.surface2 : .clear)
            .clipShape(shape)
            .overlay(shape.strokeBorder(framed ? WebUI.line : .clear, lineWidth: 1))
        }
    }
}

/// `.minfo__track`: sammenfoldbart spor med type i aksentfarge, navnet, merker og en pil.
private struct MacInfoTrack: View {
    let kind: String
    let title: String
    var tags: [String] = []
    let rows: [InfoRowData]
    @State private var open: Bool
    @State private var hovering = false

    init(kind: String, title: String, tags: [String] = [], rows: [InfoRowData], initiallyOpen: Bool = false) {
        self.kind = kind
        self.title = title
        self.tags = tags
        self.rows = rows
        _open = State(initialValue: initiallyOpen)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(kind.uppercased())
                        .font(.webMono(WebUI.fsLabel))
                        .tracking(1.1)
                        .foregroundStyle(WebUI.accent)
                        .frame(width: 44, alignment: .leading)
                    Text(title)
                        .font(.web(WebUI.fsControl))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(tags, id: \.self) { MacDialogPill(text: $0) }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WebUI.text3)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .frame(minHeight: 38)
                .background(hovering ? WebUI.surface3 : .clear)
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .onHover { hovering = $0 }
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(open ? "Åpen" : "Lukket")
            if open {
                Rectangle().fill(WebUI.line).frame(height: 1)
                MacInfoRows(rows: rows, framed: false)
            }
        }
        .background(shape.fill(WebUI.surface2))
        .clipShape(shape)
        .overlay(shape.strokeBorder(WebUI.line, lineWidth: 1))
    }
}

/// `.minfo__eps`: episodene per sesong, med kode, tittel og oppløsning/størrelse.
private struct MacMediaInfoEpisodes: View {
    let episodes: [MediaInfoEpisode]
    let onOpen: ((String) -> Void)?

    private var seasons: [Int?] {
        episodes.map(\.seasonNumber).reduce(into: [Int?]()) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        if episodes.isEmpty {
            Text("Ingen episoder.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3)
        } else {
            let total = episodes.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
            VStack(alignment: .leading, spacing: 8) {
                Text("\(episodes.count) \(episodes.count == 1 ? "episode" : "episoder")\(total > 0 ? " · \(Format.bytes(total))" : "")")
                    .font(.webMono(WebUI.fsCaption, medium: false))
                    .foregroundStyle(WebUI.text3)
                ForEach(Array(seasons.enumerated()), id: \.offset) { _, season in
                    if seasons.count > 1 {
                        Text(seasonTitle(season).uppercased())
                            .font(.webMono(WebUI.fsLabel))
                            .tracking(1.5)
                            .foregroundStyle(WebUI.text3)
                            .padding(.top, 8)
                    }
                    let list = episodes.filter { $0.seasonNumber == season }
                    let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, episode in
                            if i > 0 { Rectangle().fill(WebUI.line).frame(height: 1) }
                            MacMediaInfoEpisodeRow(episode: episode, onOpen: onOpen)
                        }
                    }
                    .background(shape.fill(WebUI.surface2))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(WebUI.line, lineWidth: 1))
                }
            }
        }
    }

    private func seasonTitle(_ season: Int?) -> String {
        guard let season else { return "Uten sesong" }
        return season == 0 ? "Spesialepisoder" : "Sesong \(season)"
    }
}

private struct MacMediaInfoEpisodeRow: View {
    let episode: MediaInfoEpisode
    let onOpen: ((String) -> Void)?
    @State private var hovering = false

    private var meta: String {
        if episode.fileCount == 0 { return "Ingen fil" }
        return [episode.videoResolution, episode.size.map { Format.bytes($0) },
                (episode.fileCount ?? 0) > 1 ? "\(episode.fileCount ?? 0) filer" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button {
            onOpen?(episode.id)
        } label: {
            HStack(spacing: 12) {
                Text(MacMIF.episodeCode(episode.seasonNumber, episode.episodeNumber))
                    .font(.webMono(WebUI.fsCaption, medium: false))
                    .foregroundStyle(WebUI.text2)
                    .frame(width: 64, alignment: .leading)
                Text(episode.title)
                    .font(.web(WebUI.fsControl))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(meta)
                    .font(.webMono(WebUI.fsCaption, medium: false))
                    .foregroundStyle(WebUI.text3)
                if onOpen != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WebUI.text3)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .background(hovering && onOpen != nil ? WebUI.surface3 : .clear)
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .disabled(onOpen == nil)
        .onHover { hovering = $0 }
    }
}
#endif
