#if os(tvOS)
import SwiftUI

// Detaljsider på Apple TV. Filmer og episoder: bakgrunn med mørk gradient fra venstre, tittelkunst, metalinje, omtale,
// sporlinje (VERSJON / LYD / UNDERTEKSTER), hvit «Spill av»-kapsel og runde glassknapper. Serier og sesonger har sin
// egen side (TVShowPage): sesongvalg øverst, omtale, episoderad med 16:9-bilder og runde handlinger under, og
// «Aktivitet fra deg».

// MARK: - Detalj

struct TVDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss
    let itemId: String

    @State private var detail: ItemDetail?
    @State private var errorMessage: String?
    @State private var similar: [ItemSummary] = []
    /// Når siden sist ble lastet (LoadStamp).
    @State private var loaded = LoadStamp()
    /// nil = Auto.
    @State private var versionId: String?
    @State private var audioIndex: Int?
    /// nil = Auto (preferences), "" = off, otherwise a subtitle track id.
    @State private var subtitleChoice: String?
    @State private var notice: String?
    /// «Medieinfo» fra «Mer»-menyen (MediaInfoView.swift)
    @State private var showMediaInfo = false
    @FocusState private var focusedKey: String?
    @FocusState private var actionFocus: String?
    @Namespace private var focusNamespace

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !isShowPage {
                TVBackdrop(url: model.api.imageURL(detail?.backdropUrl ?? detail?.thumbUrl, width: ImageWidth.backdrop), strongLeft: true)
            }
            if let detail, isShowPage {
                TVShowPage(detail: detail, similar: similar, onUpdate: { Task { await load() } })
            } else if let detail {
                content(detail)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.libraryVersion) {
            // Tilbake fra en underside: ingen ny lasting når ingenting er endret og dataene er ferske
            guard detail == nil || !loaded.isFresh(model.libraryVersion) else { return }
            await load()
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showMediaInfo) {
            NavigationStack {
                // «Slett filer»: elementet finnes ikke lenger – tilbake til forrige side
                MediaInfoSheet(itemId: itemId) { dismiss() }
            }
        }
    }

    private var isShowPage: Bool {
        detail?.type == .show || detail?.type == .season
    }

    private func content(_ d: ItemDetail) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 50) {
                header(d)
                    .frame(maxWidth: .infinity, minHeight: 820, alignment: .bottomLeading)
                castSection(d)
                if !similar.isEmpty {
                    TVShelfRow(row: TVRowModel(id: "similar", title: "Mer som dette", items: similar), focus: $focusedKey,
                               namespace: focusNamespace)
                }
            }
            .padding(.bottom, 90)
        }
        .focusScope(focusNamespace)
    }

    // MARK: Header

    private func header(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            TVTitleArt(logo: d.logoUrl, title: d.type == .episode || d.type == .season ? (d.showTitle ?? d.title) : d.title,
                       maxWidth: 760, maxHeight: 210)
            if d.type == .episode {
                Text(d.title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                if let line = episodeInfoLine(d) {
                    Text(line)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if d.type == .season {
                Text(d.title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
            TVMetaLine(item: d.summary)
            if let overview = d.overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: TVChrome.body))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(3)
                    .frame(maxWidth: 1100, alignment: .leading)
            }
            if let credit = creditLine(d) {
                Text(credit)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
                    .frame(maxWidth: 1300, alignment: .leading)
            }
            if d.type == .movie || d.type == .episode, let source = currentSource(d) {
                trackLine(d, source: source)
                    .padding(.leading, -20)
            }
            actionRow(d)
                .padding(.top, 6)
            Text(actionCaption)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(height: 26, alignment: .leading)
                .animation(.easeInOut(duration: 0.2), value: actionCaption)
        }
        .tvGutter()
    }

    /// «Regi: … · Manus: … · Skapt av: … · Kanal: NRK1»
    private func creditLine(_ d: ItemDetail) -> String? {
        var parts = d.crewLines.map { "\($0.label): \($0.names)" }
        if !d.studios.isEmpty { parts.append("\(d.studioLabel): " + d.studios.prefix(2).joined(separator: ", ")) }
        if d.type == .show || d.type == .season, let date = Format.date(d.premiereDate) {
            parts.append((d.type == .show ? "Første episode: " : "Premiere: ") + date)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    /// «Sesong 1 · Episode 3 · Sendt 20. november 2026»
    private func episodeInfoLine(_ d: ItemDetail) -> String? {
        let parts = [d.summary.seasonEpisodeText, Format.date(d.premiereDate).map { "Sendt \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Track line (VERSJON / LYD / UNDERTEKSTER)

    private func currentSource(_ d: ItemDetail) -> MediaSource? {
        if let versionId, let match = d.mediaSources.first(where: { $0.id == versionId }) { return match }
        return d.mediaSources.first
    }

    private func trackLine(_ d: ItemDetail, source: MediaSource) -> some View {
        HStack(spacing: 22) {
            trackMenu("VERSJON", versionText(d, source: source)) { versionItems(d) }
            trackMenu("LYD", audioText(source)) { audioItems(source) }
            trackMenu("UNDERTEKSTER", subtitleText(source)) { subtitleItems(source) }
        }
        .focusSection()
    }

    private func trackMenu<Items: View>(_ label: String, _ value: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 12) {
                Text(label)
                    .font(.plexMono(18, medium: true))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.5))
                Text(value)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .menuStyle(.button)
        .buttonStyle(TVTextButtonStyle())
        .accessibilityLabel("\(label.capitalized): \(value)")
    }

    @ViewBuilder
    private func checkLabel(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func versionText(_ d: ItemDetail, source: MediaSource) -> String {
        versionId == nil ? "Auto · " + TVFormat.version(source) : TVFormat.version(source)
    }

    @ViewBuilder
    private func versionItems(_ d: ItemDetail) -> some View {
        Button { versionId = nil; audioIndex = nil; subtitleChoice = nil } label: { checkLabel("Auto", versionId == nil) }
        ForEach(d.mediaSources) { source in
            Button {
                versionId = source.id
                audioIndex = nil
                subtitleChoice = nil
            } label: {
                checkLabel([TVFormat.version(source), source.container.uppercased(), source.size > 0 ? Format.bytes(source.size) : nil]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), versionId == source.id)
            }
        }
    }

    private func resolvedAudio(_ source: MediaSource) -> AudioTrack? {
        let index = audioIndex ?? PlayerController.chooseAudio(source.audioTracks, preferences: model.preferences)
        return source.audioTracks.first(where: { $0.index == index }) ?? source.audioTracks.first
    }

    private func audioText(_ source: MediaSource) -> String {
        guard let track = resolvedAudio(source) else { return "Auto" }
        return audioIndex == nil ? "Auto · " + TVFormat.audio(track) : TVFormat.audio(track)
    }

    @ViewBuilder
    private func audioItems(_ source: MediaSource) -> some View {
        Button { audioIndex = nil } label: { checkLabel("Auto", audioIndex == nil) }
        ForEach(source.audioTracks) { track in
            Button { audioIndex = track.index } label: { checkLabel(track.displayName, audioIndex == track.index) }
        }
    }

    private func subtitleText(_ source: MediaSource) -> String {
        guard let choice = subtitleChoice else {
            let auto = PlayerController.chooseSubtitle(source.subtitleTracks, preferences: model.preferences,
                                                       audioLanguage: resolvedAudio(source)?.language)
            return "Auto · " + (auto.map { Lang.name($0.language) } ?? "Ingen")
        }
        if choice.isEmpty { return "Av" }
        return source.subtitleTracks.first(where: { $0.id == choice })?.displayName ?? "Auto"
    }

    @ViewBuilder
    private func subtitleItems(_ source: MediaSource) -> some View {
        Button { subtitleChoice = nil } label: { checkLabel("Auto", subtitleChoice == nil) }
        Button { subtitleChoice = "" } label: { checkLabel("Av", subtitleChoice == "") }
        ForEach(source.subtitleTracks) { track in
            Button { subtitleChoice = track.id } label: { checkLabel(track.displayName, subtitleChoice == track.id) }
        }
    }

    // MARK: Actions

    private func actionRow(_ d: ItemDetail) -> some View {
        let source = currentSource(d)
        let playable = d.type == .movie || d.type == .episode
        return GlassGroup(spacing: 18) {
            HStack(spacing: 24) {
                Button { play(d, fromStart: false) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "play.fill")
                        Text(playTitle(d))
                    }
                    .font(.system(size: 28, weight: .bold))
                }
                .buttonStyle(TVPlayCapsuleStyle())
                .focused($actionFocus, equals: "play")
                .prefersDefaultFocus(true, in: focusNamespace)

                roundButton("backward.end.fill", key: "start") { play(d, fromStart: true) }

                roundButton(d.userData.played ? "checkmark.circle.fill" : "checkmark", key: "played") {
                    Task { await togglePlayed(d) }
                }

                if playable, let source, source.audioTracks.count > 1 {
                    roundMenu("speaker.wave.2.fill", key: "audio") { audioItems(source) }
                }
                if playable, let source, !source.subtitleTracks.isEmpty {
                    roundMenu("captions.bubble", key: "subtitles") { subtitleItems(source) }
                }

                roundButton(d.userData.favorite ? "heart.fill" : "heart", key: "favorite") {
                    Task { await toggleFavorite(d) }
                }

                // «Se sammen»: open a room with this title (series: the next episode) and go to it.
                if [.movie, .episode, .show, .season].contains(d.type) {
                    roundButton("person.2.fill", key: "party") {
                        Task { await PartySession.shared.start(with: d.summary) }
                    }
                }

                roundMenu("ellipsis", key: "more") { moreItems(d) }
            }
        }
        .focusSection()
    }

    private func roundButton(_ symbol: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(TVCircleButtonStyle())
        .focused($actionFocus, equals: key)
        .accessibilityLabel(caption(for: key))
    }

    private func roundMenu<Items: View>(_ symbol: String, key: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            Image(systemName: symbol)
        }
        .menuStyle(.button)
        .buttonStyle(TVCircleButtonStyle())
        .focused($actionFocus, equals: key)
        .accessibilityLabel(caption(for: key))
    }

    @ViewBuilder
    private func moreItems(_ d: ItemDetail) -> some View {
        if d.type == .episode, let showId = d.showId {
            Button { navigate(.item(showId)) } label: { Label("Gå til serien", systemImage: "tv") }
        }
        if d.type == .episode, let seasonId = d.seasonId {
            Button { navigate(.item(seasonId)) } label: { Label("Gå til sesongen", systemImage: "square.stack") }
        }
        Button { showMediaInfo = true } label: { Label("Medieinfo", systemImage: "info.circle") }
        if model.isAdmin {
            Button { Task { await refreshMetadata(d) } } label: { Label("Oppdater metadata", systemImage: "arrow.clockwise") }
        }
        Button { Task { await togglePlayed(d) } } label: {
            Label(d.userData.played ? "Merk som usett" : "Merk som sett", systemImage: "checkmark.circle")
        }
    }

    private var actionCaption: String {
        guard let key = actionFocus else { return " " }
        return caption(for: key)
    }

    private func caption(for key: String) -> String {
        let d = detail
        switch key {
        case "play": return d.map { playTitle($0) } ?? "Spill av"
        case "start": return "Spill fra begynnelsen"
        case "played": return d?.userData.played == true ? "Merk som usett" : "Merk som sett"
        case "audio": return "Lyd"
        case "subtitles": return "Undertekster"
        case "favorite": return d?.userData.favorite == true ? "Fjern fra favoritter" : "Legg til i favoritter"
        case "party": return "Se sammen"
        case "more": return "Mer"
        default: return " "
        }
    }

    private func playTitle(_ d: ItemDetail) -> String {
        switch d.type {
        case .show:
            guard let next = d.nextUp else { return "Spill av" }
            let code = Format.episodeCode(season: next.seasonNumber, episode: next.episodeNumber) ?? ""
            return (next.userData.isResumable ? "Fortsett " : "Spill av ") + code
        case .season:
            return "Spill av"
        default:
            return d.userData.isResumable ? "Fortsett \(Format.clock(d.userData.position))" : "Spill av"
        }
    }

    private func play(_ d: ItemDetail, fromStart: Bool) {
        model.play(d.id, startPosition: fromStart ? 0 : nil, subtitleChoice: subtitleChoice, audioIndex: audioIndex,
                   mediaSourceId: versionId)
    }

    // MARK: Cast

    @ViewBuilder
    private func castSection(_ d: ItemDetail) -> some View {
        TVCastRow(detail: d)
    }

    // MARK: Loading & actions

    private func load() async {
        // Siden tegnes straks fra detaljen som sist ble hentet (RecentDetails), og oppdateres når svaret kommer.
        if detail == nil, let recent = model.api.recentItem(itemId) {
            detail = recent
        }
        let version = model.libraryVersion
        let api = model.api
        let id = itemId
        // Typen er kjent (forrige lasting): «Mer som dette» hentes samtidig med elementet i stedet for etterpå.
        let knownRelated = detail.map { $0.type == .movie || $0.type == .show } ?? false
        async let earlySimilar = fetchIf(knownRelated) { try await api.similar(id) }
        do {
            let d = try await api.item(itemId)
            detail = d
            errorMessage = nil
            if d.type == .movie || d.type == .show {
                let list: [ItemSummary]?
                if knownRelated {
                    list = await earlySimilar
                } else {
                    list = try? await api.similar(d.id)
                }
                guard !Task.isCancelled else { return }
                similar = list ?? []
            }
            loaded.mark(version)
        } catch is CancellationError {
        } catch {
            if detail == nil { errorMessage = error.localizedDescription }
        }
    }

    private func togglePlayed(_ d: ItemDetail) async {
        do {
            detail?.userData = try await model.api.setPlayed(d.id, !d.userData.played)
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func toggleFavorite(_ d: ItemDetail) async {
        do {
            detail?.userData = try await model.api.setFavorite(d.id, !d.userData.favorite)
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func refreshMetadata(_ d: ItemDetail) async {
        do {
            detail = try await model.api.refreshMetadata(d.id)
            notice = "Metadata er oppdatert."
        } catch {
            notice = error.localizedDescription
        }
    }
}

// MARK: - Skuespillere

/// «Skuespillere og team»: round portraits that open the person page – regi, skapt av og manus first, a line marked
/// SKUESPILLERE, then the cast.
struct TVCastRow: View {
    let detail: ItemDetail

    var body: some View {
        let groups = detail.creditGroups
        if !groups.crew.isEmpty || !groups.cast.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Skuespillere og team")
                    .font(.sora(31, .semibold))
                    .foregroundStyle(.white)
                    .tvGutter()
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 40) {
                        ForEach(groups.crew) { person($0) }
                        if !groups.crew.isEmpty && !groups.cast.isEmpty {
                            CreditDivider(height: 160)
                        }
                        ForEach(groups.cast) { person($0) }
                    }
                    .tvGutter()
                    .padding(.vertical, 26)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }

    private func person(_ credit: Credit) -> some View {
        PersonCircle(personId: credit.personId, name: credit.name, detail: credit.displayRole,
                     profileUrl: credit.profileUrl, size: 160)
    }
}

// MARK: - Serie / sesong

/// Show or season page: season pills at the top, title art and the overview of what has focus, a row of 16:9 episode
/// cards (the season itself first), round actions for the card that last had focus, and «Aktivitet fra deg».
struct TVShowPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    let detail: ItemDetail
    let similar: [ItemSummary]
    let onUpdate: () -> Void

    @State private var seasons: [ItemSummary] = []
    @State private var selectedSeasonId: String?
    @State private var episodes: [ItemSummary] = []
    @State private var episodesLoaded = false
    /// Når sesongene og episodene sist ble hentet, og for hvilken sesong (LoadStamp): ingen ny lasting når siden
    /// vises igjen og ingenting er endret.
    @State private var seasonsStamp = LoadStamp()
    @State private var episodesStamp = LoadStamp()
    @State private var episodesStampSeasonId: String?
    /// The show when this page is a season (logo, backdrop, favourite, Sonarr id).
    @State private var show: ItemDetail?
    /// The episode the actions apply to (last focused card); nil = the season card.
    @State private var current: ItemSummary?
    @State private var notice: String?
    @FocusState private var cardFocus: String?
    @FocusState private var actionFocus: String?
    @Namespace private var focusNamespace

    private static let seasonKey = "season"

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: model.api.imageURL(backdropPath, width: ImageWidth.backdrop))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    seasonBar
                    info
                        .tvGutter()
                        .frame(maxWidth: .infinity, minHeight: 440, maxHeight: 440, alignment: .bottomLeading)
                    episodeRow
                    actionRow
                        .tvGutter()
                        .padding(.top, 2)
                    activityLine
                        .tvGutter()
                        .padding(.top, 22)
                    VStack(alignment: .leading, spacing: 50) {
                        if model.canRequestDownloads, let tvdbId = showDetail.externalIds?.tvdb {
                            TVMissingEpisodesSection(tvdbId: tvdbId, seasonNumber: selectedSeason?.seasonNumber)
                        }
                        TVCastRow(detail: detail)
                        if !similar.isEmpty {
                            TVShelfRow(row: TVRowModel(id: "similar", title: "Mer som dette", items: similar), focus: $cardFocus,
                                       namespace: focusNamespace)
                        }
                    }
                    .padding(.top, 70)
                }
                .padding(.bottom, 90)
            }
            .focusScope(focusNamespace)
        }
        .task(id: detail.id) {
            guard seasons.isEmpty || !seasonsStamp.isFresh(model.libraryVersion) else { return }
            await loadSeasons()
        }
        .task(id: "\(selectedSeasonId ?? "-")|\(model.libraryVersion)") {
            guard !episodesLoaded || episodesStampSeasonId != selectedSeasonId
                    || !episodesStamp.isFresh(model.libraryVersion) else { return }
            await loadEpisodes()
        }
        .onChange(of: cardFocus) { _, key in
            guard let key else { return }
            if key == Self.seasonKey {
                withAnimation(.easeInOut(duration: 0.3)) { current = nil }
            } else if key.hasPrefix("ep|"), let episode = episodes.first(where: { "ep|" + $0.id == key }), episode.id != current?.id {
                withAnimation(.easeInOut(duration: 0.3)) { current = episode }
            }
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: Derived

    private var showDetail: ItemDetail { show ?? detail }

    private var selectedSeason: ItemSummary? {
        seasons.first { $0.id == selectedSeasonId } ?? (detail.type == .season ? detail.summary : nil)
    }

    private var backdropPath: String? {
        if let season = selectedSeason, let own = season.backdropUrl { return own }
        return detail.backdropUrl ?? show?.backdropUrl ?? detail.thumbUrl
    }

    private var seasonTitle: String {
        guard let season = selectedSeason else { return "Episoder" }
        if !season.title.isEmpty { return season.title }
        return season.seasonNumber.map { $0 == 0 ? "Ekstramateriale" : "Sesong \($0)" } ?? "Sesong"
    }

    /// Next episode to play in the selected season: the show's «neste» when it is in this season, else the first unseen.
    private var nextInSeason: ItemSummary? {
        if let next = detail.nextUp ?? show?.nextUp, episodes.contains(where: { $0.id == next.id }) {
            return episodes.first { $0.id == next.id }
        }
        return episodes.first { !$0.userData.played } ?? episodes.first
    }

    /// What «Spill av» starts: the focused episode, or the next one in the season.
    private var target: ItemSummary? { current ?? nextInSeason }

    // MARK: Season bar

    private var seasonBar: some View {
        HStack(spacing: 18) {
            Text("SERIE")
                .font(.plexMono(19, medium: true))
                .tracking(1.6)
                .foregroundStyle(Brand.goldLight)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .overlay(Capsule().strokeBorder(Brand.goldLight.opacity(0.5), lineWidth: 1.5))
                .accessibilityHidden(true)
            if seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassGroup(spacing: 8) {
                        HStack(spacing: 4) {
                            ForEach(seasons) { season in
                                Button { selectSeason(season.id) } label: { Text(season.title) }
                                    .buttonStyle(TVPillButtonStyle(isSelected: season.id == selectedSeasonId, fontSize: 23))
                                    .accessibilityAddTraits(season.id == selectedSeasonId ? .isSelected : [])
                            }
                        }
                        .padding(6)
                        .skjoldGlass(in: Capsule())
                    }
                    .padding(.vertical, 12)
                    .padding(.trailing, 40)
                }
                .scrollClipDisabled()
            } else {
                Text(seasonTitle)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .tvGutter()
        .padding(.top, TVChrome.barHeight)
        .focusSection()
    }

    // MARK: Info

    private var info: some View {
        VStack(alignment: .leading, spacing: 14) {
            TVTitleArt(logo: detail.logoUrl ?? show?.logoUrl, title: detail.showTitle ?? showDetail.title, maxWidth: 600, maxHeight: 150)
            if let episode = current {
                Text(Format.episodeTitle(episode))
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                TVEpisodeMetaLine(item: episode)
                overviewText(episode.overview)
            } else {
                Text(seasonTitle)
                    .font(.sora(34, .semibold))
                    .foregroundStyle(.white)
                seasonMeta
                overviewText(selectedSeason?.overview ?? detail.overview ?? show?.overview)
            }
        }
        .id(current?.id ?? "season")
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }

    private var seasonMeta: some View {
        let count = episodes.count
        let seen = episodes.filter(\.userData.played).count
        let year = selectedSeason?.year ?? showDetail.year
        return HStack(spacing: 22) {
            if count > 0 { Text(count == 1 ? "1 episode" : "\(count) episoder") }
            if let year { Text(String(year)) }
            if let age = showDetail.officialRating, !age.isEmpty { TVAgeBadge(text: age) }
            if let rating = showDetail.rating, rating > 0 { TVRatingChip(rating: rating) }
            if count > 0, seen == count {
                Label("Sett", systemImage: "checkmark").foregroundStyle(Theme.played)
            }
        }
        .font(.system(size: 26, weight: .semibold))
        .foregroundStyle(.white.opacity(0.86))
        .lineLimit(1)
    }

    @ViewBuilder
    private func overviewText(_ text: String?) -> some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.system(size: TVChrome.body))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(3)
                .frame(maxWidth: 1060, alignment: .leading)
        }
    }

    // MARK: Episode row

    @ViewBuilder
    private var episodeRow: some View {
        if !episodesLoaded {
            ProgressView()
                .tvGutter()
                .frame(height: 300)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                // Not lazy: the next episode must exist to take default focus.
                HStack(alignment: .top, spacing: 34) {
                    seasonCard
                    ForEach(episodes) { episode in
                        TVEpisodeCard(episode: episode, focusKey: "ep|" + episode.id, focus: $cardFocus,
                                      prefersDefault: episode.id == defaultEpisodeId, focusNamespace: focusNamespace)
                    }
                }
                .tvGutter()
                .padding(.vertical, 26)
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    /// Default focus: the next episode when you are in the middle of the season, else the season card.
    private var defaultEpisodeId: String? {
        guard let next = nextInSeason, episodes.contains(where: { $0.userData.played || $0.userData.isResumable }) else { return nil }
        return next.id
    }

    private var seasonCard: some View {
        let season = selectedSeason
        return VStack(alignment: .leading, spacing: 14) {
            Button { play(nil, fromStart: false) } label: {
                ArtworkView(url: model.api.imageURL(season?.landscapeImagePath ?? detail.backdropUrl ?? detail.thumbUrl, width: ImageWidth.thumb),
                            aspectRatio: 16.0 / 9.0, cornerRadius: 16, placeholderSymbol: "tv")
                    .overlay(alignment: .topTrailing) {
                        TVCardTag(text: seasonTitle, prominent: true).padding(12)
                    }
                    .overlay(alignment: .bottomLeading) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 58, height: 58)
                            .skjoldGlass(.clear, in: Circle(), tint: Color.black.opacity(0.2))
                            .padding(14)
                    }
            }
            .buttonStyle(.card)
            .focused($cardFocus, equals: Self.seasonKey)
            .prefersDefaultFocus(defaultEpisodeId == nil, in: focusNamespace)
            .accessibilityLabel("\(seasonTitle), spill av")
            VStack(alignment: .leading, spacing: 3) {
                Text(seasonTitle)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let next = nextInSeason, let code = TVFormat.dotCode(next) {
                    Text((next.userData.isResumable ? "Fortsett " : "Spill av ") + code)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: TVChrome.thumbWidth, alignment: .leading)
    }

    // MARK: Actions

    private var actionRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassGroup(spacing: 18) {
                HStack(spacing: 24) {
                    roundButton(target?.userData.isResumable == true ? "play.circle.fill" : "play.fill", key: "play") {
                        play(current, fromStart: false)
                    }
                    roundButton("arrow.counterclockwise", key: "restart") { play(current, fromStart: true) }
                    roundButton(showDetail.userData.favorite ? "heart.fill" : "heart", key: "favorite") {
                        Task { await toggleFavorite() }
                    }
                    roundButton(isPlayed ? "checkmark.circle.fill" : "checkmark", key: "played") {
                        Task { await togglePlayed() }
                    }
                    // «Se sammen» with the episode in focus (or the show's next one).
                    roundButton("person.2.fill", key: "party") {
                        Task { await PartySession.shared.start(with: current ?? showDetail.summary) }
                    }
                    Menu {
                        moreItems
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.button)
                    .buttonStyle(TVCircleButtonStyle())
                    .focused($actionFocus, equals: "more")
                    .accessibilityLabel("Mer")
                }
            }
            Text(actionCaption)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .frame(height: 30, alignment: .leading)
                .animation(.easeInOut(duration: 0.2), value: actionCaption)
        }
        .focusSection()
    }

    private func roundButton(_ symbol: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(TVCircleButtonStyle())
        .focused($actionFocus, equals: key)
        .accessibilityLabel(caption(for: key))
    }

    @ViewBuilder
    private var moreItems: some View {
        if let episode = current {
            Button { navigate(.item(episode.id)) } label: { Label("Om episoden", systemImage: "info.circle") }
        }
        if detail.type == .season, let showId = detail.showId {
            Button { navigate(.item(showId)) } label: { Label("Gå til serien", systemImage: "tv") }
        }
        if let season = selectedSeason, detail.type == .show {
            Button { navigate(.item(season.id)) } label: { Label("Åpne \(seasonTitle.lowercased())", systemImage: "square.stack") }
        }
        if model.isAdmin {
            Button { Task { await refreshMetadata() } } label: { Label("Oppdater metadata", systemImage: "arrow.clockwise") }
        }
    }

    private var isPlayed: Bool {
        if let current { return current.userData.played }
        return !episodes.isEmpty && episodes.allSatisfy(\.userData.played)
    }

    private var actionCaption: String {
        guard let key = actionFocus else { return " " }
        return caption(for: key)
    }

    private func caption(for key: String) -> String {
        let code = target.flatMap { TVFormat.dotCode($0) }.map { " " + $0 } ?? ""
        switch key {
        case "play":
            guard let target else { return "Spill av" }
            if target.userData.isResumable, let left = Format.remaining(position: target.userData.position, runtime: target.runtime) {
                return "Fortsett\(code) · \(left)"
            }
            return "Spill av\(code)"
        case "restart": return current == nil ? "Start sesongen på nytt" : "Start\(code) på nytt"
        case "favorite": return showDetail.userData.favorite ? "Fjern serien fra favoritter" : "Legg serien til i favoritter"
        case "party": return "Se sammen"
        case "played":
            let what = current == nil ? "sesongen" : "episoden"
            return isPlayed ? "Merk \(what) som usett" : "Merk \(what) som sett"
        case "more": return "Mer"
        default: return " "
        }
    }

    // MARK: Activity

    private var activityLine: some View {
        HStack(spacing: 16) {
            CurrentProfileAvatar(size: 46)
            Text("Aktivitet fra deg")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
            if let summary = activitySummary {
                Text(summary)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// «Sett 3 av 8 episoder · midt i S1 · E4 · sist sett 12. nov. 2026»
    private var activitySummary: String? {
        guard !episodes.isEmpty else { return nil }
        let seen = episodes.filter(\.userData.played).count
        var parts: [String] = []
        if seen == 0 {
            parts.append("Ingenting sett i \(seasonTitle.lowercased()) ennå")
        } else if seen == episodes.count {
            parts.append("Du har sett hele \(seasonTitle.lowercased())")
        } else {
            parts.append("Sett \(seen) av \(episodes.count) episoder")
        }
        if let resumable = episodes.first(where: \.userData.isResumable), let code = TVFormat.dotCode(resumable) {
            parts.append("midt i \(code)")
        }
        if let last = episodes.compactMap(\.userData.lastPlayedAt).max(), let date = Format.shortDate(last) {
            parts.append("sist sett \(date)")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Loading & actions

    private func selectSeason(_ id: String) {
        guard id != selectedSeasonId else { return }
        current = nil
        episodesLoaded = false
        selectedSeasonId = id
    }

    private func loadSeasons() async {
        let version = model.libraryVersion
        if detail.type == .season {
            selectedSeasonId = detail.id
            if let showId = detail.showId {
                let api = model.api
                async let showRequest = try? api.item(showId)
                async let seasonList = try? api.children(showId)
                show = await showRequest
                seasons = (await seasonList) ?? [detail.summary]
            } else {
                seasons = [detail.summary]
            }
            seasonsStamp.mark(version)
            return
        }
        if let embedded = detail.seasons, !embedded.isEmpty {
            seasons = embedded
        } else {
            // Uten valgt sesong blir det sesongen med neste episode uansett: episodene hentes da samtidig med
            // sesonglisten (`.task` for episodene starter så snart selectedSeasonId er satt).
            if selectedSeasonId == nil, let next = detail.nextUp?.seasonId {
                selectedSeasonId = next
            }
            seasons = (try? await model.api.children(detail.id)) ?? []
        }
        seasonsStamp.mark(version)
        if selectedSeasonId == nil || !seasons.contains(where: { $0.id == selectedSeasonId }) {
            selectedSeasonId = detail.nextUp?.seasonId
                ?? seasons.first(where: { ($0.seasonNumber ?? 0) > 0 })?.id
                ?? seasons.first?.id
        }
    }

    private func loadEpisodes() async {
        guard let seasonId = selectedSeasonId else { return }
        let version = model.libraryVersion
        if let list = try? await model.api.children(seasonId) {
            episodes = list
            if let current, let fresh = list.first(where: { $0.id == current.id }) { self.current = fresh }
            episodesStamp.mark(version)
            episodesStampSeasonId = seasonId
        }
        episodesLoaded = true
    }

    private func play(_ episode: ItemSummary?, fromStart: Bool) {
        let start: Double? = fromStart ? 0 : nil
        if let episode {
            model.play(episode.id, startPosition: start)
        } else if fromStart, let first = episodes.first {
            model.play(first.id, startPosition: 0)
        } else if let next = nextInSeason {
            model.play(next.id, startPosition: start)
        }
    }

    private func togglePlayed() async {
        let id = current?.id ?? selectedSeasonId ?? detail.id
        do {
            _ = try await model.api.setPlayed(id, !isPlayed)
            model.libraryVersion += 1
            onUpdate()
        } catch {
            notice = error.localizedDescription
        }
    }

    private func toggleFavorite() async {
        let target = showDetail
        do {
            let data = try await model.api.setFavorite(target.id, !target.userData.favorite)
            if show != nil { show?.userData = data }
            model.libraryVersion += 1
            onUpdate()
        } catch {
            notice = error.localizedDescription
        }
    }

    private func refreshMetadata() async {
        do {
            _ = try await model.api.refreshMetadata(current?.id ?? detail.id)
            notice = "Metadata er oppdatert."
            onUpdate()
        } catch {
            notice = error.localizedDescription
        }
    }
}

/// 16:9 episode card: still, «✓ E3» tag, progress line, «E3 · Tittel» and runtime under it. Plays on select.
struct TVEpisodeCard: View {
    @Environment(AppModel.self) private var model
    let episode: ItemSummary
    let focusKey: String
    var focus: FocusState<String?>.Binding
    var prefersDefault = false
    var focusNamespace: Namespace.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { model.play(episode.id) } label: {
                ArtworkView(url: model.api.imageURL(episode.landscapeImagePath, width: ImageWidth.thumb), aspectRatio: 16.0 / 9.0,
                            cornerRadius: 16, placeholderSymbol: "play.rectangle")
                    .overlay(alignment: .topTrailing) {
                        TVCardTag(text: episode.episodeNumber.map { "E\($0)" } ?? "Ekstra", checked: episode.userData.played)
                            .padding(12)
                    }
                    .overlay(alignment: .bottom) {
                        if episode.userData.isResumable {
                            ProgressBar(value: episode.userData.progress, height: 6).padding(.horizontal, 16).padding(.bottom, 14)
                        }
                    }
            }
            .buttonStyle(.card)
            .focused(focus, equals: focusKey)
            .tvDefaultFocus(prefersDefault, in: focusNamespace)
            .itemContextMenu(episode)
            VStack(alignment: .leading, spacing: 3) {
                Text(Format.episodeTitle(episode))
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let line = subtitle {
                    Text(line)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: TVChrome.thumbWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var subtitle: String? {
        if episode.userData.isResumable { return Format.remaining(position: episode.userData.position, runtime: episode.runtime) }
        let parts = [Format.runtime(episode.runtime), Format.shortDate(episode.premiereDate)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Small tag in the corner of a card: «Sesong 1» (gold), «✓ E2» (seen) or «E3».
struct TVCardTag: View {
    let text: String
    var checked = false
    var prominent = false

    var body: some View {
        HStack(spacing: 6) {
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 16, weight: .heavy))
            }
            Text(text)
                .font(.plexMono(18, medium: true))
        }
        .foregroundStyle(prominent ? Color.black : Color.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(prominent ? Brand.goldLight : Color.black.opacity(0.62)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(prominent ? 0 : 0.18), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(checked ? "\(text), sett" : text)
    }
}
#endif
