import SwiftUI

private enum DetailSheet: String, Identifiable {
    case identify, metadata, segments, mediainfo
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
    @Environment(\.dismiss) private var dismiss

    let itemId: String

    @State private var detail: ItemDetail?
    @State private var similar: [ItemSummary] = []
    @State private var seasons: [ItemSummary] = []
    @State private var selectedSeasonId: String?
    @State private var episodes: [ItemSummary] = []
    /// Sesongen `episodes` hører til (så episodene ikke hentes to ganger).
    @State private var episodesSeasonId: String?
    /// Når siden sist ble lastet (LoadStamp).
    @State private var loaded = LoadStamp()
    @State private var errorMessage: String?
    @State private var sheet: DetailSheet?
    @State private var downloadTarget: ItemSummary?
    @State private var notice: String?
    @State private var tint: Color?
    @State private var showSeasonPicker = false
    /// Episodesider: episodelisten (EpisodePickerSheet) i stedet for sesonglisten, som hos Plex.
    @State private var showEpisodePicker = false
    @State private var pickerSeasons: [ItemSummary] = []
    @State private var overviewExpanded = false
    /// iPad: «Rolleliste og stab ›» åpner hele listen i et ark.
    @State private var showCredits = false
    /// nil = automatic (preferences), "" = off, otherwise a subtitle track id.
    @State private var subtitleChoice: String?
    #if os(iOS)
    /// iPad: fargefeltet bak siden (fire hjørnefarger fra bildet, som Plex).
    @State private var tintField: TintField?
    /// iPad: tittelen vises midt i toppen når logoen er rullet bort (som Plex).
    @State private var padScrolled = false
    /// iPhone: dybden på fanens stakk da siden ble åpnet (✕ på den første siden, ‹ lenger inn).
    @Environment(\.navigationDepth) private var navigationDepth
    @State private var openedAtDepth: Int?
    /// iPhone: tittelen midt i toppen når logoen er rullet bort, og avspillingsknappen festet under den.
    @State private var phoneScrolled = false
    @State private var phonePinPlay = false
    /// Dra ned for å lukke (iPhone): hvor langt siden er dratt ned forbi toppen, og om slipp nå lukker den.
    @State private var phonePull: CGFloat = 0
    @State private var phonePullBase: CGFloat?
    @State private var phonePullArmed = false
    @State private var phonePullDone = false
    /// iPhone: «Trailere og ekstra», «Mer fra <studio>», «Mer med <skuespiller>» og brukerens egen vurdering.
    @State private var extras: [ItemExtra] = []
    @State private var studioName: String?
    @State private var studioItems: [ItemSummary] = []
    @State private var moreWith: Credit?
    @State private var moreWithItems: [ItemSummary] = []
    @State private var userRating: Int?
    #endif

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

