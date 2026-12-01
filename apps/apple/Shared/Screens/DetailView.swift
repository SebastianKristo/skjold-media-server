import SwiftUI

private enum DetailSheet: String, Identifiable {
    case identify, metadata, segments
    var id: String { rawValue }
}

/// Movie / show / season / episode page.
/// Layout: page tinted with the artwork's colour, backdrop on the right fading into it, logo + switcher
/// ("Sesong 3 ⌄"), meta line, white play capsule + labelled round buttons, overview, technical table,
/// cast circles, episode list, more like this.
struct DetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    @State private var tint: Color?
    @State private var showSeasonPicker = false
    @State private var pickerSeasons: [ItemSummary] = []
    @State private var overviewExpanded = false
    /// iPad: «Rolleliste og stab ›» åpner hele listen i et ark.
    @State private var showCredits = false
    /// nil = automatic (preferences), "" = off, otherwise a subtitle track id.
    @State private var subtitleChoice: String?

    private var compact: Bool { layout.gutter <= 16 }
    /// iPad: marg 48 som Hjem (PhoneMetrics.gutter), ellers plattformens.
    private var gutter: CGFloat {
        #if os(iOS)
        pad ? PhoneMetrics.gutter : layout.gutter
        #else
        layout.gutter
        #endif
    }
    /// iPad (regular width): oppsettet og målene fra eierens skjermbilder av Plex på samme iPad (1.12.2026) –
    /// logo, metalinje, vurderinger, avspilling og runde knapper på samme rad, sesongene som plakatrad, «Rolleliste og
    /// stab ›» og «Mer som dette» med de samme kortene som Hjem. Cast-knappen står oppe til høyre.
    private var pad: Bool {
        #if os(iOS)
        !compact
        #else
        false
        #endif
    }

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
        .background(pageBackground)
        .environment(\.colorScheme, .dark)
        .navigationTitle(pad ? "" : (detail?.title ?? ""))
        .inlineNavigationTitle()
        #if os(iOS)
        .toolbar(pad ? .hidden : .automatic, for: .tabBar)
        // iPad: bare tilbakeknappen og Cast øverst, som i Plex (sidepanelknappen skjules der systemet lar oss)
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            if pad, CastManager.shared.isSupported {
                ToolbarItem(placement: .topBarTrailing) {
                    CastButton(tint: .white).frame(width: 28, height: 28)
                }
            }
        }
        #endif
        .task(id: model.libraryVersion) { await load() }
        .task(id: selectedSeasonId) { await loadEpisodes() }
        .task(id: detail?.backdropUrl ?? detail?.posterUrl) {
            guard let d = detail else { return }
            let url = model.api.imageURL(d.backdropUrl ?? d.posterUrl, width: ImageWidth.thumb)
            let color = await ArtworkTint.color(for: url)
            withAnimation(.easeInOut(duration: 0.6)) { tint = color }
        }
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
        .sheet(isPresented: $showSeasonPicker) {
            if let d = detail {
                SeasonPickerSheet(
                    showTitle: d.type == .show ? d.title : (d.showTitle ?? d.title),
                    seasons: d.type == .show ? seasons : pickerSeasons,
                    selectedId: d.type == .show ? selectedSeasonId : (d.type == .season ? d.id : d.seasonId),
                    showGoToShow: d.type != .show,
                    onSelect: { season in
                        if d.type == .show { selectedSeasonId = season.id } else { navigate(.item(season.id)) }
                    },
                    onGoToShow: { if let showId = d.showId { navigate(.item(showId)) } }
                )
                .environment(model)
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showCredits) {
            if let d = detail {
                CreditsListSheet(title: d.title, crew: d.creditGroups.crew, cast: d.creditGroups.cast) { personId in
                    showCredits = false
                    navigate(.person(personId))
                }
                .environment(model)
            }
        }
        #endif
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

    // MARK: Background

    private var pageBackground: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.06)
            if let tint {
                LinearGradient(stops: [
                    .init(color: tint, location: 0),
                    .init(color: tint.opacity(0.85), location: 0.45),
                    .init(color: Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.4), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: Layout

    private var artHeight: CGFloat {
        #if os(tvOS)
        layout.heroHeight * 0.8
        #else
        compact ? 330 : (pad ? 560 : layout.heroHeight * 0.92)
        #endif
    }

    @ViewBuilder
    private func content(_ d: ItemDetail) -> some View {
        ScrollView {
            // iPad: 37 mellom seksjonene, som på Hjem
            VStack(alignment: .leading, spacing: pad ? 37 : 34) {
                header(d)

                // Bare når det finnes omtale eller regi/manus: en tom blokk ga to mellomrom og et stort tomrom
                // mellom knappene og «Video» (episoder uten omtale). På iPad står omtalen i toppen (padHeader).
                if !pad, !(d.overview ?? "").isEmpty || !d.crewLines.isEmpty {
                    overviewBlock(d)
                        .padding(.horizontal, gutter)
                }

                if d.type == .movie || d.type == .episode, let source = d.mediaSources.first {
                    techTable(d, source: source)
                        .padding(.horizontal, gutter)
                }

                // Episodes: the show's regulars first, then the episode's guest stars («Tuco (gjest)»)
                if pad, d.type == .show, !seasons.isEmpty {
                    seasonsRow(d)
                }

                // Regi, skapt av og manus først, så skuespillerne (CreditShelf)
                let credits = d.creditGroups
                if pad {
                    padCreditsRow(crew: credits.crew, cast: credits.cast)
                } else {
                    CreditShelf("Skuespillere og team", crew: credits.crew, cast: credits.cast, portrait: layout.castSize) { credit in
                        PersonCircle(personId: credit.personId, name: credit.name, detail: credit.displayRole,
                                     profileUrl: credit.profileUrl, size: layout.castSize)
                    }
                }

                if d.type == .season || (d.type == .show && !pad) {
                    episodesSection(d)
                }

                #if !os(tvOS)
                // «Manglende episoder» from Sonarr (docs/ARR.md) for the selected season.
                if d.type == .show, model.canRequestDownloads, let tvdbId = d.externalIds?.tvdb {
                    MissingEpisodesSection(tvdbId: tvdbId,
                                           seasonNumber: seasons.first(where: { $0.id == selectedSeasonId })?.seasonNumber)
                }
                #endif

                if pad {
                    #if os(iOS)
                    if !similar.isEmpty { PadRow(title: "Mer som dette", items: similar) }
                    #endif
                } else {
                    Shelf("Mer som dette", items: similar) { item in
                        PosterCard(item: item, width: layout.posterWidth)
                    }
                }

                infoSection(d)
                    .padding(.horizontal, gutter)
            }
            .padding(.bottom, 60)
        }
        .skjoldSoftScrollEdge()
        #if os(iOS)
        .ignoresSafeArea(edges: .top)
        // iPad: samme marg (48) som Hjem og plakatradene, også i seksjonene som leser layout.gutter
        .environment(\.layout, pad ? padLayout : layout)
        #endif
    }

    #if os(iOS)
    private var padLayout: LayoutMetrics {
        var metrics = layout
        metrics.gutter = gutter
        return metrics
    }
    #endif

    // MARK: Header

    /// AnyView: holder typen til detaljsiden grunn (se `actions`).
    private func header(_ d: ItemDetail) -> AnyView {
        if pad {
            AnyView(padHeader(d))
        } else {
            AnyView(standardHeader(d))
        }
    }

    private func standardHeader(_ d: ItemDetail) -> some View {
        // Høyden følger innholdet (tittel, knapper), ikke bildet: bildet ligger bak og toner ut under teksten.
        // Før satte bildet høyden, så det ble et stort tomrom mellom knappene og omtalen på iPad og Mac.
        // Title, meta and buttons rise in once, a few tens of milliseconds apart (Motion.swift).
        VStack(alignment: .leading, spacing: 16) {
            titleView(d)
                .skjoldAppear()
            switcher(d)
                .skjoldAppear(delay: 0.04)
            metaLine(d)
                .skjoldAppear(delay: 0.07)
            ratingLine(d)
                .skjoldAppear(delay: 0.1)
            actions(d)
                .padding(.top, 8)
                .skjoldAppear(delay: 0.13)
        }
        .padding(.horizontal, gutter)
        .padding(.top, compact ? artHeight * 0.52 : artHeight * 0.24)
        .frame(maxWidth: compact ? .infinity : 900, alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: compact ? artHeight : 0, alignment: .topLeading)
        .background(alignment: .top) {
            AnyView(artwork(d))
                .allowsHitTesting(false)
        }
    }

    // MARK: iPad header (Plex-målene)

    /// Mål (pt) fra eierens skjermbilder av Plex på samme iPad (2000 px ≈ 1180 pt): logoen venstrestilt ved margen,
    /// høyst 242 × 128 med bunnen ca. 300 fra toppen av skjermen; metalinjen 12 under; vurderingene ca. 31 under
    /// metalinjen (senter til senter); avspilling og runde knapper på samme rad; omtalen 28 under etikettene.
    private enum PadMetrics {
        static let logoWidth: CGFloat = 242
        static let logoHeight: CGFloat = 128
        static let logoBottom: CGFloat = 300
        static let playWidth: CGFloat = 231
        static let playHeight: CGFloat = 38
        static let circle: CGFloat = 40
        /// Senter til senter mellom de runde knappene (hver knapp er så bred, med sirkelen i midten).
        static let slot: CGFloat = 72
        /// 32 fra avspillingsknappen til den første sirkelen.
        static let playToCircle: CGFloat = 32
        static let overviewWidth: CGFloat = 667
    }

    private func padHeader(_ d: ItemDetail) -> some View {
        // Hver del er AnyView, så typen til hele toppen holdes grunn (se `actions`)
        VStack(alignment: .leading, spacing: 0) {
            AnyView(padTitle(d))
                .skjoldAppear()
            // Sesong- og episodesider beholder velgeren («Sesong 2 ⌄»); seriesiden viser sesongene som en rad
            if d.type == .season || d.type == .episode {
                AnyView(switcher(d))
                    .padding(.top, 12)
                    .skjoldAppear(delay: 0.04)
            }
            AnyView(metaLine(d))
                .padding(.top, 12)
                .skjoldAppear(delay: 0.07)
            AnyView(padRatings(d))
                .padding(.top, 10)
                .skjoldAppear(delay: 0.1)
            actions(d)
                .padding(.top, 28)
                .skjoldAppear(delay: 0.13)
            if !(d.overview ?? "").isEmpty || !d.crewLines.isEmpty {
                AnyView(overviewBlock(d))
                    .padding(.top, 28)
                    .skjoldAppear(delay: 0.16)
            }
        }
        .padding(.horizontal, gutter)
        .padding(.top, PadMetrics.logoBottom - PadMetrics.logoHeight)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(alignment: .top) {
            artwork(d)
                .allowsHitTesting(false)
        }
    }

    /// Logoen i en fast ramme (242 × 128) med bunnen mot venstre, så bunnen alltid står på samme høyde.
    @ViewBuilder
    private func padTitle(_ d: ItemDetail) -> some View {
        if let logo = d.logoUrl {
            RemoteImage(url: model.api.imageURL(logo, width: ImageWidth.logo), contentMode: .fit, placeholderSymbol: nil)
                .frame(maxWidth: PadMetrics.logoWidth, maxHeight: PadMetrics.logoHeight, alignment: .bottomLeading)
                .frame(width: PadMetrics.logoWidth, height: PadMetrics.logoHeight, alignment: .bottomLeading)
                .accessibilityLabel(d.showTitle ?? d.title)
        } else {
            Text(d.type == .episode || d.type == .season ? (d.showTitle ?? d.title) : d.title)
                .font(.sora(44, .semibold, relativeTo: .largeTitle))
                .tracking(-0.6)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.35), radius: 10)
                .frame(maxWidth: 560, minHeight: PadMetrics.logoHeight, alignment: .bottomLeading)
        }
    }

    /// Backdrop pinned top-right, fading into the tinted page to the left and bottom.
    private func artwork(_ d: ItemDetail) -> some View {
        let path = d.backdropUrl ?? d.thumbUrl
        // Color.clear sets the size; the fill image is only an overlay, so a wide backdrop can never make the
        // header (and with it the whole page) wider than the screen.
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: artHeight)
            // Fades in when loaded and cross-fades if the artwork changes (e.g. after «Rett treff»).
            .overlay { RemoteImage(url: model.api.imageURL(path, width: ImageWidth.backdrop), placeholderSymbol: nil, fadeDuration: 0.45) }
            .clipped()
            // iPad: bildet fyller toppen bak logoen (som Plex) og dempes bare litt mot venstre
            .mask {
                LinearGradient(stops: [
                    .init(color: .black.opacity(compact ? 1 : (pad ? 0.45 : 0)), location: 0),
                    .init(color: .black, location: compact ? 0.0 : (pad ? 0.55 : 0.45)),
                ], startPoint: .leading, endPoint: .trailing)
            }
            .mask {
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.55),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .skjoldBackgroundExtension()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func titleView(_ d: ItemDetail) -> some View {
        if let logo = d.logoUrl {
            RemoteImage(url: model.api.imageURL(logo, width: ImageWidth.logo), contentMode: .fit, placeholderSymbol: nil)
                .frame(maxWidth: compact ? 260 : (pad ? 480 : 460), maxHeight: compact ? 110 : (pad ? 150 : 190), alignment: .bottomLeading)
                .accessibilityLabel(d.showTitle ?? d.title)
        } else {
            Text(d.type == .episode || d.type == .season ? (d.showTitle ?? d.title) : d.title)
                .font(.system(size: compact ? 36 : 52, weight: .heavy))
                .tracking(-0.8)
                .lineLimit(3)
                .shadow(color: .black.opacity(0.35), radius: 10)
        }
    }

    /// "Sesong 3 ⌄" on shows/seasons, the episode title "⌄" on episodes – opens the season list.
    @ViewBuilder
    private func switcher(_ d: ItemDetail) -> some View {
        let label: String? = {
            switch d.type {
            case .show: return seasons.first(where: { $0.id == selectedSeasonId })?.title
            case .season, .episode: return d.title
            case .movie: return d.tagline
            default: return nil
            }
        }()
        if let label, !label.isEmpty {
            if d.type == .movie {
                Text(label)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                Button {
                    Task { await openSeasonPicker(d) }
                } label: {
                    HStack(spacing: 8) {
                        Text(label)
                            .font(.system(size: compact ? 24 : (pad ? 24 : 30), weight: pad ? .semibold : .bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if d.type != .show || seasons.count > 1 {
                            Image(systemName: "chevron.down")
                                .font(.system(size: compact ? 16 : 19, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(d.type == .show && seasons.count <= 1)
                .accessibilityHint("Velg sesong")
            }
        }
    }

    private func metaLine(_ d: ItemDetail) -> some View {
        HStack(spacing: 14) {
            switch d.type {
            case .episode:
                // Phones: «S1 · E3 · 20. nov. 2026 · 52m» (the full «Sesong 1 · Episode 3» is under Informasjon)
                if let se = compact ? Format.episodeCode(season: d.seasonNumber, episode: d.episodeNumber) : d.summary.seasonEpisodeText {
                    Text(se)
                }
                if let date = compact ? Format.shortDate(d.premiereDate) : Format.date(d.premiereDate) {
                    Text(date).accessibilityLabel("Sendt \(date)")
                }
                if let runtime = compact ? Format.compactRuntime(d.runtime) : Format.runtime(d.runtime) { Text(runtime) }
            case .movie:
                if let year = d.year { Text(String(year)) }
                if let runtime = Format.compactRuntime(d.runtime) { Text(runtime) }
            case .show:
                if let year = d.year { Text(String(year)) }
                // iPad: «2018  60m  Drama, Crime  TV-14» – antallet sesonger står over sesongraden
                if pad {
                    if let runtime = Format.compactRuntime(d.runtime) { Text(runtime) }
                } else if let count = d.childCount ?? d.seasons?.count, count > 0 {
                    Text(count == 1 ? "1 sesong" : "\(count) sesonger")
                }
            case .season:
                if let year = d.year { Text(String(year)) }
                if let count = d.childCount, count > 0 { Text("\(count) episoder") }
            default:
                EmptyView()
            }
            if pad, d.type == .movie || d.type == .show, !d.genres.isEmpty {
                Text(d.genres.prefix(2).joined(separator: ", ")).lineLimit(1)
            }
            if let age = d.officialRating, !age.isEmpty {
                if pad {
                    // Kapsel med tynn ramme, ca. 24 pt høy, tekst 14 semibold
                    Text(age)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                } else {
                    Text(age)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.55), lineWidth: 1))
                }
            }
            // iPad viser kvaliteten i tabellen under (filmer og episoder), ikke i metalinjen
            if !pad {
                ForEach((d.mediaSources.first?.badges ?? []).prefix(2), id: \.self) { badge in
                    MetaPill(text: badge)
                }
            }
        }
        .font(pad ? .system(size: 14, weight: .regular) : .body.weight(.medium))
        .foregroundStyle(.white.opacity(pad ? 1 : 0.9))
    }

    /// «★ 7,3» glass chip (movies, shows, seasons and episodes) + genres.
    @ViewBuilder
    private func ratingLine(_ d: ItemDetail) -> some View {
        if pad {
            padRatings(d)
        } else {
            standardRatingLine(d)
        }
    }

    /// iPad: «★ TMDB 7,9» og «Kritikere 75 %» på egen linje, ikon + verdi uten pille, 14 pt (egne ikoner –
    /// ingen logoer fra andre).
    @ViewBuilder
    private func padRatings(_ d: ItemDetail) -> some View {
        let rating = Format.rating(d.rating)
        let critics = d.summary.criticRating.map { "\(Int($0.rounded())) %" }
        if rating != nil || critics != nil {
            HStack(spacing: 22) {
                if let rating {
                    ratingItem(label: "TMDB", value: rating, symbol: "star.fill")
                        .accessibilityLabel("Vurdering \(rating) av 10")
                }
                if let critics {
                    ratingItem(label: "Kritikere", value: critics, symbol: "person.2.fill")
                        .accessibilityLabel("Kritikere \(critics)")
                }
            }
        }
    }

    private func ratingItem(label: String, value: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(label)
                .foregroundStyle(.white.opacity(0.7))
            Text(value)
                .foregroundStyle(.white)
                .monospacedDigit()
        }
        .font(.system(size: 14, weight: .regular))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func standardRatingLine(_ d: ItemDetail) -> some View {
        let rating = Format.rating(d.rating)
        if rating != nil || !d.genres.isEmpty {
            HStack(spacing: 12) {
                if let rating {
                    HStack(spacing: 5) {
                        Image(systemName: "star.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                        Text(rating).font(.body.weight(.semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.08))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Vurdering \(rating) av 10")
                }
                if !d.genres.isEmpty {
                    Text(d.genres.prefix(3).joined(separator: ", "))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: Actions row

    /// Typen slettes (AnyView): med tre oppsett i ViewThatFits, der hvert har alle knappene, ble den generiske typen så dyp
    /// at iPad-en gikk tom for stakk da den skulle bygges (TestFlight-krasj 1.12.2026, EXC_BAD_ACCESS i Swift-demangleren).
    private func actions(_ d: ItemDetail) -> AnyView {
        AnyView(actionsContent(d))
    }

    @ViewBuilder
    private func actionsContent(_ d: ItemDetail) -> some View {
        if compact {
            AnyView(VStack(alignment: .leading, spacing: 18) {
                playColumn(d)
                HStack(alignment: .top, spacing: 0) { actionIcons(d) }
                    .frame(maxWidth: .infinity)
            })
        } else if pad {
            // iPad (Plex): avspillingsknappen og de runde knappene på samme rad, 32 fra knappen til første sirkel.
            // Er det ikke plass (portrett, sidepanelet åpent), står knappen over de runde knappene.
            let firstCircleInset = (PadMetrics.slot - PadMetrics.circle) / 2
            ViewThatFits(in: .horizontal) {
                AnyView(HStack(alignment: .top, spacing: PadMetrics.playToCircle - firstCircleInset) {
                    playButton(d)
                        .frame(height: PadMetrics.circle)
                    HStack(alignment: .top, spacing: 0) { actionIcons(d) }
                })
                AnyView(VStack(alignment: .leading, spacing: 20) {
                    playButton(d)
                    HStack(alignment: .top, spacing: 0) { actionIcons(d) }
                        .padding(.leading, -firstCircleInset)
                })
                AnyView(VStack(alignment: .leading, spacing: 20) {
                    playButton(d)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 0) { actionIcons(d) }
                    }
                    .scrollClipDisabled()
                    .padding(.leading, -firstCircleInset)
                })
            }
        } else {
            // Med sidepanelet åpent på iPad (eller et smalt vindu) er det ikke plass til alt på én linje: da står
            // knappen alene over de runde knappene, og blir det fortsatt for trangt, kan de rulles sidelengs.
            ViewThatFits(in: .horizontal) {
                AnyView(HStack(alignment: .top, spacing: pad ? 18 : 26) {
                    playColumn(d).frame(width: pad ? 340 : 300)
                    actionIcons(d)
                })
                AnyView(VStack(alignment: .leading, spacing: 18) {
                    playColumn(d).frame(width: pad ? 340 : 300)
                    HStack(alignment: .top, spacing: pad ? 14 : 22) { actionIcons(d) }
                })
                AnyView(VStack(alignment: .leading, spacing: 18) {
                    playColumn(d).frame(maxWidth: pad ? 340 : 300)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: pad ? 14 : 22) { actionIcons(d) }
                    }
                    .scrollClipDisabled()
                })
            }
        }
    }

    private func playColumn(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            playButton(d)
            if !pad, let resume = resumeInfo(d) {
                HStack(spacing: 10) {
                    ProgressBar(value: resume.progress).frame(width: 110)
                    Text(resume.text).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }

    @ViewBuilder
    private func playButton(_ d: ItemDetail) -> some View {
        #if os(tvOS)
        Button { play(d, fromStart: false) } label: {
            Label(playTitle(d), systemImage: "play.fill").frame(maxWidth: .infinity)
        }
        .skjoldPrimaryButton()
        #else
        if pad {
            padPlayButton(d)
        } else {
            Button { play(d, fromStart: false) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                    Text(playTitle(d))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 18)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Capsule().fill(Color.white))
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
        }
        #endif
    }

    #if !os(tvOS)
    /// iPad: hvit kapsel, 231 × 38, tekst 17 semibold svart. «Gjenoppta S9 E2 • 38 min igjen» med fremdriftsring,
    /// ellers ▶ «Spill av S1:E1». Lengre tekst gjør knappen bredere i stedet for å kutte den.
    private func padPlayButton(_ d: ItemDetail) -> some View {
        let resume = resumeInfo(d)
        return Button { play(d, fromStart: false) } label: {
            HStack(spacing: 9) {
                if let resume {
                    ResumeRing(progress: resume.progress, size: 18)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                }
                Text(padPlayTitle(d, remaining: resume?.text))
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .frame(minWidth: PadMetrics.playWidth)
            .frame(height: PadMetrics.playHeight)
            .background(Capsule().fill(Color.white))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .fixedSize()
    }

    /// «Gjenoppta S9 E2 • 38 min igjen», «Gjenoppta • 38 min igjen», «Spill av S1:E1» eller «Spill av».
    private func padPlayTitle(_ d: ItemDetail, remaining: String?) -> String {
        let next: ItemSummary? = d.type == .show ? d.nextUp : nil
        if let remaining {
            var title = "Gjenoppta"
            if let next, let s = next.seasonNumber, let e = next.episodeNumber { title += " S\(s) E\(e)" }
            return remaining.isEmpty ? title : title + " • " + remaining
        }
        if d.type == .show {
            let target = next ?? episodes.first
            if let code = Format.episodeCode(season: target?.seasonNumber, episode: target?.episodeNumber) {
                return "Spill av " + code
            }
        }
        return "Spill av"
    }
    #endif

    @ViewBuilder
    private func actionIcons(_ d: ItemDetail) -> some View {
        if pad, resumeInfo(d) != nil {
            labeledButton("arrow.counterclockwise", label: "Start på nytt") { play(d, fromStart: true) }
        }
        labeledButton(d.userData.favorite ? "heart.fill" : "heart",
                      label: d.userData.favorite ? "Fjern favoritt" : "Favoritt") {
            Task { await toggleFavorite(d) }
        }
        labeledButton(d.userData.played ? "checkmark.circle.fill" : "checkmark.circle",
                      label: d.userData.played ? "Merk som usett" : "Merk som sett") {
            Task { await togglePlayed(d) }
        }
        // iPad: Trailer, Cast, Last ned (rekkefølgen i Plex); ellers Cast, Last ned, Trailer som før
        #if !os(tvOS)
        if pad, let trailer = d.trailerUrl, let url = URL(string: trailer) {
            labeledButton("play.rectangle", label: "Trailer") { openURL(url) }
        }
        #endif
        #if os(iOS)
        if CastManager.shared.isSupported, d.type == .movie || d.type == .episode || d.type == .show || d.type == .season {
            CastActionButton(compact: compact, circle: actionCircleSize, labelWidth: captionWidth, pad: pad)
        }
        #endif
        #if !os(tvOS)
        downloadAction(d)
        if !pad, let trailer = d.trailerUrl, let url = URL(string: trailer) {
            labeledButton("play.rectangle", label: "Trailer") { openURL(url) }
        }
        #endif
        #if os(tvOS)
        Menu {
            moreMenuItems(d)
        } label: {
            labeledIcon("ellipsis", label: "Mer")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Flere valg")
        #else
        // Bare sirkelen er menyen, teksten står under den (som de andre knappene). Med hele etiketten i menyen
        // ble glasset på iPad 26 løftet og forstørret over teksten («Mer» havnet inni en stor boble).
        VStack(spacing: captionSpacing) {
            Menu {
                moreMenuItems(d)
            } label: {
                actionCircle("ellipsis", interactive: false)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("Flere valg")
            actionCaption("Mer")
                .accessibilityHidden(true)
        }
        .frame(maxWidth: compact ? .infinity : nil)
        #endif
    }

    private func labeledButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { labeledIcon(symbol, label: label) }
            #if os(tvOS)
            .buttonStyle(.borderless)
            #else
            .buttonStyle(PressScaleStyle())
            #endif
            .accessibilityLabel(label)
    }

    private func labeledIcon(_ symbol: String, label: String) -> some View {
        VStack(spacing: captionSpacing) {
            actionCircle(symbol)
            actionCaption(label)
        }
        .frame(maxWidth: compact ? .infinity : nil)
        .contentShape(Rectangle())
    }

    /// Størrelsen på de runde knappene (også Cast-knappen, så alle står på samme linje).
    /// iPad: 40 pt, 72 fra senter til senter (knappen er like bred som avstanden), 10 ned til teksten.
    private var actionCircleSize: CGFloat { pad ? PadMetrics.circle : 52 }
    private var captionWidth: CGFloat { compact ? 70 : (pad ? PadMetrics.slot : 92) }
    private var captionSpacing: CGFloat { pad ? 10 : 8 }

    private func actionCircle(_ symbol: String, interactive: Bool = true) -> some View {
        Image(systemName: symbol)
            .font(.system(size: pad ? 18 : 21, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            // Favoritt / sett / lastet ned: a small bounce when the state flips (not with Reduce Motion).
            .symbolEffect(.bounce, value: reduceMotion ? "" : symbol)
            .foregroundStyle(.white)
            .frame(width: actionCircleSize, height: actionCircleSize)
            // iPad: mørk gjennomsiktig fyll (Plex), ellers lyst glass
            .skjoldGlass(.clear, in: Circle(), tint: pad ? Color.black.opacity(0.35) : Color.white.opacity(0.10), interactive: interactive)
    }

    private func actionCaption(_ label: String) -> some View {
        Text(label)
            .font(pad ? .system(size: 13, weight: .regular) : .caption.weight(.medium))
            .foregroundStyle(.white.opacity(pad ? 0.6 : 0.7))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            // Two lines when needed («Merk som sett» was cut to «Merk so…» on iPhone)
            .fixedSize(horizontal: false, vertical: true)
            // Mobil: høyst 70 bred, men kan krympe – med seks knapper (også «Trailer») ble raden bredere enn
            // skjermen, og hele detaljsiden ble skjøvet ut på begge sider (TestFlight 1.12.2026)
            .frame(maxWidth: compact ? captionWidth : nil)
            .frame(width: compact ? nil : captionWidth)
    }

    #if !os(tvOS)
    @ViewBuilder
    private func downloadAction(_ d: ItemDetail) -> some View {
        let entry = model.downloads.entry(forItem: d.id)
        if d.type == .movie || d.type == .episode {
            Button {
                if entry == nil { downloadTarget = d.summary } else { model.selectedTab = .downloads }
            } label: {
                if let entry, entry.state == .downloading || entry.state == .preparing {
                    VStack(spacing: captionSpacing) {
                        ProgressRing(value: entry.overallProgress)
                            .frame(width: pad ? 20 : 24, height: pad ? 20 : 24)
                            .frame(width: actionCircleSize, height: actionCircleSize)
                            .skjoldGlass(.clear, in: Circle(), tint: pad ? Color.black.opacity(0.35) : Color.white.opacity(0.10))
                        actionCaption("Laster ned")
                    }
                    .frame(maxWidth: compact ? .infinity : nil)
                } else {
                    labeledIcon(entry?.state == .completed ? "arrow.down.circle.fill" : "arrow.down.circle",
                                label: entry?.state == .completed ? "Lastet ned" : "Last ned")
                }
            }
            .buttonStyle(PressScaleStyle())
        } else if d.type == .show || d.type == .season {
            labeledButton("arrow.down.circle", label: d.type == .show ? "Last ned serien" : "Last ned sesongen") {
                downloadTarget = d.summary
            }
        }
    }
    #endif

    @ViewBuilder
    private func moreMenuItems(_ d: ItemDetail) -> some View {
        if (d.type == .movie || d.type == .episode), d.userData.isResumable {
            Button { play(d, fromStart: true) } label: { Label("Spill fra start", systemImage: "backward.end.fill") }
        }
        if d.type == .episode, let showId = d.showId {
            Button { navigate(.item(showId)) } label: { Label("Gå til serien", systemImage: "tv") }
        }
        if [.movie, .episode, .show, .season].contains(d.type) {
            PartyMenuButton(item: d.summary)
        }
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

    // MARK: Overview & technical table

    @ViewBuilder
    private func overviewBlock(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let overview = d.overview, !overview.isEmpty {
                Text(overview)
                    // iPad: 15,5 pt, linjehøyde ca. 18, høyst 667 bred (Plex-målene)
                    .font(pad ? .system(size: 15.5, weight: .regular) : (compact ? .body : .title3))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(overviewExpanded ? nil : 3)
                    .frame(maxWidth: pad ? PadMetrics.overviewWidth : 900, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { withAnimation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion)) { overviewExpanded.toggle() } }
                    .accessibilityAddTraits(.isButton)
            }
            // «Regi: …» / «Manus: …» / «Skapt av: …»
            ForEach(d.crewLines) { line in
                Text("\(Text(line.label + ":").foregroundStyle(.white.opacity(0.5))) \(line.names)")
                    .font(pad ? .system(size: 14, weight: .medium) : .subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
            }
        }
    }

    private func techTable(_ d: ItemDetail, source: MediaSource) -> some View {
        Grid(alignment: .leading, horizontalSpacing: compact ? 24 : 60, verticalSpacing: 18) {
            if let video = source.video {
                GridRow {
                    techLabel("Video")
                    Text(videoDescription(video))
                }
            }
            if let audio = source.audioTracks.first(where: { $0.default }) ?? source.audioTracks.first {
                GridRow {
                    techLabel("Lyd")
                    Text("\(Lang.name(audio.language)) (\(audio.codec.uppercased()) \(Format.channels(audio.channels)))")
                }
            }
            GridRow {
                techLabel("Undertekster")
                Menu {
                    Button { subtitleChoice = nil } label: { checkLabel("Automatisk", subtitleChoice == nil) }
                    Button { subtitleChoice = "" } label: { checkLabel("Av", subtitleChoice == "") }
                    ForEach(source.subtitleTracks) { track in
                        Button { subtitleChoice = track.id } label: { checkLabel(track.displayName, subtitleChoice == track.id) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(subtitleLabel(source))
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Theme.accent)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                #if !os(tvOS)
                .menuIndicator(.hidden)
                #endif
            }
        }
        .font(compact || pad ? .body : .title3)
        .foregroundStyle(.white.opacity(0.92))
    }

    private func techLabel(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white.opacity(0.55))
            .frame(minWidth: compact ? 110 : 280, alignment: .leading)
    }

    @ViewBuilder
    private func checkLabel(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func subtitleLabel(_ source: MediaSource) -> String {
        guard let choice = subtitleChoice else { return source.subtitleTracks.isEmpty ? "Av" : "Automatisk" }
        if choice.isEmpty { return "Av" }
        return source.subtitleTracks.first(where: { $0.id == choice })?.displayName ?? "Automatisk"
    }

    private func videoDescription(_ v: VideoInfo) -> String {
        let resolution = v.height >= 2000 || v.width >= 3800 ? "4K" : "\(v.height)p"
        let codec: String = {
            switch v.codec.lowercased() {
            case "h264": return "H.264"
            case "hevc": return "HEVC"
            case "av1": return "AV1"
            default: return v.codec.uppercased()
            }
        }()
        var inner = codec
        if let profile = v.profile, !profile.isEmpty { inner += " " + profile }
        if let hdr = v.hdr.badge { inner += " · " + hdr }
        return "\(resolution) (\(inner))"
    }

    // MARK: Episodes

    @ViewBuilder
    private func episodesSection(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(episodes.isEmpty ? "Episoder" : "\(episodes.count) episoder")
                    .font(.title2.weight(.bold))
                    .contentTransition(.numericText())
                Spacer()
                #if !os(tvOS)
                if d.type == .show, let season = seasons.first(where: { $0.id == selectedSeasonId }) {
                    Button { downloadTarget = season } label: {
                        Label("Last ned sesong", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.white.opacity(0.8))
                }
                #endif
            }
            .padding(.horizontal, gutter)
            // Switching season cross-fades the list (keyed on the season the episodes belong to, so a reload of
            // the same season does not animate).
            episodeList
                .id(episodeListKey)
                .transition(.opacity)
        }
        .animation(Motion.fade, value: episodeListKey)
    }

    private var episodeListKey: String {
        episodes.first.map { $0.seasonId ?? $0.id } ?? ""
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
                                if let facts = episode.episodeFacts {
                                    Text(facts).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(width: layout.episodeThumbWidth)
                        .itemContextMenu(episode)
                    }
                }
                .padding(.horizontal, gutter)
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            .focusSection()
            #else
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(episodes) { episode in
                    EpisodeRow(item: episode) { downloadTarget = episode }
                        .padding(.vertical, 12)
                    if episode.id != episodes.last?.id {
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5)
                    }
                }
            }
            .padding(.horizontal, gutter)
            #endif
        }
    }

    /// iPad show page: «9 sesonger» som plakatrad med de samme kortene som Hjem (156 bred, «Sesong 1» og
    /// «22 episoder», 17 mellom). Trykk åpner sesongsiden med episodelisten.
    @ViewBuilder
    private func seasonsRow(_ d: ItemDetail) -> some View {
        #if os(iOS)
        PadRow(title: seasons.count == 1 ? "1 sesong" : "\(seasons.count) sesonger", items: seasons, cardSubtitle: { season in
            season.childCount.map { $0 == 1 ? "1 episode" : "\($0) episoder" }
        })
        #endif
    }

    /// iPad: «Rolleliste og stab ›» – runde portretter 135 pt, 16 mellom, 28 fra overskriften. Regi, skapt av og
    /// manus først, så skillelinjen og skuespillerne (som på de andre klientene). Overskriften åpner hele listen.
    @ViewBuilder
    private func padCreditsRow(crew: [Credit], cast: [Credit]) -> some View {
        #if os(iOS)
        if !crew.isEmpty || !cast.isEmpty {
            VStack(alignment: .leading, spacing: 28) {
                PadSectionHeader(title: "Rolleliste og stab", action: { showCredits = true })
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(crew) { padPerson($0) }
                        if !crew.isEmpty && !cast.isEmpty {
                            CreditDivider(height: 135)
                        }
                        ForEach(cast) { padPerson($0) }
                    }
                    .padding(.horizontal, gutter)
                }
                .scrollClipDisabled()
            }
        }
        #endif
    }

    #if os(iOS)
    private func padPerson(_ credit: Credit) -> some View {
        PadPersonCircle(personId: credit.personId, name: credit.name, role: credit.displayRole, profileUrl: credit.profileUrl)
    }
    #endif

    private func openSeasonPicker(_ d: ItemDetail) async {
        if d.type != .show, pickerSeasons.isEmpty, let showId = d.showId {
            pickerSeasons = (try? await model.api.children(showId)) ?? []
        }
        showSeasonPicker = true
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
        if let se = d.summary.seasonEpisodeText, d.type == .episode { rows.append(InfoItem(title: "Episode", value: se)) }
        if let date = Format.date(d.premiereDate) {
            rows.append(InfoItem(title: d.type == .episode ? "Sendt" : (d.type == .show ? "Første episode" : "Premiere"), value: date))
        }
        if !d.studios.isEmpty { rows.append(InfoItem(title: d.studioLabel, value: d.studios.prefix(3).joined(separator: ", "))) }
        if let status = d.status, !status.isEmpty {
            rows.append(InfoItem(title: "Status", value: status == "Ended" ? "Avsluttet" : (status == "Returning Series" ? "Pågående" : status)))
        }
        if !d.genres.isEmpty { rows.append(InfoItem(title: "Sjangre", value: d.genres.joined(separator: ", "))) }
        if let source = d.mediaSources.first {
            var parts = [source.container.uppercased()]
            if source.size > 0 { parts.append(Format.bytes(source.size)) }
            rows.append(InfoItem(title: "Fil", value: parts.joined(separator: " · ")))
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
            model.play(d.id, startPosition: start, subtitleChoice: subtitleChoice)
        }
    }

    private func togglePlayed(_ d: ItemDetail) async {
        do {
            let data = try await model.api.setPlayed(d.id, !d.userData.played)
            withAnimation(Motion.quick) { detail?.userData = data }
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func toggleFavorite(_ d: ItemDetail) async {
        do {
            let data = try await model.api.setFavorite(d.id, !d.userData.favorite)
            withAnimation(Motion.quick) { detail?.userData = data }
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
