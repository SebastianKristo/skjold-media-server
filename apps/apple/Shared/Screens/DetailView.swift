import SwiftUI

private enum DetailSheet: String, Identifiable {
    case identify, metadata, segments
    var id: String { rawValue }
}

/// Movie / show / season / episode page.
struct DetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL

    let itemId: String

    @State private var detail: ItemDetail?
    @State private var similar: [ItemSummary] = []
    @State private var seasons: [ItemSummary] = []
    @State private var selectedSeasonId: String?
    @State private var episodes: [ItemSummary] = []
    @State private var errorMessage: String?
    @State private var sheet: DetailSheet?
    @State private var downloadTarget: ItemSummary?
    @State private var notice: String?

    var body: some View {
        Group {
            if let detail {
                content(detail)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(detail?.title ?? "")
        .inlineNavigationTitle()
        .task(id: model.libraryVersion) { await load() }
        .task(id: selectedSeasonId) { await loadEpisodes() }
        .sheet(item: $sheet) { kind in
            if let detail {
                NavigationStack {
                    switch kind {
                    case .identify:
                        IdentifySheet(item: detail) { updated in applyUpdated(updated) }
                    case .metadata:
                        MetadataEditSheet(item: detail) { updated in applyUpdated(updated) }
                    case .segments:
                        SegmentEditorSheet(item: detail) { model.libraryVersion += 1 }
                    }
                }
                .tint(Theme.accent)
            }
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
        #if !os(tvOS)
        .confirmationDialog("Velg kvalitet for nedlasting",
                            isPresented: Binding(get: { downloadTarget != nil }, set: { if !$0 { downloadTarget = nil } }),
                            titleVisibility: .visible,
                            presenting: downloadTarget) { target in
            ForEach(model.qualities) { quality in
                Button(quality.label) { startDownload(target, quality: quality.id) }
            }
            Button("Avbryt", role: .cancel) {}
        } message: { target in
            Text(downloadMessage(for: target))
        }
        #endif
    }

    // MARK: Layout

    private var headerHeight: CGFloat {
        #if os(tvOS)
        layout.heroHeight * 0.75
        #else
        layout.heroHeight * 0.78
        #endif
    }

    @ViewBuilder
    private func content(_ d: ItemDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                backdrop(d)
                VStack(alignment: .leading, spacing: 24) {
                    summaryBlock(d)
                        .padding(.horizontal, layout.gutter)

                    if d.type == .show {
                        seasonsSection(d)
                    } else if d.type == .season {
                        episodesSection(season: d.summary)
                    }

                    let credits = d.cast + d.crew
                    Shelf("Skuespillere og team", items: credits) { credit in
                        PersonCircle(personId: credit.personId, name: credit.name, detail: credit.role,
                                     profileUrl: credit.profileUrl, size: layout.castSize)
                    }

                    Shelf("Mer som dette", items: similar) { item in
                        PosterCard(item: item, width: layout.posterWidth)
                    }

                    infoSection(d)
                        .padding(.horizontal, layout.gutter)
                }
                .padding(.bottom, 48)
                .background(Theme.background)
            }
        }
        .coordinateSpace(.named("detailScroll"))
        .skjoldSoftScrollEdge()
        #if os(iOS)
        .ignoresSafeArea(edges: .top)
        #endif
    }

    /// Backdrop with stretch on pull-down and parallax while scrolling; title/logo on top.
    private func backdrop(_ d: ItemDetail) -> some View {
        let path = d.type == .episode ? (d.thumbUrl ?? d.backdropUrl) : (d.backdropUrl ?? d.thumbUrl)
        let height = headerHeight
        return ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                let minY = geo.frame(in: .named("detailScroll")).minY
                RemoteImage(url: model.api.imageURL(path, width: ImageWidth.backdrop), placeholderSymbol: nil)
                    .frame(width: geo.size.width, height: height + max(0, minY))
                    .clipped()
                    .skjoldBackgroundExtension()
                    .offset(y: minY > 0 ? -minY : -minY * 0.35)
            }
            .accessibilityHidden(true)

            LinearGradient(stops: [
                .init(color: Theme.background.opacity(0), location: 0.3),
                .init(color: Theme.background.opacity(0.7), location: 0.72),
                .init(color: Theme.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .accessibilityHidden(true)

            titleBlock(d)
                .padding(.horizontal, layout.gutter)
                .padding(.bottom, 12)
        }
        .frame(height: height)
    }

    @ViewBuilder
    private func titleBlock(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if d.type == .episode || d.type == .season, let show = d.showTitle {
                Button {
                    if let showId = d.showId { navigate(.item(showId)) }
                } label: {
                    Text(show)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                if d.type == .episode, let code = Format.episodeCode(season: d.seasonNumber, episode: d.episodeNumber) {
                    Text(code).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            if let logo = d.logoUrl, d.type == .movie || d.type == .show {
                RemoteImage(url: model.api.imageURL(logo, width: ImageWidth.logo), contentMode: .fit, placeholderSymbol: nil)
                    .frame(maxWidth: min(headerHeight * 0.9, 520), maxHeight: headerHeight * 0.26, alignment: .bottomLeading)
                    .accessibilityLabel(d.title)
            } else {
                Text(d.title)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(3)
            }
        }
    }

    // MARK: Summary (metadata, buttons, overview)

    @ViewBuilder
    private func summaryBlock(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            metadataLine(d)
            actionButtons(d)
            if let tagline = d.tagline, !tagline.isEmpty {
                Text(tagline)
                    .font(.headline)
                    .italic()
                    .foregroundStyle(.secondary)
            }
            if let overview = d.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .frame(maxWidth: 760, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let directors = d.crew.filter { ["director", "regi", "regissør"].contains($0.role.lowercased()) }.map(\.name)
            if !directors.isEmpty {
                Text("Regi: \(directors.joined(separator: ", "))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func metadataLine(_ d: ItemDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let year = d.year { Text(String(year)) }
                if let runtime = Format.runtime(d.runtime), d.type == .movie || d.type == .episode { Text(runtime) }
                if d.type == .show, let count = d.childCount ?? d.seasons?.count, count > 0 {
                    Text(count == 1 ? "1 sesong" : "\(count) sesonger")
                }
                if let rating = Format.rating(d.rating) {
                    Label(rating, systemImage: "star.fill").labelStyle(.titleAndIcon)
                }
                if let age = d.officialRating, !age.isEmpty { MetaPill(text: age) }
                ForEach(d.mediaSources.first?.badges ?? [], id: \.self) { badge in
                    MetaPill(text: badge)
                }
                let genres = d.genres.prefix(3).joined(separator: ", ")
                if !genres.isEmpty {
                    Text(genres)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .scrollClipDisabled()
    }

    private func actionButtons(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            GlassGroup(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        play(d, fromStart: false)
                    } label: {
                        Label(playTitle(d), systemImage: "play.fill")
                            .padding(.horizontal, 8)
                            .frame(minWidth: 120)
                    }
                    .skjoldPrimaryButton()

                    iconButton(d.userData.played ? "checkmark.circle.fill" : "checkmark.circle",
                               label: d.userData.played ? "Marker som usett" : "Marker som sett") {
                        Task { await togglePlayed(d) }
                    }
                    iconButton(d.userData.favorite ? "heart.fill" : "heart",
                               label: d.userData.favorite ? "Fjern fra favoritter" : "Legg til i favoritter") {
                        Task { await toggleFavorite(d) }
                    }
                    #if !os(tvOS)
                    if d.type == .movie || d.type == .episode {
                        downloadButton(d)
                    }
                    if let trailer = d.trailerUrl, let url = URL(string: trailer) {
                        iconButton("play.rectangle", label: "Trailer") { openURL(url) }
                    }
                    #endif
                    moreMenu(d)
                }
                .largeControlSize()
            }

            if let resume = resumeInfo(d) {
                HStack(spacing: 8) {
                    ProgressBar(value: resume.progress)
                        .frame(width: 120)
                    Text(resume.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: 24, minHeight: 24)
        }
        .skjoldSecondaryButton()
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
        .help(label)
    }

    #if !os(tvOS)
    @ViewBuilder
    private func downloadButton(_ d: ItemDetail) -> some View {
        let entry = model.downloads.entry(forItem: d.id)
        Button {
            if entry == nil {
                downloadTarget = d.summary
            } else {
                model.selectedTab = .downloads
            }
        } label: {
            Group {
                if let entry, entry.state == .downloading || entry.state == .preparing {
                    ProgressRing(value: entry.overallProgress).frame(width: 20, height: 20)
                } else {
                    Image(systemName: entry?.state == .completed ? "arrow.down.circle.fill" : "arrow.down.circle")
                }
            }
            .frame(minWidth: 24, minHeight: 24)
        }
        .skjoldSecondaryButton()
        .buttonBorderShape(.circle)
        .accessibilityLabel(entry == nil ? "Last ned" : "Vis nedlasting")
        .help("Last ned")
    }
    #endif

    private func moreMenu(_ d: ItemDetail) -> some View {
        Menu {
            if (d.type == .movie || d.type == .episode), d.userData.isResumable {
                Button { play(d, fromStart: true) } label: { Label("Spill fra start", systemImage: "backward.end.fill") }
            }
            if d.type == .episode, let showId = d.showId {
                Button { navigate(.item(showId)) } label: { Label("Gå til serien", systemImage: "tv") }
            }
            #if !os(tvOS)
            if d.type == .show {
                Button { downloadTarget = d.summary } label: { Label("Last ned hele serien", systemImage: "arrow.down.circle") }
            }
            #endif
            if model.isAdmin {
                Section("Administrator") {
                    if d.type == .movie || d.type == .show {
                        Button { sheet = .identify } label: { Label("Rett treff …", systemImage: "wand.and.stars") }
                    }
                    Button { sheet = .metadata } label: { Label("Rediger metadata …", systemImage: "pencil") }
                    Button { Task { await refreshMetadata(d) } } label: { Label("Oppdater metadata", systemImage: "arrow.clockwise") }
                    if d.type == .movie || d.type == .episode {
                        Button { sheet = .segments } label: { Label("Rediger intro og rulletekst …", systemImage: "timeline.selection") }
                    }
                    if d.type == .show || d.type == .season || d.type == .episode {
                        Button { Task { await detectSegments(d) } } label: { Label("Finn intro automatisk", systemImage: "waveform") }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(minWidth: 24, minHeight: 24)
        }
        .menuStyle(.button)
        .skjoldSecondaryButton()
        .buttonBorderShape(.circle)
        #if !os(tvOS)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel("Flere valg")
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
            return d.userData.isResumable ? "Fortsett" : "Spill av"
        }
    }

    private func resumeInfo(_ d: ItemDetail) -> (progress: Double, text: String)? {
        let source: ItemSummary? = d.type == .show ? d.nextUp : (d.type == .season ? nil : d.summary)
        guard let item = source, item.userData.isResumable else { return nil }
        let text = Format.remaining(position: item.userData.position, runtime: item.runtime) ?? ""
        return (item.userData.progress, text)
    }

    // MARK: Seasons & episodes

    @ViewBuilder
    private func seasonsSection(_ d: ItemDetail) -> some View {
        if !seasons.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Sesonger").font(.title2.weight(.bold))
                    Spacer()
                    #if !os(tvOS)
                    if let season = seasons.first(where: { $0.id == selectedSeasonId }) {
                        Button {
                            downloadTarget = season
                        } label: {
                            Label("Last ned sesong", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                    #endif
                }
                .padding(.horizontal, layout.gutter)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(seasons) { season in
                            FilterChip(title: season.title, systemImage: nil, isOn: season.id == selectedSeasonId) {
                                selectedSeasonId = season.id
                            }
                        }
                    }
                    .padding(.horizontal, layout.gutter)
                    #if os(tvOS)
                    .padding(.vertical, 20)
                    #endif
                }
                .scrollClipDisabled()
                #if os(tvOS)
                .focusSection()
                #endif

                episodeList
            }
        }
    }

    @ViewBuilder
    private func episodesSection(season: ItemSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Episoder").font(.title2.weight(.bold))
                Spacer()
                #if !os(tvOS)
                Button {
                    downloadTarget = season
                } label: {
                    Label("Last ned sesong", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
                #endif
            }
            .padding(.horizontal, layout.gutter)
            episodeList
        }
    }

    @ViewBuilder
    private var episodeList: some View {
        if episodes.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else {
            #if os(tvOS)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: layout.cardSpacing) {
                    ForEach(episodes) { episode in
                        MediaCard(action: .perform({ model.play(episode.id) })) {
                            ArtworkView(url: model.api.imageURL(episode.thumbUrl ?? episode.backdropUrl, width: ImageWidth.thumb),
                                        aspectRatio: 16.0 / 9.0, placeholderSymbol: "play.rectangle")
                                .overlay(alignment: .bottom) {
                                    if episode.userData.isResumable {
                                        ProgressBar(value: episode.userData.progress).padding(10)
                                    }
                                }
                                .overlay(alignment: .topTrailing) { PlayedBadge(item: episode).padding(8) }
                        } caption: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(episode.episodeNumber.map { "\($0). " } ?? "")\(episode.title)")
                                    .font(.headline)
                                    .lineLimit(1)
                                if let runtime = Format.runtime(episode.runtime) {
                                    Text(runtime).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(width: layout.episodeThumbWidth)
                        .itemContextMenu(episode)
                    }
                }
                .padding(.horizontal, layout.gutter)
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            .focusSection()
            #else
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(episodes) { episode in
                    EpisodeRow(item: episode) { downloadTarget = episode }
                    if episode.id != episodes.last?.id {
                        Divider().padding(.leading, layout.episodeThumbWidth + 14)
                    }
                }
            }
            .padding(.horizontal, layout.gutter)
            #endif
        }
    }

    // MARK: Info

    @ViewBuilder
    private func infoSection(_ d: ItemDetail) -> some View {
        let rows = infoRows(d)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Informasjon").font(.title2.weight(.bold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .topLeading)],
                          alignment: .leading, spacing: 14) {
                    ForEach(rows) { row in
                        InfoRow(title: row.title, value: row.value)
                    }
                }
            }
        }
    }

    private struct InfoItem: Identifiable {
        let title: String
        let value: String
        var id: String { title }
    }

    private func infoRows(_ d: ItemDetail) -> [InfoItem] {
        var rows: [InfoItem] = []
        if let original = d.originalTitle, !original.isEmpty, original != d.title { rows.append(InfoItem(title: "Originaltittel", value: original)) }
        if let date = Format.date(d.premiereDate) { rows.append(InfoItem(title: "Premiere", value: date)) }
        if !d.studios.isEmpty { rows.append(InfoItem(title: "Studio", value: d.studios.prefix(3).joined(separator: ", "))) }
        if let status = d.status, !status.isEmpty {
            rows.append(InfoItem(title: "Status", value: status == "Ended" ? "Avsluttet" : (status == "Returning Series" ? "Pågående" : status)))
        }
        if !d.genres.isEmpty { rows.append(InfoItem(title: "Sjangre", value: d.genres.joined(separator: ", "))) }
        if let source = d.mediaSources.first {
            var parts = [source.container.uppercased()]
            if let video = source.video { parts.append("\(video.width)×\(video.height) \(video.codec.uppercased())") }
            if source.size > 0 { parts.append(Format.bytes(source.size)) }
            rows.append(InfoItem(title: "Fil", value: parts.joined(separator: " · ")))
            let audio = source.audioTracks.map { Lang.name($0.language) }
            if !audio.isEmpty { rows.append(InfoItem(title: "Lyd", value: audio.uniqued().joined(separator: ", "))) }
            let subs = source.subtitleTracks.map { Lang.name($0.language) }
            if !subs.isEmpty { rows.append(InfoItem(title: "Undertekster", value: subs.uniqued().joined(separator: ", "))) }
        }
        return rows
    }

    // MARK: Actions

    private func load() async {
        do {
            let d = try await model.api.item(itemId)
            detail = d
            errorMessage = nil
            if d.type == .show {
                if let embedded = d.seasons, !embedded.isEmpty {
                    seasons = embedded
                } else {
                    seasons = (try? await model.api.children(d.id)) ?? []
                }
                if selectedSeasonId == nil || !seasons.contains(where: { $0.id == selectedSeasonId }) {
                    selectedSeasonId = d.nextUp?.seasonId
                        ?? seasons.first(where: { ($0.seasonNumber ?? 0) > 0 })?.id
                        ?? seasons.first?.id
                } else {
                    await loadEpisodes()
                }
            } else if d.type == .season {
                episodes = (try? await model.api.children(d.id)) ?? []
            }
            if d.type == .movie || d.type == .show {
                similar = (try? await model.api.similar(d.id)) ?? []
            }
        } catch is CancellationError {
        } catch {
            #if !os(tvOS)
            if detail == nil, let offline = model.downloads.entry(forItem: itemId)?.detail {
                detail = offline
                return
            }
            #endif
            if detail == nil { errorMessage = error.localizedDescription }
        }
    }

    private func loadEpisodes() async {
        guard let seasonId = selectedSeasonId else { return }
        if let list = try? await model.api.children(seasonId) {
            episodes = list
        }
    }

    private func play(_ d: ItemDetail, fromStart: Bool) {
        let start: Double? = fromStart ? 0 : nil
        switch d.type {
        case .show:
            if let next = d.nextUp {
                model.play(next.id, startPosition: start)
            } else if let first = episodes.first {
                model.play(first.id, startPosition: start)
            }
        case .season:
            if let next = episodes.first(where: { !$0.userData.played }) ?? episodes.first {
                model.play(next.id, startPosition: start)
            }
        default:
            model.play(d.id, startPosition: start)
        }
    }

    private func togglePlayed(_ d: ItemDetail) async {
        do {
            let data = try await model.api.setPlayed(d.id, !d.userData.played)
            detail?.userData = data
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func toggleFavorite(_ d: ItemDetail) async {
        do {
            let data = try await model.api.setFavorite(d.id, !d.userData.favorite)
            detail?.userData = data
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func refreshMetadata(_ d: ItemDetail) async {
        do {
            let updated = try await model.api.refreshMetadata(d.id)
            applyUpdated(updated)
            notice = "Metadata er oppdatert."
        } catch {
            notice = error.localizedDescription
        }
    }

    private func detectSegments(_ d: ItemDetail) async {
        do {
            try await model.api.detectSegments(d.id)
            notice = "Søk etter intro og rulletekst er startet på serveren."
        } catch {
            notice = error.localizedDescription
        }
    }

    private func applyUpdated(_ updated: ItemDetail) {
        invalidateArtwork(of: updated)
        detail = updated
        model.libraryVersion += 1
    }

    private func invalidateArtwork(of d: ItemDetail) {
        let api = model.api
        let pairs: [(String?, Int)] = [
            (d.posterUrl, ImageWidth.poster), (d.backdropUrl, ImageWidth.backdrop),
            (d.thumbUrl, ImageWidth.thumb), (d.logoUrl, ImageWidth.logo),
            (d.posterUrl, ImageWidth.thumb), (d.backdropUrl, ImageWidth.thumb),
        ]
        ImagePipeline.shared.invalidate(pairs.compactMap { api.imageURL($0.0, width: $0.1) })
    }

    #if !os(tvOS)
    private func downloadMessage(for target: ItemSummary) -> String {
        switch target.type {
        case .show: "Alle episoder av «\(target.title)» lastes ned."
        case .season: "Alle episoder i \(target.title.lowercased()) lastes ned."
        default: target.cardSubtitle.map { "\(target.cardTitle) – \($0)" } ?? target.title
        }
    }

    private func startDownload(_ target: ItemSummary, quality: String) {
        Task {
            do {
                try await model.downloads.download(target, quality: quality)
                notice = target.type == .show || target.type == .season
                    ? "Episodene er lagt i nedlastingskøen."
                    : "«\(target.title)» er lagt i nedlastingskøen."
            } catch {
                notice = error.localizedDescription
            }
        }
    }
    #endif
}