    /// iPhone (compact): oppsettet og målene fra eierens skjermbilder av Plex på en iPhone 17 Pro (1.12.2026) – siden
    /// er et kort under statuslinjen med fargen fra bildet, bildet øverst, logoen midtstilt, metalinjen, «Se» i full
    /// bredde og fem runde knapper med tekst under (PhonePlex.swift).
    private var phone: Bool {
        #if os(iOS)
        compact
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
        .background { backgroundLayer }
        .environment(\.colorScheme, .dark)
        .navigationTitle(pad || phone ? "" : (detail?.title ?? ""))
        .inlineNavigationTitle()
        #if os(iOS)
        .toolbar(pad || phone ? .hidden : .automatic, for: .tabBar)
        // iPhone: ingen navigasjonslinje – kortet har sine egne runde knapper (✕ / ‹ og Cast). Sveip fra kanten går
        // tilbake likevel (skjoldSwipeBack i RouteDestination, EdgeSwipeBack.swift).
        .toolbar(phone ? .hidden : .automatic, for: .navigationBar)
        .onAppear { if openedAtDepth == nil { openedAtDepth = navigationDepth } }
        // iPad: bare en rund tilbakeknapp med hvit ‹ og Cast øverst, som i Plex. Systemets tilbakeknapp fulgte
        // appens gullfarge; den skjules, og sveip tilbake holdes på av skjoldSwipeBack (RouteDestination).
        .navigationBarBackButtonHidden(pad || phone)
        .toolbar {
            if pad {
                ToolbarItem(placement: .topBarLeading) {
                    PadBackButton { dismiss() }
                }
            }
            if pad, CastManager.shared.isSupported {
                ToolbarItem(placement: .topBarTrailing) {
                    CastButton(tint: .white).frame(width: 28, height: 28)
                }
            }
        }
        .padScrolledTitle(pad ? padNavigationTitle : nil, visible: padScrolled)
        #endif
        .task(id: model.libraryVersion) {
            // Tilbake fra en underside: ingen ny lasting når ingenting er endret og dataene er ferske
            guard detail == nil || !loaded.isFresh(model.libraryVersion) else { return }
            await load()
        }
        .task(id: selectedSeasonId) {
            // Bare når sesongen er byttet; ved ny innlasting henter load() episodene selv (ikke to ganger)
            guard selectedSeasonId != episodesSeasonId else { return }
            await loadEpisodes()
        }
        .task(id: tintSource) {
            guard let d = detail else { return }
            #if os(iOS)
            if pad || phone {
                await loadPadTint(d)
                return
            }
            #endif
            // Samme adresse som bildet øverst (ImageWidth.backdrop), så fargen ikke laster et ekstra bilde
            let url = d.backdropUrl != nil
                ? model.api.imageURL(d.backdropUrl, width: ImageWidth.backdrop)
                : model.api.imageURL(d.posterUrl, width: ImageWidth.thumb)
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
                    case .mediainfo:
                        // «Slett filer»: arket lukker seg, og detaljsiden går tilbake (elementet finnes ikke lenger)
                        MediaInfoSheet(itemId: detail.id) { dismiss() }
                    }
                }
                .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showEpisodePicker) {
            if let d = detail {
                EpisodePickerSheet(
                    showTitle: d.showTitle ?? d.title,
                    showId: d.showId,
                    currentEpisodeId: d.id,
                    initialSeasonId: d.seasonId,
                    onSelectEpisode: { navigate(.item($0.id)) },
                    onGoToSeason: { navigate(.item($0)) },
                    onGoToShow: { if let showId = d.showId { navigate(.item(showId)) } }
                )
                .environment(model)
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
        .confirmationDialog("Last ned for reise – velg kvalitet",
                            isPresented: Binding(get: { downloadTarget != nil }, set: { if !$0 { downloadTarget = nil } }),
                            titleVisibility: .visible,
                            presenting: downloadTarget) { target in
            // «Last ned for reise»: fire enkle valg først, så de andre kvalitetene
            ForEach(TravelPreset.all) { preset in
                Button(preset.label) { startDownload(target, quality: preset.quality) }
            }
            ForEach(TravelPreset.others(model.qualities)) { quality in
                Button(quality.label) { startDownload(target, quality: quality.id) }
            }
            Button("Avbryt", role: .cancel) {}
        } message: { target in
            Text(downloadMessage(for: target))
        }
        #endif
    }

    // MARK: Background

    @ViewBuilder
    private var backgroundLayer: some View {
        #if os(iOS)
        if pad {
            PadTintBackground(field: tintField)
        } else if phone {
            // Feltet over kortet (statuslinjen); fargen fra bildet ligger i kortet (phoneContent)
            PhonePlex.statusZone.ignoresSafeArea()
        } else {
            pageBackground
        }
        #else
        pageBackground
        #endif
    }

    /// Bildet fargen hentes fra. iPad (Plex): sesongsiden bruker sesongplakaten (som Plex: «Sesong 1» blir blå og
    /// oransje som plakaten), ellers bakgrunnsbildet og plakaten hvis det mangler.
    private var tintSource: String? {
        guard let d = detail else { return nil }
        if pad || phone, d.type == .season { return d.posterUrl ?? d.backdropUrl ?? d.thumbUrl }
        return d.backdropUrl ?? d.posterUrl ?? d.thumbUrl
    }

    #if os(iOS)
    /// Fargefeltet regnes ut utenfor hovedtråden og bufres per bilde (ArtworkTint); det tones inn over det forrige.
    private func loadPadTint(_ d: ItemDetail) async {
        // Bakgrunnsbildet hentes i samme bredde som bildet øverst (samme adresse, ingen ekstra nedlasting)
        let width: Int
        if d.type == .season && d.posterUrl != nil {
            width = ImageWidth.poster
        } else if d.backdropUrl != nil {
            width = ImageWidth.backdrop
        } else {
            width = ImageWidth.thumb
        }
        guard let palette = await ArtworkTint.palette(for: model.api.imageURL(tintSource, width: width)),
              let image = await ArtworkTint.field(for: palette), !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.7)) {
            tintField = TintField(palette: palette, image: image)
        }
    }

    private var padNavigationTitle: String {
        guard let d = detail else { return "" }
        return d.type == .episode || d.type == .season ? (d.showTitle ?? d.title) : d.title
    }
    #endif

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
        #if os(iOS)
        if pad {
            AnyView(padContent(d))
        } else if phone {
            AnyView(phoneContent(d))
        } else {
            AnyView(standardContent(d))
        }
        #else
        standardContent(d)
        #endif
    }

    private func standardContent(_ d: ItemDetail) -> some View {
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
            goToShowLink(d, AnyView(titleView(d)))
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

    // MARK: iPad (Plex-målene)

    /// Mål (pt) målt med PIL på eierens skjermbilder av Plex på samme iPad (2420 × 1668 px = 1210 × 834 pt, 1.12.2026).
    /// Logoen (høyst 294 × 127) og tittelen under den («Sesong 1 ⌄» / episodetittelen) er bunnstilt 308 fra toppen av
    /// skjermen; resten følger nedover: metalinjen, vurderingene, avspillingsknappen og de runde knappene, omtalen,
    /// «Regissert av …» og tabellen. Seksjonene under har 36,5 mellom seg.
    private enum PadMetrics {
        static let logoWidth: CGFloat = 294
        static let logoHeight: CGFloat = 127
        static let titleBlockBottom: CGFloat = 308
        static let logoToTitle: CGFloat = 12.5
        static let metaTop: CGFloat = 9.5
        static let metaHeight: CGFloat = 22
        static let ratingsTop: CGFloat = 8
        static let actionsTop: CGFloat = 24
        static let playHeight: CGFloat = 38
        static let circle: CGFloat = 40
        /// Senter til senter mellom de runde knappene (hver knapp er så bred, med sirkelen i midten).
        static let slot: CGFloat = 72
        /// 32 fra avspillingsknappen til den første sirkelen.
        static let playToCircle: CGFloat = 32
        /// Avspillingsknappen og de runde knappene er til sammen 662 brede: med seks runde knapper er knappen 230
        /// bred, med fem 302 (Plex: 231,5 og 300).
        static let actionsWidth: CGFloat = 662
        static let overviewTop: CGFloat = 30
        static let overviewWidth: CGFloat = 680
        static let crewTop: CGFloat = 10
        static let tableTop: CGFloat = 34
        /// Fra bunnen av én seksjon til toppen av neste overskrift.
        static let section: CGFloat = 36.5
        /// Bakgrunnsbildet: 72 % av skjermbredden, oppe til høyre.
        static let backdropFraction: CGFloat = 0.72
    }

    #if os(iOS)
    /// iPad: hele siden. Toppen (med bakgrunnsbildet) ruller med innholdet; fargefeltet bak ligger fast.
    private func padContent(_ d: ItemDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                AnyView(padHeader(d))
                    .background(alignment: .top) {
                        GeometryReader { geo in
                            Color.clear.preference(key: PadScrollOffsetKey.self, value: geo.frame(in: .named("padDetail")).minY)
                        }
                    }
                AnyView(padSections(d))
                    .padding(.top, PadMetrics.section)
            }
            .padding(.bottom, 60)
        }
        .coordinateSpace(name: "padDetail")
        .onPreferenceChange(PadScrollOffsetKey.self) { offset in
            let scrolled = offset < -(PadMetrics.titleBlockBottom - 40)
            if scrolled != padScrolled {
                withAnimation(.easeInOut(duration: 0.2)) { padScrolled = scrolled }
            }
        }
        .skjoldSoftScrollEdge()
        .ignoresSafeArea(edges: .top)
        .environment(\.layout, padLayout)
    }

    /// Seksjonene under toppen: sesongene (serier), episodene (sesonger), rolleliste og stab, manglende episoder,
    /// «Mer som dette» og informasjonen – 36,5 mellom hver.
    @ViewBuilder
    private func padSections(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: PadMetrics.section) {
            if d.type == .show, !seasons.isEmpty {
                seasonsRow(d)
            }
            if d.type == .season {
                episodesSection(d)
            }
            let credits = d.creditGroups
            padCreditsRow(crew: credits.crew, cast: credits.cast)
            if d.type == .show, model.canRequestDownloads, let tvdbId = d.externalIds?.tvdb {
                MissingEpisodesSection(tvdbId: tvdbId,
                                       seasonNumber: seasons.first(where: { $0.id == selectedSeasonId })?.seasonNumber)
            }
            if !similar.isEmpty { PadRow(title: "Mer som dette", items: similar) }
            infoSection(d)
                .padding(.horizontal, gutter)
        }
    }
    #endif

    // MARK: iPhone (Plex-målene)

    /// Mål (pt, fra toppen av kortet) målt med PIL på eierens skjermbilder av Plex på en iPhone 17 Pro (1.12.2026).
    /// Kortet starter under statuslinjen (den sikre sonen, 62 pt) med hjørner 40. Logoen (høyst 370 × 125, midtstilt) og
    /// tittelen under den er bunnstilt 391,5 ned; metalinjen (S2 • E8, dato, lengde, aldersgrense i boks) 6 under,
    /// vurderingene 6 under den, «Se» (38 høy, full bredde) 23 under, de runde knappene (40 pt, 72 fra midte til midte)
    /// 16 under og teksten under knappene 5 under dem. Så omtalen, «Regissert av …» og tabellen.
    private enum PhoneDetailMetrics {
        static let cardRadius: CGFloat = 40
        /// Så langt må siden dras ned fra toppen før slipp lukker den.
        static let dismissPull: CGFloat = 110
        static let titleBlockBottom: CGFloat = 391.5
        static let logoWidth: CGFloat = 370
        static let logoHeight: CGFloat = 125
        static let logoToTitle: CGFloat = 9.5
        static let metaTop: CGFloat = 6
        static let metaHeight: CGFloat = 24
        static let ratingsTop: CGFloat = 6
        static let playTop: CGFloat = 23
        static let playHeight: CGFloat = 38
        static let circlesTop: CGFloat = 16
        static let circle: CGFloat = 40
        static let slot: CGFloat = 72
        static let captionTop: CGFloat = 5
        static let textTop: CGFloat = 26
        static let tableTop: CGFloat = 31.5
        /// Bildet øverst: hele bredden, 400 høyt, borte ved 90 %.
        static let artHeight: CGFloat = 400
        /// Den festede avspillingsknappen når siden er rullet (Plex: 54 under kortets topp).
        static let pinnedPlayTop: CGFloat = 53.7
        /// Sesongraden når siden åpnes rullet (testkroken): overskriften 80 under kortets topp.
        static let seasonsScrollOffset: CGFloat = 80.5
    }

    #if os(iOS)
    /// Er dette den første siden over fanen (✕), eller en side lenger inn (‹)?
    private var phoneIsFirst: Bool { (openedAtDepth ?? navigationDepth) <= 1 }

    /// iPhone: hele siden er et kort under statuslinjen. Toppen (med bildet) ruller med innholdet; fargefeltet ligger fast.
    private func phoneContent(_ d: ItemDetail) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AnyView(phoneHeader(d))
                        .background(alignment: .top) {
                            GeometryReader { geo in
                                Color.clear.preference(key: PhoneDetailScrollKey.self, value: geo.frame(in: .named("phoneDetail")).minY)
                            }
                        }
                    AnyView(phoneSections(d))
                        .padding(.top, PhonePlex.section)
                }
                .padding(.bottom, 60)
                // Ingen innfelling fra UIKit: innholdet hoppet opp og ned etter «S1» → sesongen → tilbake (ScrollInsetLock.swift)
                .skjoldLockScrollInsets()
            }
            .scrollIndicators(.hidden)
            .coordinateSpace(name: "phoneDetail")
            .onPreferenceChange(PhoneDetailScrollKey.self) { offset in
                trackPhonePull(offset)
                let scrolled = offset < -(PhoneDetailMetrics.titleBlockBottom - 50)
                if scrolled != phoneScrolled {
                    withAnimation(.easeInOut(duration: 0.2)) { phoneScrolled = scrolled }
                }
            }
            .onPreferenceChange(PhonePlayButtonOffsetKey.self) { top in
                let pin = top < PhoneDetailMetrics.pinnedPlayTop
                if pin != phonePinPlay { phonePinPlay = pin }
            }
            .modifier(PullToDismissRelease(armed: phonePullArmed) { dismissFromPull() })
            .task(id: d.id) { await scrollForLaunchHook(proxy) }
        }
        .background { PadTintBackground(field: tintField) }
        .overlay(alignment: .top) { AnyView(phoneTopBar(d)) }
        .overlay(alignment: .top) { phonePullHint }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: PhoneDetailMetrics.cardRadius,
                                          topTrailingRadius: PhoneDetailMetrics.cardRadius, style: .continuous))
        .scaleEffect(1 - min(phonePull, 240) / 2400, anchor: .bottom)
        .sensoryFeedback(.impact(weight: .light), trigger: phonePullArmed) { _, armed in armed }
        .ignoresSafeArea(edges: .bottom)
        .environment(\.layout, layout)
    }

    /// Testkroken (`-SkjoldScroll play|seasons|related`, LaunchHook.swift): ruller siden slik skjermbildene i CI skal vise den.
    private func scrollForLaunchHook(_ proxy: ScrollViewProxy) async {
        guard let target = LaunchHook.takeScrollTarget() else { return }
        try? await Task.sleep(for: .milliseconds(1800))
        // «episodes»: åpner episodelisten (EpisodePickerSheet) på en episodeside
        if target == "episodes" {
            showEpisodePicker = true
            return
        }
        proxy.scrollTo("phone-\(target)", anchor: .top)
    }

    /// Dra ned for å lukke: måler hvor langt toppen er dratt forbi hvilestillingen. Slipp etter
    /// `dismissPull` punkter lukker siden (iOS 18+ ved slipp, eldre iOS straks grensen nås).
    private func trackPhonePull(_ offset: CGFloat) {
        guard offset.isFinite else { return }
        if phonePullBase == nil { phonePullBase = offset }
        let pull = max(0, offset - (phonePullBase ?? offset))
        if abs(pull - phonePull) > 0.5 { phonePull = pull }
        let armed = pull > PhoneDetailMetrics.dismissPull
        if armed != phonePullArmed { phonePullArmed = armed }
        if #unavailable(iOS 18), armed { dismissFromPull() }
    }

    private func dismissFromPull() {
        guard !phonePullDone else { return }
        phonePullDone = true
        dismiss()
    }

    /// Liten pil øverst som dukker opp mens siden dras ned, og fylles når slipp vil lukke den.
    private var phonePullHint: some View {
        let progress = min(1, phonePull / PhoneDetailMetrics.dismissPull)
        return Image(systemName: phonePullArmed ? "chevron.down.circle.fill" : "chevron.down")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
            .opacity(progress)
            .scaleEffect(0.8 + 0.2 * progress)
            .padding(.top, 22)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(.easeOut(duration: 0.15), value: phonePullArmed)
    }

    /// ✕ (første side) eller ‹ og Cast i runde glassknapper; når siden er rullet: tittelen i midten og, på filmer og
    /// episoder, avspillingsknappen festet under den.
    private func phoneTopBar(_ d: ItemDetail) -> some View {
        let pinsPlay = d.type == .movie || d.type == .episode
        return ZStack(alignment: .top) {
            if phoneScrolled {
                PhoneScrolledBand(color: tintField?.palette.topColor ?? .black,
                                  height: pinsPlay && phonePinPlay ? 124 : 120)
                    .transition(.opacity)
            }
            HStack(spacing: 0) {
                PhoneDetailCircleButton(symbol: phoneIsFirst ? "xmark" : "chevron.left",
                                        label: phoneIsFirst ? "Lukk" : "Tilbake") { dismiss() }
                Spacer(minLength: 12)
                phoneCastButton
            }
            .overlay {
                if phoneScrolled {
                    Text(phoneScrolledTitle(d))
                        .font(.system(size: 17.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 60)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, PhonePlex.gutter)
            .padding(.top, 16)
            if pinsPlay && phonePinPlay {
                phonePlayButton(d, pinned: true)
                    .padding(.horizontal, PhonePlex.gutter)
                    .padding(.top, PhoneDetailMetrics.pinnedPlayTop)
            }
        }
    }

    /// «Serie (2026)» som hos Plex; episoder og sesonger viser serien.
    private func phoneScrolledTitle(_ d: ItemDetail) -> String {
        if d.type == .episode || d.type == .season { return d.showTitle ?? d.title }
        return d.year.map { "\(d.title) (\($0))" } ?? d.title
    }

    /// Cast (Chromecast) eller AirPlay i den runde glassknappen oppe til høyre.
    private var phoneCastButton: some View {
        Group {
            if CastManager.shared.isSupported {
                CastButton(tint: .white)
            } else {
                AirPlayButton().accessibilityLabel("AirPlay")
            }
        }
        .frame(width: 26, height: 26)
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        .frame(width: 44, height: 44)
        .skjoldGlass(.clear, in: Circle(), tint: PhoneDetailCircleButton.glassTint, interactive: true)
    }

    private func phoneHeader(_ d: ItemDetail) -> some View {
        VStack(alignment: .center, spacing: 0) {
            AnyView(phoneTitleBlock(d))
                .frame(maxWidth: .infinity)
                .frame(height: PhoneDetailMetrics.titleBlockBottom, alignment: .bottom)
                .skjoldAppear()
            if hasPadMeta(d) {
                AnyView(phoneMetaLine(d))
                    .frame(height: PhoneDetailMetrics.metaHeight)
                    .padding(.top, PhoneDetailMetrics.metaTop)
                    .skjoldAppear(delay: 0.04)
            }
            if d.type != .episode, hasPadRatings(d) {
                AnyView(phoneRatings(d))
                    .padding(.top, PhoneDetailMetrics.ratingsTop)
                    .skjoldAppear(delay: 0.06)
            }
            AnyView(phonePlayButton(d, pinned: false))
                .opacity((d.type == .movie || d.type == .episode) && phonePinPlay ? 0 : 1)
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(key: PhonePlayButtonOffsetKey.self, value: geo.frame(in: .named("phoneDetail")).minY)
                    }
                }
                .background(alignment: .top) { phoneScrollMarker("play", offset: PhoneDetailMetrics.pinnedPlayTop) }
                .padding(.top, PhoneDetailMetrics.playTop)
                .skjoldAppear(delay: 0.08)
            AnyView(phoneActionRow(d))
                .padding(.top, PhoneDetailMetrics.circlesTop)
                .skjoldAppear(delay: 0.1)
            AnyView(phoneTextBlock(d))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, PhonePlex.gutter)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            AnyView(phoneArtwork(d))
                .allowsHitTesting(false)
        }
    }

    /// Et usynlig merke `offset` over en del av siden, som testkroken ruller til (toppen av merket øverst i kortet).
    /// Merket er `offset` høyt og står over delen (negativ marg), så når merket rulles til toppen, står delen `offset` ned.
    private func phoneScrollMarker(_ name: String, offset: CGFloat) -> some View {
        Color.clear
            .frame(width: 1, height: offset)
            .id("phone-\(name)")
            .padding(.top, -offset)
            .accessibilityHidden(true)
    }

    /// Logoen (høyst 370 × 125, bunnstilt og midtstilt) og – på sesonger og episoder – tittelen med ⌄ under.
    /// På sesonger og episoder tar logoen (serienavnet) deg til serien, som på iPad.
    private func phoneTitleBlock(_ d: ItemDetail) -> some View {
        VStack(spacing: PhoneDetailMetrics.logoToTitle) {
            goToShowLink(d, AnyView(phoneTitle(d)))
            if d.type == .season || d.type == .episode {
                Button {
                    Task { await openSeasonPicker(d) }
                } label: {
                    HStack(spacing: 6) {
                        Text(d.title)
                            .font(.system(size: 18.5, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .accessibilityHint(d.type == .episode ? "Velg episode" : "Velg sesong")
            }
        }
    }

    /// Logoen eller (uten logo) serienavnet/tittelen i tung skrift.
    @ViewBuilder
    private func phoneTitle(_ d: ItemDetail) -> some View {
        if let logo = d.logoUrl {
            RemoteImage(url: model.api.imageURL(logo, width: ImageWidth.logo), contentMode: .fit, placeholderSymbol: nil)
                .frame(maxWidth: PhoneDetailMetrics.logoWidth, maxHeight: PhoneDetailMetrics.logoHeight, alignment: .bottom)
                .frame(width: PhoneDetailMetrics.logoWidth, height: PhoneDetailMetrics.logoHeight, alignment: .bottom)
                .accessibilityLabel(d.showTitle ?? d.title)
        } else {
            Text(d.type == .episode || d.type == .season ? (d.showTitle ?? d.title) : d.title)
                .font(.system(size: 34, weight: .heavy))
                .tracking(-0.6)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.35), radius: 10)
                .frame(maxWidth: PhoneDetailMetrics.logoWidth)
        }
    }

    /// Bildet øverst i kortet: hele bredden, 400 høyt, tonet ut nedover. Episoder viser seriens bilde dempet (Plex).
    private func phoneArtwork(_ d: ItemDetail) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: PhoneDetailMetrics.artHeight)
            .overlay {
                RemoteImage(url: model.api.imageURL(d.backdropUrl ?? d.thumbUrl ?? d.posterUrl, width: ImageWidth.backdrop),
                            placeholderSymbol: nil, fadeDuration: 0.45)
            }
            .clipped()
            .opacity(d.type == .episode ? 0.42 : 1)
            .mask {
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.4),
                    .init(color: .black.opacity(0.45), location: 0.62),
                    .init(color: .clear, location: 0.9),
                ], startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }

    /// «S2 • E8  30. nov. 2026  42m [TV-14]» / «2026  43m  Krim, Drama [TV-14]»: 14,5 pt hvitt, 9 mellom, midtstilt,
    /// og aldersgrensen i en mørk boks (24 høy, hjørner 5).
    private func phoneMetaLine(_ d: ItemDetail) -> some View {
        HStack(spacing: 9) {
            switch d.type {
            case .episode:
                if let s = d.seasonNumber, let e = d.episodeNumber { episodeCode(d, season: s, episode: e) }
                if let date = Format.shortDate(d.premiereDate) { Text(date).accessibilityLabel("Sendt \(date)") }
                if let runtime = Format.compactRuntime(d.runtime) { Text(runtime) }
            default:
                if let year = d.year { Text(String(year)) }
                if let runtime = Format.compactRuntime(d.runtime) { Text(runtime) }
                if !d.genres.isEmpty { Text(d.genres.prefix(2).joined(separator: ", ")).lineLimit(1) }
            }
            if let age = d.officialRating, !age.isEmpty {
                Text(age)
                    .font(.system(size: 14.5, weight: .semibold))
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.black.opacity(0.32)))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
            }
        }
        .font(.system(size: 14.5, weight: .regular))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    /// Vurderingene midtstilt (14 pt): egne ikoner – stjerne for publikum, rosett for kritikerne – ingen logoer fra andre.
    @ViewBuilder
    private func phoneRatings(_ d: ItemDetail) -> some View {
        let rating = Format.rating(d.rating)
        let critics = d.summary.criticRating.map { "\(Int($0.rounded())) %" }
        HStack(spacing: 22) {
            if let rating {
                phoneRatingItem(rating, symbol: "star.fill").accessibilityLabel("Vurdering \(rating) av 10")
            }
            if let critics {
                phoneRatingItem(critics, symbol: "rosette").accessibilityLabel("Kritikere \(critics)")
            }
        }
    }

    private func phoneRatingItem(_ value: String, symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(value)
                .foregroundStyle(.white)
                .monospacedDigit()
        }
        .font(.system(size: 14, weight: .regular))
        .accessibilityElement(children: .combine)
    }

    /// «Se» i full bredde: hvit kapsel 38 høy, ▶ og teksten 18 pt halvfet svart. Påbegynt: ring og «Fortsett • 35m igjen».
    /// Festet øverst (rullet) er den litt gjennomsiktig.
    private func phonePlayButton(_ d: ItemDetail, pinned: Bool) -> some View {
        let resume = resumeInfo(d)
        return Button { play(d, fromStart: false) } label: {
            HStack(spacing: 10) {
                if let resume {
                    ResumeRing(progress: resume.progress, size: 15)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                }
                Text(phonePlayTitle(d, resumed: resume != nil))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.black.opacity(pinned ? 0.8 : 1))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: PhoneDetailMetrics.playHeight)
            .background {
                if pinned {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color.white.opacity(0.82))
                } else {
                    Capsule().fill(Color.white)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }

    /// «Se», «Se S2 E8» (serier: neste episode), «Fortsett • 35m igjen» / «Fortsett S2 E8 • 35m igjen».
    private func phonePlayTitle(_ d: ItemDetail, resumed: Bool) -> String {
        let next: ItemSummary? = d.type == .show ? (d.nextUp ?? episodes.first) : nil
        let code = next.flatMap { item -> String? in
            guard let s = item.seasonNumber, let e = item.episodeNumber else { return nil }
            return "S\(s) E\(e)"
        }
        if resumed {
            let remaining = padRemaining(d)
            let title = ["Fortsett", code].compactMap { $0 }.joined(separator: " ")
            return remaining.isEmpty ? title : title + " • " + remaining
        }
        return ["Se", code].compactMap { $0 }.joined(separator: " ")
    }

    /// Knappene under «Se» (Plex har alltid fem): som Plex' rekkefølge, med det som ikke får plass i «Mer».
    private enum PhoneAction: Hashable {
        case favorite, trailer, rate, played, download, more
    }

    private func phoneActions(_ d: ItemDetail) -> [PhoneAction] {
        let trailer = phoneHasTrailer(d)
        var list: [PhoneAction] = [.favorite]
        switch d.type {
        case .show:
            if trailer { list.append(.trailer) }
            list += [.rate, .played, .more]
        case .movie:
            list += trailer ? [.trailer, .played, .download, .more] : [.rate, .played, .download, .more]
        default:
            list += [.rate, .played, .download, .more]
        }
        return list
    }

    private func phoneHasTrailer(_ d: ItemDetail) -> Bool {
        extras.contains { $0.kind == "trailer" } || d.trailerUrl.flatMap { URL(string: $0) } != nil
    }

    private func playTrailer(_ d: ItemDetail) {
        if let local = extras.first(where: { $0.kind == "trailer" }) {
            model.play(local.id)
        } else if let trailer = d.trailerUrl, let url = URL(string: trailer) {
            openURL(url)
        }
    }

    /// De runde knappene: 40 pt flate sirkler (hvitt 10 %), 72 fra midte til midte, midtstilt; teksten 10 pt grå under.
    private func phoneActionRow(_ d: ItemDetail) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(phoneActions(d), id: \.self) { action in
                AnyView(phoneActionSlot(action, d))
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func phoneActionSlot(_ action: PhoneAction, _ d: ItemDetail) -> some View {
        switch action {
        case .favorite:
            phoneSlotButton(d.userData.favorite ? "bookmark.fill" : "bookmark",
                            label: d.userData.favorite ? "I favoritter" : "Legg til i favoritter") {
                Task { await toggleFavorite(d) }
            }
        case .trailer:
            phoneSlotButton("film", label: "Se trailer") { playTrailer(d) }
        case .rate:
            phoneSlot(label: userRating.map { "Vurdert \($0 / 2) av 5" } ?? "Vurder") {
                Menu { phoneRatingMenu(d) } label: {
                    phoneCircle(userRating == nil ? "star.bubble" : "star.bubble.fill")
                }
                .menuIndicator(.hidden)
                .skjoldPlainButton()
                .accessibilityLabel("Vurder")
            }
        case .played:
            phoneSlotButton(d.userData.played ? "checkmark.circle.fill" : "checkmark.circle",
                            label: d.userData.played ? "Merk som usett" : "Merk som sett") {
                Task { await togglePlayed(d) }
            }
        case .download:
            phoneDownloadSlot(d)
        case .more:
            phoneSlot(label: "Mer") {
                Menu {
                    moreMenuItems(d)
                    phoneMoreExtras(d)
                } label: {
                    phoneCircle("ellipsis").rotationEffect(.degrees(90))
                }
                .menuIndicator(.hidden)
                .skjoldPlainButton()
                .accessibilityLabel("Flere valg")
            }
        }
    }

    /// Det som ikke fikk egen knapp på iPhone: vurdering (filmer med trailer) og «Last ned serien».
    @ViewBuilder
    private func phoneMoreExtras(_ d: ItemDetail) -> some View {
        if !phoneActions(d).contains(.rate) {
            Menu { phoneRatingMenu(d) } label: { Label("Vurder", systemImage: "star") }
        }
        if d.type == .show {
            Button { downloadTarget = d.summary } label: { Label("Last ned serien", systemImage: "arrow.down.circle") }
        }
    }

    /// 1–5 stjerner (serveren lagrer 1–10, 2 per stjerne).
    @ViewBuilder
    private func phoneRatingMenu(_ d: ItemDetail) -> some View {
        ForEach([5, 4, 3, 2, 1], id: \.self) { stars in
            Button {
                Task { await setPhoneRating(d, stars: stars) }
            } label: {
                if userRating == stars * 2 {
                    Label(String(repeating: "★", count: stars), systemImage: "checkmark")
                } else {
                    Text(String(repeating: "★", count: stars))
                }
            }
        }
        if userRating != nil {
            Button(role: .destructive) { Task { await setPhoneRating(d, stars: nil) } } label: {
                Label("Fjern vurderingen", systemImage: "star.slash")
            }
        }
    }

    private func setPhoneRating(_ d: ItemDetail, stars: Int?) async {
        do {
            try await model.api.setUserRating(d.id, stars.map { $0 * 2 })
            withAnimation(Motion.quick) { userRating = stars.map { $0 * 2 } }
        } catch {
            notice = error.localizedDescription
        }
    }

    @ViewBuilder
    private func phoneDownloadSlot(_ d: ItemDetail) -> some View {
        let entry = model.downloads.entry(forItem: d.id)
        if d.type == .movie || d.type == .episode {
            if let entry, entry.state == .downloading || entry.state == .preparing {
                phoneSlot(label: "Laster ned") {
                    Button { model.selectedTab = .downloads } label: {
                        ProgressRing(value: entry.overallProgress)
                            .frame(width: 20, height: 20)
                            .frame(width: PhoneDetailMetrics.circle, height: PhoneDetailMetrics.circle)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(PressScaleStyle())
                }
            } else {
                phoneSlotButton(entry?.state == .completed ? "arrow.down.circle.fill" : "arrow.down.circle",
                                label: entry?.state == .completed ? "Lastet ned" : "Last ned") {
                    if entry == nil { downloadTarget = d.summary }
                }
            }
        } else {
            phoneSlotButton("arrow.down.circle", label: d.type == .show ? "Last ned serien" : "Last ned sesongen") {
                downloadTarget = d.summary
            }
        }
    }

    private func phoneSlotButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        phoneSlot(label: label) {
            Button(action: action) { phoneCircle(symbol) }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(label)
        }
    }

    /// Én plass i raden: 72 bred, sirkelen øverst og teksten (høyst to linjer) 5 under.
    private func phoneSlot<Control: View>(label: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(spacing: PhoneDetailMetrics.captionTop) {
            control()
            Text(label)
                .font(.system(size: 10, weight: .regular))
                .lineSpacing(2)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
        .frame(width: PhoneDetailMetrics.slot)
    }

    private func phoneCircle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .regular))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: reduceMotion ? "" : symbol)
            .foregroundStyle(.white)
            .frame(width: PhoneDetailMetrics.circle, height: PhoneDetailMetrics.circle)
            .background(Circle().fill(Color.white.opacity(0.10)))
            .contentShape(Circle())
    }

    /// Omtalen (15 pt, tre linjer til du trykker), «Regissert av …» (12,5 pt halvfet grå) og tabellen (filmer, episoder).
    private func phoneTextBlock(_ d: ItemDetail) -> some View {
        let crew = padCrewLine(d)
        let overview = d.overview ?? ""
        let source = d.type == .movie || d.type == .episode ? d.mediaSources.first : nil
        return VStack(alignment: .leading, spacing: 0) {
            if !overview.isEmpty || crew != nil {
                VStack(alignment: .leading, spacing: 10) {
                    if !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(overviewExpanded ? nil : 3)
                            .fixedSize(horizontal: false, vertical: true)
                            .onTapGesture {
                                withAnimation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion)) { overviewExpanded.toggle() }
                            }
                            .accessibilityAddTraits(.isButton)
                    }
                    if let crew {
                        Text(crew)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2)
                    }
                }
                .padding(.top, PhoneDetailMetrics.textTop)
            }
            if let source {
                AnyView(techTable(d, source: source))
                    .padding(.top, overview.isEmpty && crew == nil ? PhoneDetailMetrics.textTop : PhoneDetailMetrics.tableTop)
            }
        }
    }

    /// Seksjonene under toppen, 34 mellom hver (41,5 fra grunnlinje til neste versaltopp, som Plex): sesongene, episodene,
    /// rolleliste og stab, trailere og ekstra, lignende, «Mer fra <studio>», «Mer med <skuespiller>» og informasjonen.
    @ViewBuilder
    private func phoneSections(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: PhonePlex.section) {
            if d.type == .show, !seasons.isEmpty {
                PhonePlexRow(title: seasons.count == 1 ? "1 sesong" : "\(seasons.count) sesonger", items: seasons,
                             cardSubtitle: { season in season.childCount.map { $0 == 1 ? "1 episode" : "\($0) episoder" } })
                    .background(alignment: .top) { phoneScrollMarker("seasons", offset: PhoneDetailMetrics.seasonsScrollOffset) }
            }
            if d.type == .season, !episodes.isEmpty {
                // Plex-radene (119 × 67, 79,5 fra rad til rad, tynn strek mellom)
                VStack(alignment: .leading, spacing: PhonePlex.headerToContent) {
                    PhonePlexHeader(title: episodes.count == 1 ? "1 episode" : "\(episodes.count) episoder")
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(episodes) { episode in
                            PhoneEpisodeRow(item: episode)
                                .padding(.vertical, 6.25)
                            if episode.id != episodes.last?.id {
                                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5)
                            }
                        }
                    }
                    .padding(.horizontal, PhonePlex.gutter)
                }
            }
            let credits = d.creditGroups
            if !credits.cast.isEmpty || !credits.crew.isEmpty {
                VStack(alignment: .leading, spacing: PhonePlex.headerToContent) {
                    PhonePlexHeader(title: "Rolleliste og stab", action: { showCredits = true })
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: PhonePlex.posterSpacing) {
                            ForEach(credits.cast + credits.crew) { credit in
                                PhonePersonCircle(personId: credit.personId, name: credit.name, role: credit.displayRole,
                                                  profileUrl: credit.profileUrl)
                            }
                        }
                        .padding(.horizontal, PhonePlex.gutter)
                    }
                    .scrollClipDisabled()
                }
                .background(alignment: .top) { phoneScrollMarker("cast", offset: PhoneDetailMetrics.seasonsScrollOffset) }
            }
            if d.type == .show, model.canRequestDownloads, let tvdbId = d.externalIds?.tvdb {
                MissingEpisodesSection(tvdbId: tvdbId,
                                       seasonNumber: seasons.first(where: { $0.id == selectedSeasonId })?.seasonNumber)
            }
            if !extras.isEmpty {
                PhoneExtrasRow(extras: extras, fallbackImage: d.backdropUrl)
            }
            if !similar.isEmpty {
                PhonePlexRow(title: d.type == .show ? "Lignende serier" : "Lignende filmer", items: similar)
                    .background(alignment: .top) { phoneScrollMarker("related", offset: PhoneDetailMetrics.seasonsScrollOffset) }
            }
            if let studioName, !studioItems.isEmpty {
                PhonePlexRow(title: "Mer fra \(studioName)", items: studioItems)
            }
            if let moreWith, !moreWithItems.isEmpty {
                PhonePlexRow(title: "Mer med \(moreWith.name)", route: .person(moreWith.personId), items: moreWithItems)
            }
            infoSection(d)
                .padding(.horizontal, PhonePlex.gutter)
        }
    }

    /// Det bare iPhone viser: trailere og ekstra, brukerens vurdering, «Mer fra <studio>» og «Mer med <skuespiller>».
    private func applyPhoneExtras(_ result: PhoneExtrasResult) {
        userRating = result.userRating
        guard result.related else { return }
        extras = result.extras
        if let studio = result.studio {
            studioName = studio.name
            studioItems = studio.items
        }
        if let more = result.moreWith {
            moreWith = more.credit
            moreWithItems = more.items
        }
    }
    #endif

    private func padHeader(_ d: ItemDetail) -> some View {
        // Hver del er AnyView, så typen til hele toppen holdes grunn (se `actions`)
        VStack(alignment: .leading, spacing: 0) {
            AnyView(padTitleBlock(d))
                .frame(height: PadMetrics.titleBlockBottom, alignment: .bottomLeading)
                .skjoldAppear()
            if hasPadMeta(d) {
                AnyView(padMetaLine(d))
                    .frame(height: PadMetrics.metaHeight)
                    .padding(.top, PadMetrics.metaTop)
                    .skjoldAppear(delay: 0.05)
            }
            if hasPadRatings(d) {
                AnyView(padRatings(d))
                    .padding(.top, PadMetrics.ratingsTop)
                    .skjoldAppear(delay: 0.08)
            }
            actions(d)
                .padding(.top, PadMetrics.actionsTop)
                .skjoldAppear(delay: 0.11)
            let crew = padCrewLine(d)
            let hasOverview = !(d.overview ?? "").isEmpty
            if hasOverview || crew != nil {
                AnyView(padOverview(d, crew: crew))
                    .padding(.top, PadMetrics.overviewTop)
                    .skjoldAppear(delay: 0.14)
            }
            if d.type == .movie || d.type == .episode, let source = d.mediaSources.first {
                AnyView(techTable(d, source: source))
                    .padding(.top, hasOverview || crew != nil ? PadMetrics.tableTop : PadMetrics.overviewTop)
            }
        }
        .padding(.horizontal, gutter)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(alignment: .topTrailing) {
            AnyView(padArtwork(d))
                .allowsHitTesting(false)
        }
    }

    /// Logoen og (sesong- og episodesider) tittelen med ⌄ under, 12,5 mellom.
    private func padTitleBlock(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: PadMetrics.logoToTitle) {
            goToShowLink(d, AnyView(padTitle(d)))
            if d.type == .season || d.type == .episode {
                switcher(d)
            }
        }
    }

    /// Sesong- og episodesider: logoen eller serienavnet tar deg til serien (som Plex). Ellers vises den som før.
    private func goToShowLink(_ d: ItemDetail, _ title: AnyView) -> AnyView {
        guard d.type == .season || d.type == .episode, let showId = d.showId else { return title }
        return AnyView(
            Button { navigate(.item(showId)) } label: { title.contentShape(Rectangle()) }
                .skjoldPlainButton()
                .accessibilityHint("Gå til serien")
        )
    }

    /// Logoen i en ramme (høyst 294 × 127) med bunnen mot venstre, så bunnen alltid står på samme høyde.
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
                .frame(maxWidth: 560, alignment: .bottomLeading)
        }
    }

    /// Bakgrunnsbildet oppe til høyre (72 % av bredden, 16:9): helt borte til venstre og sterkt fra 42 % av bredden;
    /// nedover fullt til 58 % av høyden og borte ved 80 % (Plex: bildet slutter ca. 380 pt ned, kanten ca. 340 pt inn).
    /// Det ligger i toppen av innholdet og ruller bort med den, mens fargefeltet bak blir liggende.
    private func padArtwork(_ d: ItemDetail) -> some View {
        GeometryReader { geo in
            let width = geo.size.width * PadMetrics.backdropFraction
            Color.clear
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    RemoteImage(url: model.api.imageURL(d.backdropUrl ?? d.thumbUrl, width: ImageWidth.backdrop),
                                placeholderSymbol: nil, fadeDuration: 0.45)
                }
                .clipped()
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.55), location: 0.22),
                        .init(color: .black, location: 0.42),
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.58),
                        .init(color: .black.opacity(0.4), location: 0.69),
                        .init(color: .clear, location: 0.8),
                    ], startPoint: .top, endPoint: .bottom)
                }
                .frame(maxWidth: .infinity, alignment: .topTrailing)
        }
        .accessibilityHidden(true)
    }

    private func hasPadMeta(_ d: ItemDetail) -> Bool {
        switch d.type {
        case .season: return false
        case .episode: return d.seasonNumber != nil || d.premiereDate != nil || d.runtime != nil || !(d.officialRating ?? "").isEmpty
        default: return d.year != nil || d.runtime != nil || !d.genres.isEmpty || !(d.officialRating ?? "").isEmpty
        }
    }

    private func hasPadRatings(_ d: ItemDetail) -> Bool {
        d.type != .season && (Format.rating(d.rating) != nil || d.summary.criticRating != nil)
    }

    /// «S1 • E5» på episodesiden: «S1» er en lenke til sesongen (E5 er siden du står på). Samme regel som tittelen i
    /// spilleren (PlayerTitleLinks.swift). Uten sesong-id (og på Apple TV) står den som vanlig tekst.
    @ViewBuilder
    private func episodeCode(_ d: ItemDetail, season: Int, episode: Int) -> some View {
        if let seasonId = d.seasonId, CardTextLink.isAvailable {
            HStack(spacing: 0) {
                CardTextLink(seasonId: seasonId, number: season)
                Text(" • E\(episode)")
            }
        } else {
            Text("S\(season) • E\(episode)")
        }
    }

    /// «S3 • E1  20. nov. 2026  39m [TV-PG]» / «2023  45m  Family, Drama [TV-PG]»: 12 pt hvit, 10 mellom, og
    /// aldersgrensen i en mørk boks (22 høy, hjørner 5, hårfin lys kant, 12 pt halvfet).
    private func padMetaLine(_ d: ItemDetail) -> some View {
        HStack(spacing: 10) {
            switch d.type {
            case .episode:
                if let s = d.seasonNumber, let e = d.episodeNumber { episodeCode(d, season: s, episode: e) }
                if let date = Format.shortDate(d.premiereDate) { Text(date).accessibilityLabel("Sendt \(date)") }
                if let runtime = Format.compactRuntime(d.runtime) { Text(runtime) }
            default:
                if let year = d.year { Text(String(year)) }
                if let runtime = Format.compactRuntime(d.runtime) { Text(runtime) }
                if !d.genres.isEmpty { Text(d.genres.prefix(2).joined(separator: ", ")).lineLimit(1) }
            }
            if let age = d.officialRating, !age.isEmpty {
                Text(age)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.black.opacity(0.3)))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
            }
        }
        .font(.system(size: 12, weight: .regular))
        .foregroundStyle(.white)
    }

    /// «Regissert av James Bobin» (Plex), «Skapt av …» på serier.
    private func padCrewLine(_ d: ItemDetail) -> String? {
        let directors = d.directors.map(\.name).uniqued().prefix(3)
        if !directors.isEmpty { return "Regissert av " + directors.joined(separator: ", ") }
        let creators = d.creators.map(\.name).uniqued().prefix(3)
        if d.type == .show, !creators.isEmpty { return "Skapt av " + creators.joined(separator: ", ") }
        return nil
    }

    /// Omtalen 14 pt (linjeavstand 18, høyst 680 bred, tre linjer til du trykker) og «Regissert av …» 10 under i
    /// 12 pt halvfet grått.
    private func padOverview(_ d: ItemDetail, crew: String?) -> some View {
        VStack(alignment: .leading, spacing: PadMetrics.crewTop) {
            if let overview = d.overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 14, weight: .regular))
                    .lineSpacing(1.3)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(overviewExpanded ? nil : 3)
                    .frame(maxWidth: PadMetrics.overviewWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { withAnimation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion)) { overviewExpanded.toggle() } }
                    .accessibilityAddTraits(.isButton)
            }
            if let crew {
                Text(crew)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
            }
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
                    // iPad (Plex): systemskriften 20,5 fet hvit (versalhøyde 15), ⌄ 5,5 til høyre
                    HStack(spacing: pad ? 5.5 : 8) {
                        Text(label)
                            .font(pad ? .padHeading
                                      : .system(size: compact ? 24 : 30, weight: .bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if d.type != .show || seasons.count > 1 {
                            Image(systemName: "chevron.down")
                                .font(.system(size: compact ? 16 : (pad ? 13 : 19), weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white.opacity(pad ? 1 : 0.85))
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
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

    /// iPad (Plex): ikon + verdi, 12 pt, 7 mellom ikonet og tallet og 19,5 mellom vurderingene. Egne ikoner
    /// (stjerne for publikum, rosett for kritikerne) – ingen logoer fra andre.
    @ViewBuilder
    private func padRatings(_ d: ItemDetail) -> some View {
        let rating = Format.rating(d.rating)
        let critics = d.summary.criticRating.map { "\(Int($0.rounded())) %" }
        if rating != nil || critics != nil {
            HStack(spacing: 19.5) {
                if let rating {
                    ratingItem(value: rating, symbol: "star.fill")
                        .accessibilityLabel("Vurdering \(rating) av 10")
                }
                if let critics {
                    ratingItem(value: critics, symbol: "rosette")
                        .accessibilityLabel("Kritikere \(critics)")
                }
            }
        }
    }

    private func ratingItem(value: String, symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(value)
                .foregroundStyle(.white)
                .monospacedDigit()
        }
        .font(.system(size: 12, weight: .regular))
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
            // Knappen fyller det som er igjen av 662 pt (230 med seks runde knapper, 302 med fem).
            // Er det ikke plass (portrett, sidepanelet åpent), står knappen over de runde knappene.
            let firstCircleInset = (PadMetrics.slot - PadMetrics.circle) / 2
            let playWidth = max(220, PadMetrics.actionsWidth - PadMetrics.slot * CGFloat(padActionCount(d)))
            ViewThatFits(in: .horizontal) {
                AnyView(HStack(alignment: .top, spacing: PadMetrics.playToCircle - firstCircleInset) {
                    playButton(d)
                        .frame(width: playWidth)
                        .frame(height: PadMetrics.circle)
                    HStack(alignment: .top, spacing: 0) { actionIcons(d) }
                })
                AnyView(VStack(alignment: .leading, spacing: 20) {
                    playButton(d).frame(width: playWidth)
                    HStack(alignment: .top, spacing: 0) { actionIcons(d) }
                        .padding(.leading, -firstCircleInset)
                })
                AnyView(VStack(alignment: .leading, spacing: 20) {
                    playButton(d).frame(width: playWidth)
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
    /// iPad (Plex): hvit kapsel 38 høy, bredden fra raden (padActionCount), tekst 17 halvfet svart, kuttes med «…»
    /// («Gjenoppta S3 E1 • 35…»). Fremdriftsring 14 eller ▶, 10 til teksten, innholdet midtstilt.
    private func padPlayButton(_ d: ItemDetail) -> some View {
        let resume = resumeInfo(d)
        return Button { play(d, fromStart: false) } label: {
            HStack(spacing: 10) {
                if let resume {
                    ResumeRing(progress: resume.progress, size: 14)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold))
                }
                Text(padPlayTitle(d, remaining: resume.map { _ in padRemaining(d) }))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: PadMetrics.playHeight)
            .background(Capsule().fill(Color.white))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }

    /// «35m igjen» (Plex skriver tiden kort på iPad).
    private func padRemaining(_ d: ItemDetail) -> String {
        let source: ItemSummary? = d.type == .show ? d.nextUp : d.summary
        guard let item = source, let runtime = item.runtime else { return "" }
        return Format.compactRuntime(max(60, runtime - item.userData.position)).map { $0 + " igjen" } ?? ""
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

    /// Antallet runde knapper på iPad (må stemme med `actionIcons`): Start på nytt, Favoritt, Se trailer, Merk som
    /// sett, Last ned og Mer.
    private func padActionCount(_ d: ItemDetail) -> Int {
        var count = 3 // Favoritt, Merk som sett, Mer
        if resumeInfo(d) != nil { count += 1 }
        if let trailer = d.trailerUrl, URL(string: trailer) != nil { count += 1 }
        if [.movie, .episode, .show, .season].contains(d.type) { count += 1 }
        return count
    }

    @ViewBuilder
    private func actionIcons(_ d: ItemDetail) -> some View {
        #if os(iOS)
        if pad {
            // Egen HStack i AnyView, så typen holdes grunn; iPhone bruker de samme knappene som før (uendret)
            AnyView(HStack(alignment: .top, spacing: 0) { padActionIcons(d) })
        } else {
            standardActionIcons(d)
        }
        #else
        standardActionIcons(d)
        #endif
    }

    #if os(iOS)
    /// iPad i Plex-rekkefølgen: Start på nytt, Legg til i favoritter (bokmerke, som «Watchlist»), Se trailer, Merk som
    /// sett, Last ned og Mer (⋮). Cast står oppe til høyre, som hos Plex.
    @ViewBuilder
    private func padActionIcons(_ d: ItemDetail) -> some View {
        if resumeInfo(d) != nil {
            labeledButton("arrow.counterclockwise", label: "Start på nytt") { play(d, fromStart: true) }
        }
        labeledButton(d.userData.favorite ? "bookmark.fill" : "bookmark",
                      label: d.userData.favorite ? "I favoritter" : "Legg til i favoritter") {
            Task { await toggleFavorite(d) }
        }
        if let trailer = d.trailerUrl, let url = URL(string: trailer) {
            labeledButton("film", label: "Se trailer") { openURL(url) }
        }
        labeledButton(d.userData.played ? "checkmark.circle.fill" : "checkmark.circle",
                      label: d.userData.played ? "Merk som usett" : "Merk som sett") {
            Task { await togglePlayed(d) }
        }
        downloadAction(d)
        VStack(spacing: captionSpacing) {
            Menu {
                moreMenuItems(d)
            } label: {
                actionCircle("ellipsis", interactive: false)
            }
            .skjoldPlainButton()
            .menuIndicator(.hidden)
            .accessibilityLabel("Flere valg")
            actionCaption("Mer")
                .accessibilityHidden(true)
        }
    }
    #endif

    @ViewBuilder
    private func standardActionIcons(_ d: ItemDetail) -> some View {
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
        .skjoldPlainButton()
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
            .skjoldPlainButton()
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
    /// iPad (Plex): 6 fra sirkelen til etiketten.
    private var captionSpacing: CGFloat { pad ? 6 : 8 }

    private func actionCircle(_ symbol: String, interactive: Bool = true) -> some View {
        Image(systemName: symbol)
            .font(.system(size: pad ? 19 : 21, weight: pad ? .regular : .medium))
            .rotationEffect(.degrees(pad && symbol == "ellipsis" ? 90 : 0))
            .contentTransition(.symbolEffect(.replace))
            // Favoritt / sett / lastet ned: a small bounce when the state flips (not with Reduce Motion).
            .symbolEffect(.bounce, value: reduceMotion ? "" : symbol)
            .foregroundStyle(.white)
            .frame(width: actionCircleSize, height: actionCircleSize)
            .modifier(ActionCircleBackground(flat: pad, interactive: interactive))
    }

    /// iPad (Plex): 10 pt grått, linjeavstand 14, høyst to linjer i 72 pt.
    private func actionCaption(_ label: String) -> some View {
        Text(label)
            .font(pad ? .system(size: 10, weight: .regular) : .caption.weight(.medium))
            .lineSpacing(pad ? 2 : 0)
            .foregroundStyle(.white.opacity(pad ? 0.6 : 0.7))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .truncationMode(.tail)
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
                            .modifier(ActionCircleBackground(flat: pad, interactive: true))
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
        // «Medieinfo»: filer, spor og undertekster (serier og sesonger: episodene)
        Button { sheet = .mediainfo } label: { Label("Medieinfo", systemImage: "info.circle") }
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

    /// iPad (Plex): 14 pt, etikettene grå i en kolonne på 303 (verdiene starter 351 fra kanten), 30 mellom radene,
    /// undertekstvalget i gull uten pil.
    private func techTable(_ d: ItemDetail, source: MediaSource) -> some View {
        // iPhone (Plex): 14,5 pt, etikettene i en kolonne på 116, 30,5 fra rad til rad
        Grid(alignment: .leading, horizontalSpacing: phone ? 0 : (compact ? 24 : (pad ? 0 : 60)),
             verticalSpacing: phone ? 13.2 : (pad ? 13.3 : 18)) {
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
                        if !pad && !phone {
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                        }
                    }
                    .foregroundStyle(pad ? PadPlexColor.yellow : (phone ? PadPlexColor.phoneYellow : Theme.accent))
                }
                .menuStyle(.button)
                .skjoldPlainButton()
                #if !os(tvOS)
                .menuIndicator(.hidden)
                #endif
            }
        }
        .font(phone ? .system(size: 14.5, weight: .regular) : (pad ? .system(size: 14, weight: .regular) : (compact ? .body : .title3)))
        .foregroundStyle(.white.opacity(pad || phone ? 0.85 : 0.92))
    }

    private func techLabel(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white.opacity(pad || phone ? 0.6 : 0.55))
            .frame(minWidth: phone ? 116 : (compact ? 110 : (pad ? 303 : 280)), alignment: .leading)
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
        // iPad (Plex): «8 episoder» i Sora 20 halvfet, radene 8 under
        VStack(alignment: .leading, spacing: pad ? 8 : 16) {
            HStack {
                Text(episodes.isEmpty ? "Episoder" : "\(episodes.count) episoder")
                    .font(pad ? .padHeading : .title2.weight(.bold))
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
                                Text(Format.episodeTitle(episode))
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
                    // iPad (Plex): 70 høye rader med 8,5 over og under, ingen nedlastingsknapp på raden (den ligger i
                    // hurtigmenyen og på episodesiden)
                    EpisodeRow(item: episode, onDownload: pad ? nil : { downloadTarget = episode }, pad: pad)
                        .padding(.vertical, pad ? 8.5 : 12)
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

    /// iPad: «Rolleliste og stab ›» – runde portretter 135 pt, 16 mellom, 15 fra overskriften (Plex: 21 fra
    /// grunnlinjen). Regi, skapt av og manus først, så skillelinjen og skuespillerne (som på de andre klientene).
    /// Overskriften åpner hele listen.
    @ViewBuilder
    private func padCreditsRow(crew: [Credit], cast: [Credit]) -> some View {
        #if os(iOS)
        if !crew.isEmpty || !cast.isEmpty {
            VStack(alignment: .leading, spacing: 15) {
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
        if d.type == .episode {
            showEpisodePicker = true
            return
        }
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
        // Siden tegnes straks fra detaljen som sist ble hentet (RecentDetails), og oppdateres når svaret kommer.
        if detail == nil, let recent = model.api.recentItem(itemId) {
            detail = recent
        }
        let version = model.libraryVersion
        do {
            let api = model.api
            let d = try await api.item(itemId)
            detail = d
            errorMessage = nil
            // Det som bare avhenger av elementet, hentes samtidig: sesongene/episodene, «lignende» og (iPhone) ekstra.
            let id = d.id
            let embeddedSeasons = d.seasons ?? []
            let needsChildren = d.type == .season || (d.type == .show && embeddedSeasons.isEmpty)
            let wantsSimilar = d.type == .movie || d.type == .show
            // Ny innlasting av en serie med valgt sesong: episodene hentes sammen med resten.
            let reloadSeasonId: String? = d.type == .show ? selectedSeasonId : nil
            async let childList = fetchIf(needsChildren) { try await api.children(id) }
            async let similarList = fetchIf(wantsSimilar) { try await api.similar(id) }
            async let seasonEpisodes = fetchIf(reloadSeasonId != nil) { try await api.children(reloadSeasonId ?? "") }
            #if os(iOS)
            let wantsPhoneExtras = phone
            async let phoneExtras = fetchPhoneExtras(api, d, enabled: wantsPhoneExtras)
            #endif
            let children = await childList
            let similarItems = await similarList
            let reloadedEpisodes = await seasonEpisodes
            guard !Task.isCancelled else { return }
            if d.type == .show {
                seasons = embeddedSeasons.isEmpty ? (children ?? []) : embeddedSeasons
                if selectedSeasonId == nil || !seasons.contains(where: { $0.id == selectedSeasonId }) {
                    // `.task(id: selectedSeasonId)` henter episodene for den nye sesongen
                    selectedSeasonId = d.nextUp?.seasonId
                        ?? seasons.first(where: { ($0.seasonNumber ?? 0) > 0 })?.id
                        ?? seasons.first?.id
                } else if let list = reloadedEpisodes, let seasonId = reloadSeasonId, seasonId == selectedSeasonId {
                    episodes = list
                    episodesSeasonId = seasonId
                }
            } else if d.type == .season {
                episodes = children ?? []
            }
            if wantsSimilar {
                similar = similarItems ?? []
            }
            #if os(iOS)
            // iPhone-radene (vurdering, ekstra, studio, «Mer med») kommer når de er klare, uten å holde igjen resten
            if let extrasResult = await phoneExtras {
                guard !Task.isCancelled else { return }
                applyPhoneExtras(extrasResult)
            }
            #endif
            loaded.mark(version)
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
        if let list = try? await model.api.children(seasonId), !Task.isCancelled {
            episodes = list
            episodesSeasonId = seasonId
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
            (d.thumbUrl, ImageWidth.smallThumb), (d.backdropUrl, ImageWidth.smallThumb),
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

/// Bakgrunnen til de runde knappene på detaljsiden. iPad (Plex, målt med PIL): en flat, matt sirkel med hvitt 10 %
/// over fargefeltet – ikke glass (eierens ønske 1.12.2026). Ellers Liquid Glass med hvitt 10 % som før.
private struct ActionCircleBackground: ViewModifier {
    let flat: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        if flat {
            content.background(Circle().fill(Color.white.opacity(0.10)))
        } else {
            content.skjoldGlass(.clear, in: Circle(), tint: Color.white.opacity(0.10), interactive: interactive)
        }
    }
}

#if os(iOS)
/// Dra ned for å lukke: lukker når fingeren slippes mens siden er dratt langt nok ned (iOS 18+).
private struct PullToDismissRelease: ViewModifier {
    let armed: Bool
    let onRelease: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { old, new in
                if old == .interacting, new != .interacting, armed { onRelease() }
            }
        } else {
            content
        }
    }
}
#endif

#if os(iOS)
/// iPhone-detaljsidens ekstra rader, hentet samtidig (se `fetchPhoneExtras`).
struct PhoneExtrasResult {
    var userRating: Int?
    /// Film eller serie: bare da gjelder ekstra, studio og «Mer med».
    var related = false
    var extras: [ItemExtra] = []
    var studio: (name: String, items: [ItemSummary])?
    var moreWith: (credit: Credit, items: [ItemSummary])?
}

/// Brukerens vurdering, «Trailere og ekstra», «Mer fra <studio>» og «Mer med <skuespiller>» – alle forespørslene
/// går samtidig (før: etter hverandre). nil når `enabled` er usann (ikke iPhone).
func fetchPhoneExtras(_ api: APIClient, _ d: ItemDetail, enabled: Bool) async -> PhoneExtrasResult? {
    guard enabled else { return nil }
    let id = d.id
    let related = d.type == .movie || d.type == .show
    var studioName: String?
    var studioQuery = ItemQuery()
    if related, let studio = d.studios.first, !studio.isEmpty {
        studioName = studio
        studioQuery.types = [d.type.rawValue]
        studioQuery.studio = studio
        studioQuery.sort = .rating
        studioQuery.ascending = false
        studioQuery.limit = 21
    }
    let query = studioQuery
    let hasStudio = studioName != nil
    let cast: [Credit] = related ? Array(d.cast.prefix(3)) : []
    let personIds = cast.map(\.personId)

    async let rating = fetchIf(true) { try await api.userRating(id) }
    async let extraList = fetchIf(related) { try await api.extras(id) }
    async let studioPage = fetchIf(hasStudio) { try await api.items(query) }
    // De tre øverste i rollelisten hentes samtidig; rekkefølgen beholdes
    async let people = withTaskGroup(of: (Int, PersonDetail?).self, returning: [PersonDetail?].self) { group in
        for (index, personId) in personIds.enumerated() {
            group.addTask { (index, try? await api.person(personId)) }
        }
        var list = [PersonDetail?](repeating: nil, count: personIds.count)
        for await (index, person) in group { list[index] = person }
        return list
    }

    var result = PhoneExtrasResult()
    result.userRating = (await rating) ?? nil
    result.related = related
    guard related else { return result }
    result.extras = (await extraList) ?? []
    if let studioName {
        let items = ((await studioPage)?.items ?? []).filter { $0.id != id }
        result.studio = (name: studioName, items: Array(items.prefix(20)))
    }
    // Den første av de tre øverste i rollelisten som har vært med i noe annet i biblioteket
    let found = await people
    for (index, credit) in cast.enumerated() {
        guard let person = found[index] else { continue }
        let items = PhoneFormat.dedupe(person.items.map(\.summary).filter { $0.id != id && ($0.type == .movie || $0.type == .show) })
        if !items.isEmpty {
            result.moreWith = (credit: credit, items: items)
            break
        }
    }
    return result
}
#endif
