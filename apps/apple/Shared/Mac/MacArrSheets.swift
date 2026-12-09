#if os(macOS)
import SwiftUI

// «Be om» / «Last ned» på Mac som filmarket og seriearket på web (web/src/components/arr/ArrBits.tsx, arr.css):
// en dialog med bakgrunnsbilde, plakat, tittel og status øverst, beskrivelsen, og knappene. Serier får «Alle sesonger» /
// «Kun nye», en liste med sesonger (hake, antall i biblioteket, «Komplett») som kan foldes ut til episodene, og
// «Last ned» per episode som mangler. Samme kall som de andre klientene (`POST /api/arr/requests`).

/// Statusprikken og -pillen (`.st-dot`, `.st-pill`).
enum MacArrStyle {
    static func color(_ status: ArrStatus) -> Color {
        switch status {
        case .available: WebUI.success
        case .downloading, .queued: WebUI.accentLight
        case .upcoming: WebUI.info
        case .missing: WebUI.danger
        case .requested, .pending: Color(macHex: 0xB794F6)
        case .notRequested, .unmonitored, .unknown: WebUI.text3
        }
    }

    /// Søketreff (`SEARCH_LABEL`).
    static func searchLabel(_ status: ArrStatus) -> String {
        switch status {
        case .available: "Tilgjengelig"
        case .requested, .pending: "Forespurt"
        case .downloading, .queued: "Laster ned"
        case .missing: "Mangler"
        default: "Ikke lagt til"
        }
    }

    /// Episoder (`EP_LABEL`).
    static func episodeLabel(_ status: ArrStatus) -> String {
        switch status {
        case .available: "I biblioteket"
        case .downloading: "Laster ned"
        case .queued: "I kø"
        case .missing: "Mangler"
        case .upcoming: "Kommer"
        case .requested, .pending: "Forespurt"
        default: "Ikke lastet ned"
        }
    }
}

struct MacArrStatusPill: View {
    let status: ArrStatus
    var text: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(MacArrStyle.color(status)).frame(width: 8, height: 8)
            Text(text ?? MacArrStyle.searchLabel(status))
        }
        .font(.web(WebUI.fsCaption, .semibold))
        .foregroundStyle(status == .notRequested || status == .unknown ? WebUI.text2 : MacArrStyle.color(status))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(WebUI.lineStrong, lineWidth: 1))
    }
}

/// Feltene i `/api/arr/show/:tvdbId` som bare dialogen trenger (bakgrunn, aldersgrense, kilden til episodelisten).
private struct MacArrShowExtras: Decodable {
    var fanartUrl: String?
    var officialRating: String?
    var overview: String?
    var network: String?
    var year: Int?
    var libraryItemId: String?
    var episodesSource: String?
}

struct MacArrRequestSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    let target: ArrRequestTarget
    var onDone: ((ArrStatus) -> Void)?

    // Film
    @State private var movieStatus: ArrStatus?
    // Serie
    @State private var detail: ArrShowDetail?
    @State private var extras: MacArrShowExtras?
    @State private var loadError: String?
    @State private var checked: Set<Int> = []
    @State private var future = false
    @State private var open: Int?
    @State private var busy: String?

    private var needsApproval: Bool { !model.isAdmin }
    private var requestsEnabled: Bool { model.serverInfo?.arr?.requests == true || model.isAdmin }

    var body: some View {
        WebDialog(isMovie ? "Film" : "Serie", width: 760, onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 0) {
                hero
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let overview, !overview.isEmpty {
                            Text(overview)
                                .font(.web(WebUI.fsBody))
                                .foregroundStyle(WebUI.text2)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.bottom, 18)
                        }
                        switch target {
                        case .movie(let movie): movieActions(movie)
                        case .show(let show): showBody(show)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: isMovie ? 220 : 460)
            }
            .padding(.horizontal, -24)
            .padding(.top, -8)
        }
        .task { await loadShow() }
    }

    private var isMovie: Bool {
        if case .movie = target { return true }
        return false
    }

    private var title: String {
        switch target {
        case .movie(let m): m.title
        case .show(let s): s.title
        }
    }

    private var poster: String? {
        switch target {
        case .movie(let m): m.posterUrl
        case .show(let s): s.posterUrl
        }
    }

    private var overview: String? {
        switch target {
        case .movie(let m): m.overview
        case .show(let s): extras?.overview ?? s.overview
        }
    }

    private var libraryItemId: String? {
        switch target {
        case .movie(let m): m.libraryItemId
        case .show(let s): extras?.libraryItemId ?? s.libraryItemId
        }
    }

    // MARK: Toppen (.arr-sheet__hero)

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            MacArtwork(url: model.api.imageURL(extras?.fanartUrl ?? poster, width: ImageWidth.backdrop), showsTitle: false)
                .opacity(0.35)
                .blur(radius: extras?.fanartUrl == nil ? 18 : 0)
                .overlay(LinearGradient(colors: [Color(macHex: 0x0E0E10, opacity: 0.2), Color(macHex: 0x0E0E10, opacity: 0.96)],
                                        startPoint: .top, endPoint: .bottom))
                .clipped()
            HStack(alignment: .bottom, spacing: 20) {
                MacArtwork(url: model.api.imageURL(poster, width: ImageWidth.poster), title: title, cornerRadius: WebUI.rMD)
                    .frame(width: 132, height: 198)
                    .shadow(color: .black.opacity(0.6), radius: 20, y: 14)
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.web(WebUI.fsHeading, .bold))
                        .tracking(-0.4)
                        .lineLimit(3)
                    meta
                    if case .show = target, let id = libraryItemId {
                        Button { openInLibrary(id) } label: { Label("Åpne i biblioteket", systemImage: "play.fill") }
                            .buttonStyle(.webSmallPrimary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24)
        }
        .frame(height: 260)
        .clipped()
    }

    @ViewBuilder
    private var meta: some View {
        HStack(spacing: 8) {
            switch target {
            case .movie(let m):
                if let year = m.year { Text(String(year)) }
                MacArrStatusPill(status: movieStatus ?? m.status)
            case .show(let s):
                if let year = extras?.year ?? s.year { Text(String(year)) }
                if let network = extras?.network ?? s.network { Text("· \(network)") }
                if let rating = extras?.officialRating { WebPill(text: rating) }
                Text("· \(regular.count == 1 ? "1 sesong" : "\(regular.count) sesonger")")
                let missing = (detail?.missingEpisodes.count ?? 0)
                if missing > 0 {
                    MacArrStatusPill(status: .missing, text: "\(missing) mangler")
                }
            }
        }
        .font(.web(WebUI.fsControl))
        .foregroundStyle(WebUI.text2)
    }

    private func openInLibrary(_ id: String) {
        dismiss()
        router.go(.item(id))
    }

    // MARK: Film

    @ViewBuilder
    private func movieActions(_ movie: ArrMovie) -> some View {
        let status = movieStatus ?? movie.status
        let can = status.canRequest || (status == .requested && !needsApproval)
        let label = status == .missing ? "Søk på nytt" : needsApproval ? "Be om film" : "Last ned"
        HStack(spacing: 10) {
            if let id = movie.libraryItemId {
                Button { openInLibrary(id) } label: { Label("Åpne i biblioteket", systemImage: "play.fill") }
                    .buttonStyle(.webPrimary)
            }
            if can && requestsEnabled {
                Button {
                    Task {
                        if let r = await send("movie", .movie(tmdbId: movie.tmdbId)) {
                            movieStatus = r.status == .pending ? .requested : (r.status == .failed || r.status == .declined) ? status : .downloading
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if busy != nil { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.down.to.line") }
                        Text(label)
                    }
                }
                .buttonStyle(.webPrimary)
                .disabled(busy != nil)
            }
            if status == .requested || status == .pending {
                note(needsApproval ? "Venter på godkjenning fra en administrator." : "Forespurt av en bruker – «Last ned» godkjenner den.")
            }
            if status == .downloading || status == .queued {
                note("Lastes ned nå – følg med under Nedlastinger › På serveren.")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
    }

    // MARK: Serie

    private var regular: [ArrSeason] {
        (detail?.seasons ?? []).filter { $0.seasonNumber > 0 }
    }

    private func counts(_ season: ArrSeason) -> (have: Int, total: Int) {
        (season.episodes.filter { $0.status == .available }.count, season.episodes.count)
    }

    private func complete(_ season: ArrSeason) -> Bool {
        let c = counts(season)
        return c.total > 0 && c.have >= c.total
    }

    private var allOn: Bool { !regular.isEmpty && regular.allSatisfy { checked.contains($0.seasonNumber) } }

    private var mainLabel: String {
        let verb = needsApproval ? "Be om" : "Last ned"
        if future { return "\(verb) nye episoder" }
        if checked.isEmpty { return "Velg sesonger" }
        if allOn { return "\(verb) alle sesonger" }
        if checked.count == 1, let n = checked.first { return "\(verb) sesong \(n)" }
        return "\(verb) \(checked.count) sesonger"
    }

    @ViewBuilder
    private func showBody(_ show: ArrShow) -> some View {
        if let loadError, detail == nil {
            WebErrorState(message: loadError) { Task { await loadShow() } }
        } else if let detail {
            VStack(alignment: .leading, spacing: 12) {
                if requestsEnabled {
                    HStack(spacing: 8) {
                        WebChip(title: "Alle sesonger", isActive: allOn && !future) {
                            future = false
                            checked = allOn ? [] : Set(regular.map(\.seasonNumber))
                        }
                        WebChip(title: "Kun nye", isActive: future) { future.toggle() }
                        Spacer(minLength: 8)
                        Button { Task { await submit(show) } } label: {
                            HStack(spacing: 6) {
                                if busy == "show" { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.down.to.line") }
                                Text(mainLabel)
                            }
                        }
                        .buttonStyle(.webSmallPrimary)
                        .disabled(busy != nil || (!future && checked.isEmpty))
                    }
                }
                if future {
                    note("Bare episoder som sendes fra nå av lastes ned automatisk.")
                }
                if extras?.episodesSource == "none" {
                    note("Episodelisten vises når serien er lagt til i Sonarr.")
                }
                VStack(spacing: 8) {
                    ForEach(detail.seasons) { season in
                        seasonRow(season, show: show)
                    }
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        }
    }

    private func seasonRow(_ season: ArrSeason, show: ArrShow) -> some View {
        let isOpen = open == season.seasonNumber
        let full = complete(season)
        let c = counts(season)
        let on = checked.contains(season.seasonNumber) && !future
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    future = false
                    if checked.contains(season.seasonNumber) { checked.remove(season.seasonNumber) } else { checked.insert(season.seasonNumber) }
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(on ? WebUI.accentContrast : .clear)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(on ? WebUI.accentLight : .clear))
                        .overlay(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous)
                            .strokeBorder(on ? WebUI.accentLight : Color.white.opacity(0.35), lineWidth: 1.5))
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .disabled(season.seasonNumber == 0 || !requestsEnabled)
                .opacity(season.seasonNumber == 0 || !requestsEnabled ? 0.4 : 1)
                .accessibilityLabel("Velg \(season.title)")
                .accessibilityAddTraits(on ? .isSelected : [])
                VStack(alignment: .leading, spacing: 2) {
                    Text(season.title).font(.web(WebUI.fsBody, .semibold))
                    Text((c.total > 0 ? "\(c.have) av \(c.total) episoder i biblioteket" : "Ingen episoder ennå")
                         + (season.monitored == true && !full ? " · følges" : ""))
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text2)
                }
                Spacer(minLength: 0)
                if full { MacArrStatusPill(status: .available, text: "Komplett") }
                WebIconButton(systemImage: "chevron.down", label: isOpen ? "Skjul episoder" : "Vis episoder", size: 32, iconSize: 13) {
                    withAnimation(.easeOut(duration: 0.18)) { open = isOpen ? nil : season.seasonNumber }
                }
                .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            if isOpen && !season.episodes.isEmpty {
                Rectangle().fill(WebUI.line).frame(height: 1)
                VStack(spacing: 0) {
                    ForEach(season.episodes) { episode in
                        episodeRow(episode, show: show)
                        if episode.id != season.episodes.last?.id {
                            Rectangle().fill(WebUI.line).frame(height: 1)
                        }
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous))
    }

    private func episodeRow(_ episode: ArrEpisode, show: ArrShow) -> some View {
        let key = "ep:\(episode.seasonNumber):\(episode.episodeNumber)"
        let canDownload = episode.status == .missing || episode.status == .unmonitored
        return HStack(spacing: 10) {
            Text("S\(episode.seasonNumber) · E\(episode.episodeNumber)")
                .font(.webMono(WebUI.fsSmall, medium: false))
                .foregroundStyle(WebUI.text2)
                .frame(width: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(episode.title.isEmpty ? "Episode \(episode.episodeNumber)" : episode.title)
                    .font(.web(WebUI.fsControl))
                    .lineLimit(1)
                if let date = Format.shortDate(episode.airDateUtc) {
                    Text(date).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Circle().fill(MacArrStyle.color(episode.status)).frame(width: 8, height: 8)
                Text(MacArrStyle.episodeLabel(episode.status))
            }
            .font(.web(WebUI.fsSmall))
            .foregroundStyle(WebUI.text2)
            if requestsEnabled && canDownload {
                Button {
                    Task {
                        if await send(key, .episodes(tvdbId: show.tvdbId, [ArrEpisodeRef(season: episode.seasonNumber, episode: episode.episodeNumber)]),
                                      ok: "S\(episode.seasonNumber) · E\(episode.episodeNumber) lastes ned") != nil {
                            await loadShow(force: true)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if busy == key { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.down.to.line") }
                        Text("Last ned")
                    }
                }
                .buttonStyle(.webSmall)
                .disabled(busy != nil)
                .accessibilityLabel("Last ned S\(episode.seasonNumber) · E\(episode.episodeNumber)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: Handlinger

    private func loadShow(force: Bool = false) async {
        guard case .show(let show) = target, force || detail == nil else { return }
        do {
            let data = try await model.api.data("GET", "/api/arr/show/\(show.tvdbId)")
            let decoder = JSONDecoder()
            let decoded = try decoder.decode(ArrShowDetail.self, from: data)
            extras = try? decoder.decode(MacArrShowExtras.self, from: data)
            let first = detail == nil
            detail = decoded
            loadError = nil
            if first {
                // Som på web: sesongene som verken er komplette eller følges er valgt, og den første som mangler noe er åpen.
                let seasons = decoded.seasons.filter { $0.seasonNumber > 0 }
                checked = Set(seasons.filter { !complete($0) && $0.monitored != true }.map(\.seasonNumber))
                open = seasons.first { s in s.episodes.contains { $0.isMissing } }?.seasonNumber ?? seasons.last?.seasonNumber
            }
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func submit(_ show: ArrShow) async {
        let seasons: ArrSeasonSelection = future ? .future : allOn ? .all : .list(checked.sorted())
        if await send("show", .show(tvdbId: show.tvdbId, seasons: seasons),
                      ok: future ? "Nye episoder lastes ned når de kommer" : "Sesongene lastes ned") != nil {
            await loadShow(force: true)
        }
    }

    /// Sender forespørselen og viser utfallet (som `useArrRequest`).
    private func send(_ key: String, _ body: ArrRequestBody, ok: String = "Lagt til for nedlasting") async -> ArrRequestResult? {
        busy = key
        defer { busy = nil }
        do {
            let result = try await model.api.arrRequest(body)
            switch result.status {
            case .pending: router.show("Forespørselen er sendt – en administrator må godkjenne den", tone: .success)
            case .failed, .declined: router.show(result.message ?? "Nedlastingen kunne ikke startes", tone: .error)
            default: router.show(ok, tone: .success)
            }
            onDone?(ArrActions.status(after: result))
            return result
        } catch {
            router.show(error.localizedDescription, tone: .error)
            return nil
        }
    }
}
#endif
