#if os(macOS)
import SwiftUI
import AppKit

// Detaljsidene for filmer, serier, sesonger og episoder som på web (web/src/pages/detail/DetailPage.tsx): sidehodet
// (bibliotek + server, bilde/fargetone, plakatstørrelse, rutenett), plakat til venstre og informasjon til høyre, så
// «Sesonger» / episodene, «Skuespillere og team» (team | SKUESPILLERE), «Ekstra» og «Lignende». Hele innholdsfeltet
// tones med fargene fra bildet.

struct MacDetailPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let itemId: String
    @State private var detail: ItemDetail?
    @State private var error: String?

    var body: some View {
        Group {
            if let detail {
                MacDetailView(detail: detail) { updated in self.detail = updated } reload: {
                    Task { await load() }
                }
                .id(detail.id)
            } else if let error {
                ScrollView { WebErrorState(message: error) { Task { await load() } }.padding(.top, 40) }
            } else {
                WebLoader()
            }
        }
        .task(id: "\(itemId)-\(model.libraryVersion)") { await load() }
    }

    private func load() async {
        do {
            detail = try await model.api.item(itemId)
            error = nil
        } catch is CancellationError {
        } catch {
            if detail == nil { self.error = error.localizedDescription }
        }
    }
}

private enum MacDetailSheet: String, Identifiable {
    case identify, edit, segments, subtitles, rating, mediainfo
    var id: String { rawValue }
}

private struct MacDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(MacShellData.self) private var data
    let detail: ItemDetail
    let setDetail: (ItemDetail) -> Void
    let reload: () -> Void

    private var size = MacPosterSize()
    @AppStorage("skjold.detailBackdrop") private var showBackdrop = false
    @State private var tint: Color?
    @State private var episodes: [ItemSummary]?
    @State private var similar: [ItemSummary] = []
    @State private var extras: [MacExtra] = []
    @State private var parentExtras: [MacExtra] = []
    @State private var inheritedTrailer: String?
    @State private var myRating: Int?
    @State private var subChoice = "auto"
    @State private var versionId: String?
    @State private var sheet: MacDetailSheet?
    @State private var downloadTarget: ItemSummary?
    @State private var confirmDelete = false
    @State private var canDelete = false
    @State private var overviewOpen = false
    @State private var busy = false
    @State private var moreHover = false
    @State private var theme = MacThemeMusic.shared

    init(detail: ItemDetail, setDetail: @escaping (ItemDetail) -> Void, reload: @escaping () -> Void) {
        self.detail = detail
        self.setDetail = setDetail
        self.reload = reload
    }

    // MARK: Typer

    private var isShow: Bool { detail.type == .show }
    private var isSeason: Bool { detail.type == .season }
    private var isEpisode: Bool { detail.type == .episode }
    private var isMovie: Bool { detail.type == .movie }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                background
                    .padding(.trailing, WebUI.shellGap)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        top(width: geo.size.width)
                            .padding(.horizontal, WebUI.gutter)
                            .padding(.top, 8)
                        sections
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
        }
        .task(id: detail.id) { await loadExtras() }
        .task(id: "\(detail.id)-tint-\(showBackdrop)") {
            let url = model.api.imageURL(detail.posterUrl ?? detail.backdropUrl ?? detail.thumbUrl, width: ImageWidth.thumb)
            let color = await ArtworkTint.color(for: url)
            withAnimation(.easeInOut(duration: 0.48)) { tint = color }
        }
        .onAppear(perform: consumePendingAction)
        .onDisappear { theme.release(fade: true) }
        .sheet(item: $sheet) { kind in sheetContent(kind) }
        .confirmationDialog("Last ned for reise – velg kvalitet",
                            isPresented: Binding(get: { downloadTarget != nil }, set: { if !$0 { downloadTarget = nil } }),
                            titleVisibility: .visible, presenting: downloadTarget) { target in
            // «Last ned for reise»: fire enkle valg først, så de andre kvalitetene
            ForEach(TravelPreset.all) { preset in
                Button(preset.label) { startDownload(target, quality: preset.quality) }
            }
            ForEach(TravelPreset.others(model.qualities)) { quality in
                Button(quality.label) { startDownload(target, quality: quality.id) }
            }
            Button("Avbryt", role: .cancel) {}
        } message: { target in
            Text(target.type == .season ? "Alle episoder i \(target.title.lowercased()) lastes ned." : target.title)
        }
        .alert("Slette «\(detail.title)» fra disken?", isPresented: $confirmDelete) {
            Button("Slett", role: .destructive) { Task { await deleteMedia() } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Filene slettes for godt og kan ikke gjenopprettes.")
        }
    }

    // MARK: Bakgrunn

    /// Fargetonen fra bildet (eller bakgrunnsbildet uskarpt), med avrundede hjørner øverst som på web.
    private var background: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12)
        let a = tint ?? Color(macHex: 0x26262A)
        return ZStack {
            WebUI.bg
            if showBackdrop {
                Color(macHex: 0x0D0D0E)
                RemoteImage(url: model.api.imageURL(bgPath, width: 1280), contentMode: .fill, placeholderSymbol: nil)
                    .blur(radius: 28)
                    .saturation(1.15)
                    .opacity(0.55)
                    .padding(-40)
            } else {
                GeometryReader { geo in
                    ZStack {
                        LinearGradient(colors: [a.opacity(0.55), WebUI.bg], startPoint: .top, endPoint: .bottom)
                        RadialGradient(colors: [a, a.opacity(0)], center: .topLeading, startRadius: 0,
                                       endRadius: max(geo.size.width, geo.size.height) * 0.8)
                        RadialGradient(colors: [a.opacity(0.7), a.opacity(0)], center: .topTrailing, startRadius: 0,
                                       endRadius: max(geo.size.width, geo.size.height) * 0.75)
                    }
                }
            }
            LinearGradient(stops: [
                .init(color: Color(macHex: 0x0B0B0C, opacity: 0), location: 0),
                .init(color: Color(macHex: 0x0B0B0C, opacity: 0.25), location: 0.55),
                .init(color: Color(macHex: 0x0B0B0C, opacity: 0.7), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }

    private var bgPath: String? { detail.backdropUrl ?? (isEpisode ? detail.thumbUrl : nil) ?? detail.posterUrl }

    // MARK: Sidehodet

    private var library: MacLibraryRef { data.library(for: isMovie ? .movie : .show) }

    private var header: some View {
        MacPageHeader(title: library.name, subtitle: model.serverInfo?.name ?? "Skjold",
                      onTitle: { router.go(.library(library, tab: .recommended, filters: .none)) },
                      menu: AnyView(MacLibraryMenu(library: library))) {
            if isEpisode || isSeason { MacSiblingStepper(detail: detail) }
            WebIconButton(systemImage: "photo", label: showBackdrop ? "Vis fargetone i bakgrunnen" : "Vis bakgrunnsbilde",
                          size: 36, iconSize: 16, isOn: showBackdrop) { showBackdrop.toggle() }
            WebSizeSlider()
            WebIconButton(systemImage: "square.grid.3x3.fill", label: "Vis hele biblioteket", size: 36, iconSize: 15) {
                router.go(.library(library, tab: .library, filters: .none))
            }
        }
    }

    // MARK: Toppen

    private func top(width: CGFloat) -> some View {
        let windowWidth = width + WebUI.sidebarWidth
        let artWidth = min(isEpisode ? 340 : 260, max(isEpisode ? 230 : 180, windowWidth * (isEpisode ? 0.20 : 0.17)))
        return HStack(alignment: .top, spacing: min(40, max(24, windowWidth * 0.024))) {
            artColumn.frame(width: artWidth)
            info(heroSize: WebUI.heroSize(for: windowWidth))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var artColumn: some View {
        let art = isEpisode ? (detail.thumbUrl ?? detail.backdropUrl) : detail.posterUrl
        let progress = (isEpisode || isMovie) && !detail.userData.played ? detail.userData.progress : 0
        let unplayed = (isShow || isSeason) && !detail.userData.played ? (detail.unplayedCount ?? 0) : 0
        let caption = artCaption
        let shape = UnevenRoundedRectangle(topLeadingRadius: caption == nil ? 4 : WebUI.rSM, bottomLeadingRadius: caption == nil ? 4 : 0,
                                           bottomTrailingRadius: caption == nil ? 4 : 0, topTrailingRadius: caption == nil ? 4 : WebUI.rSM)
        return VStack(spacing: 0) {
            MacDetailPoster(url: model.api.imageURL(art, width: isEpisode ? 780 : 500), title: mainTitle,
                            aspect: isEpisode ? 16.0 / 9.0 : 2.0 / 3.0, played: detail.userData.played, unplayed: unplayed,
                            progress: progress, canPlay: playTarget != nil) { playNow() }
                .clipShape(shape)
            if let caption {
                HStack(spacing: 8) { caption }
                    .font(.web(WebUI.fsControl, .medium))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).fill(Color.black.opacity(0.4)))
            }
        }
    }

    private var artCaption: AnyView? {
        let sett = AnyView(HStack(spacing: 6) { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)); Text("Sett") })
        if isShow {
            if let next = detail.nextUp { return AnyView(Text("Neste — \(code(next))")) }
            return detail.userData.played ? sett : nil
        }
        if isSeason {
            if let target = seasonTarget, !detail.userData.played { return AnyView(Text("Neste — \(code(target))")) }
            return detail.userData.played ? sett : nil
        }
        if detail.userData.played { return sett }
        return remaining.map { AnyView(Text($0)) }
    }

    private func code(_ item: ItemSummary) -> String {
        [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func info(heroSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let showId = (isEpisode || isSeason) ? detail.showId : nil {
                    Button { router.go(.item(showId)) } label: { Text(mainTitle) }
                        .skjoldPlainButton()
                } else {
                    Text(mainTitle)
                }
            }
            .font(.system(size: heroSize, weight: .bold))
            .tracking(-heroSize * 0.02)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: min(24, max(18, heroSize * 0.66)), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .padding(.top, 4)
            }
            if isEpisode { episodeLine }
            metaRow.padding(.top, 8)
            if let genres = genreLine {
                Text(genres)
                    .font(.web(WebUI.fsBody))
                    .foregroundStyle(WebUI.text2)
                    .padding(.top, 6)
            }
            ratingsRow.padding(.top, 16)
            actions.padding(.top, 20)
            if let tagline = detail.tagline, !tagline.isEmpty {
                Text(tagline)
                    .font(.web(WebUI.fsBody).italic())
                    .foregroundStyle(WebUI.text2)
                    .padding(.top, 22)
            }
            if let overview = detail.overview, !overview.isEmpty {
                overviewView(overview)
                    .padding(.top, detail.tagline?.isEmpty == false ? 6 : 18)
            }
            yourActivity.padding(.top, 20)
            techTable.padding(.top, 24)
        }
    }

    private var mainTitle: String { (isEpisode || isSeason) ? (detail.showTitle ?? detail.title) : detail.title }

    private var subtitle: String? {
        if isEpisode { return detail.title }
        if isSeason { return detail.title.isEmpty ? "Sesong \(detail.seasonNumber ?? 0)" : detail.title }
        return nil
    }

    private var episodeLine: some View {
        HStack(spacing: 16) {
            HStack(spacing: 0) {
                if let s = detail.seasonNumber {
                    if let seasonId = detail.seasonId {
                        Button("Sesong \(s)") { router.go(.item(seasonId)) }.skjoldPlainButton()
                    } else {
                        Text("Sesong \(s)")
                    }
                }
                if detail.seasonNumber != nil, detail.episodeNumber != nil { Text(" · ") }
                if let e = detail.episodeNumber {
                    Text("Episode \(e)" + ((detail.episodeEnd.map { $0 != e ? "–\($0)" : "" }) ?? ""))
                }
            }
            if let aired = Format.date(detail.premiereDate) {
                Text("Sendt \(aired)").foregroundStyle(WebUI.text2)
            }
            if let remaining { Text(remaining).foregroundStyle(WebUI.accent) }
        }
        .font(.web(WebUI.fsBody, .medium))
        .padding(.top, 8)
    }

    private var metaRow: some View {
        let episodesCount = isSeason ? (episodes?.count ?? detail.childCount) : nil
        let year = (isShow || isSeason) ? (detail.year ?? detail.premiereDate.flatMap { Int($0.prefix(4)) }) : nil
        return MacFlowLayout(spacing: 16) {
            if let age = detail.officialRating, !age.isEmpty {
                Text(age)
                    .font(.webMono(WebUI.fsSmall))
                    .foregroundStyle(Color(macHex: 0x111111))
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
            }
            if isMovie, let date = Format.date(detail.premiereDate) { Text(date) }
            if let year { Text(String(year)) }
            if isMovie || isEpisode, let runtime = Format.runtime(detail.runtime) { Text(runtime) }
            if isMovie, let remaining { Text(remaining).foregroundStyle(WebUI.accent) }
            if let episodesCount, episodesCount > 0 { Text("\(episodesCount) \(episodesCount == 1 ? "episode" : "episoder")") }
            if isShow, let seasons = detail.childCount, seasons > 0 { Text("\(seasons) \(seasons == 1 ? "sesong" : "sesonger")") }
        }
        .font(.web(WebUI.fsBody))
        .foregroundStyle(Color.white.opacity(0.9))
    }

    /// «Familie, Drama og mer».
    private var genreLine: String? {
        let g = detail.genres
        if g.isEmpty { return nil }
        if g.count <= 2 { return g.joined(separator: " og ") }
        return g.prefix(2).joined(separator: ", ") + " og mer"
    }

    private var ratingsRow: some View {
        MacFlowLayout(spacing: 8) {
            if let rating = Format.rating(detail.rating) {
                chip {
                    Text("★").foregroundStyle(WebUI.accent)
                    Text(rating)
                }
                .help("Snittvurdering fra TMDB")
                if let r = detail.rating {
                    chip {
                        Text("TMDB").font(.webMono(WebUI.fsLabel)).foregroundStyle(WebUI.text2)
                        Text("\(Int((r * 10).rounded())) %")
                    }
                    .help("Publikumsvurdering på TMDB")
                }
            }
            if let mine = myRating {
                let stars = Int((Double(mine) / 2).rounded())
                chip {
                    Text("Din").font(.webMono(WebUI.fsLabel)).foregroundStyle(WebUI.text2)
                    HStack(spacing: 0) {
                        Text(String(repeating: "★", count: stars)).foregroundStyle(WebUI.accent)
                        Text(String(repeating: "★", count: max(0, 5 - stars))).foregroundStyle(WebUI.text3)
                    }
                }
                .help("Din vurdering")
            }
            ForEach(qualityBadges, id: \.self) { WebQualityBadge(text: $0, inline: true) }
            Button { sheet = .rating } label: {
                HStack(spacing: 6) {
                    Image(systemName: "star").font(.system(size: 13))
                    Text(myRating != nil ? "Endre vurdering" : "Gi vurdering")
                }
                .font(.web(WebUI.fsControl, .medium))
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 13)
                .frame(height: 30)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
        }
    }

    private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .font(.web(WebUI.fsBody, .semibold))
            .monospacedDigit()
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Color.white.opacity(0.09)))
    }

    private var qualityBadges: [String] {
        if let versionId, let source, source.id == versionId, source.id != detail.mediaSources.first?.id { return source.badges }
        return detail.badges.isEmpty ? (source?.badges ?? []) : detail.badges
    }

    // MARK: Handlinger

    private var actions: some View {
        HStack(spacing: 4) {
            if playTarget != nil {
                Button(action: playNow) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 15))
                        Text(resumeAt > 0 ? "Fortsett" : "Spill av")
                    }
                    .padding(.leading, -2)
                    .padding(.trailing, 2)
                }
                .buttonStyle(.webPlay)
                .padding(.trailing, 10)
            } else if isSeason && episodes == nil {
                ProgressView().controlSize(.small).frame(width: 90, height: 38)
            }
            HStack(spacing: 4) {
                action(detail.userData.favorite ? "bookmark.fill" : "bookmark",
                       detail.userData.favorite ? "Fjern fra favoritter" : "Legg til i favoritter",
                       isOn: detail.userData.favorite) { Task { await toggleFavorite() } }
                if trailerAvailable {
                    action("film", "Spill av trailer") { playTrailer() }
                }
                action(detail.userData.played ? "checkmark.circle.fill" : "checkmark.circle",
                       detail.userData.played ? "Sett – merk som usett" : "Merk som sett",
                       isOn: detail.userData.played, size: 22) { Task { await togglePlayed() } }
                action("arrow.down.to.line", "Last ned") { downloadTarget = isShow ? nil : detail.summary }
                    .disabled(isShow)
                if model.isAdmin {
                    action("pencil", "Rediger") { sheet = .edit }
                }
                action("square.and.arrow.up", "Del – kopier lenke") { share() }
                moreMenu
                if theme.available(for: themeOwner) {
                    action(theme.muted ? "speaker.slash" : "speaker.wave.2", theme.muted ? "Slå på temamusikken" : "Demp temamusikken",
                           isOn: !theme.muted) { theme.toggleMute() }
                }
            }
            if busy { ProgressView().controlSize(.small).padding(.leading, 6) }
        }
    }

    private func action(_ symbol: String, _ label: String, isOn: Bool = false, size: CGFloat = 19,
                        perform: @escaping () -> Void) -> some View {
        WebIconButton(systemImage: symbol, label: label, size: 40, iconSize: size, isOn: isOn, action: perform)
    }

    /// «Flere valg» – samme valg og rekkefølge som på web.
    private var moreMenu: some View {
        Menu {
            if let target = playTarget {
                Button { Task { await PartySession.shared.start(with: target) } } label: {
                    Label("Start «Se sammen» med denne", systemImage: "person.2")
                }
                if resumeAt > 0 {
                    Button { play(target, fromStart: true) } label: { Label("Spill av fra start", systemImage: "gobackward") }
                }
            }
            if !isShow, let showId = detail.showId {
                Button { router.go(.item(showId)) } label: { Label("Gå til serie", systemImage: "tv") }
            }
            if isEpisode, let seasonId = detail.seasonId {
                Button { router.go(.item(seasonId)) } label: { Label("Gå til sesong", systemImage: "list.bullet") }
            }
            if isMovie || isEpisode {
                Button { sheet = .subtitles } label: { Label("Undertekster", systemImage: "captions.bubble") }
            }
            Button { sheet = .mediainfo } label: { Label("Medieinfo", systemImage: "info.circle") }
            Button { router.collectionPickerItem = detail.summary } label: { Label("Legg til i samling …", systemImage: "square.stack") }
            if model.isAdmin {
                Divider()
                if isMovie || isShow {
                    Button { sheet = .identify } label: { Label("Fiks treff", systemImage: "link") }
                }
                Button { sheet = .edit } label: { Label("Rediger metadata", systemImage: "pencil") }
                Button { Task { await refresh() } } label: { Label("Oppdater metadata", systemImage: "arrow.clockwise") }
                if isMovie || isEpisode {
                    Button { sheet = .segments } label: { Label("Rediger intro/rulletekst", systemImage: "scissors") }
                }
                if canDelete {
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Slett fra disk", systemImage: "trash") }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 40, height: 40)
                .background(Circle().fill(moreHover ? WebUI.fillHover : .clear))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { moreHover = $0 }
        .animation(.easeOut(duration: 0.14), value: moreHover)
        .help("Flere valg")
        .accessibilityLabel("Flere valg")
    }

    // MARK: Omtale, aktivitet, teknisk

    private func overviewView(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.web(WebUI.fsBody))
                .lineSpacing(5)
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(overviewOpen ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if text.count > 220 || overviewOpen {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { overviewOpen.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(overviewOpen ? "Mindre" : "Mer")
                        Image(systemName: overviewOpen ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold))
                    }
                    .font(.web(WebUI.fsControl, .semibold))
                    .foregroundStyle(WebUI.text)
                }
                .skjoldPlainButton()
            }
        }
        .frame(maxWidth: 860, alignment: .leading)
    }

    private var yourActivity: some View {
        let ud = detail.userData
        var parts: [String] = []
        let last = Format.date(ud.lastPlayedAt)
        if isShow || isSeason {
            if ud.played { parts.append("Du har sett alt") } else if ud.progress > 0 { parts.append("\(Int(ud.progress * 100)) % sett") }
            if let last { parts.append("sist sett \(last)") }
        } else {
            if let last { parts.append("\(ud.played ? "Sett" : "Sist spilt av") \(last)") }
            if ud.playCount > 0 { parts.append("spilt av \(ud.playCount) \(ud.playCount == 1 ? "gang" : "ganger")") }
            if let remaining { parts.append(remaining) }
        }
        if parts.isEmpty { parts.append("Ikke sett ennå") }
        let text = parts.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            Text("Aktivitet fra deg").font(.web(WebUI.fsBody, .semibold))
            HStack(spacing: 12) {
                CurrentProfileAvatar(size: 32)
                Text(text.prefix(1).uppercased() + text.dropFirst())
                    .font(.web(WebUI.fsBody))
                    .foregroundStyle(WebUI.text2)
            }
        }
    }

    @ViewBuilder
    private var techTable: some View {
        let directors = detail.directors, writers = detail.writers, creators = detail.creators
        if isMovie || isEpisode {
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 10) {
                    if !directors.isEmpty { techRow("Regi") { people(Array(directors.prefix(3))) } }
                    if !writers.isEmpty { techRow("Manus") { people(Array(writers.prefix(4))) } }
                    if isEpisode, !creators.isEmpty { techRow("Skapt av") { people(Array(creators.prefix(3))) } }
                    if !detail.studios.isEmpty { techRow(isEpisode ? "Kanal" : "Studio") { Text(detail.studios.prefix(3).joined(separator: ", ")) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    if detail.mediaSources.count > 1, let source { techRow("Versjon") { versionMenu(source) } }
                    if let video = videoLabel { techRow("Video") { Text(video) } }
                    if let audio = audioLabel { techRow("Lyd") { Text(audio) } }
                    if source != nil { techRow("Undertekster") { subtitleMenu } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 860, alignment: .leading)
        } else if isShow || isSeason {
            let showCreators = creators.isEmpty && isShow ? writers : creators
            if !showCreators.isEmpty || !detail.studios.isEmpty || detail.status != nil || detail.premiereDate != nil {
                HStack(alignment: .top, spacing: 40) {
                    VStack(alignment: .leading, spacing: 10) {
                        if !showCreators.isEmpty { techRow("Skapt av") { people(Array(showCreators.prefix(4))) } }
                        if !detail.studios.isEmpty { techRow("Kanal") { Text(detail.studios.prefix(3).joined(separator: ", ")) } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 10) {
                        if isShow, let status = detail.status {
                            techRow("Status") { Text(status == "Ended" ? "Avsluttet" : status == "Returning Series" ? "Pågående" : status) }
                        }
                        if let premiere = Format.date(detail.premiereDate) {
                            techRow(isShow ? "Første episode" : "Premiere") { Text(premiere) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 860, alignment: .leading)
            }
        }
    }

    private func techRow<Content: View>(_ label: String, @ViewBuilder _ value: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(WebUI.text2).frame(width: 110, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.web(WebUI.fsBody))
    }

    private func people(_ list: [Credit]) -> some View {
        MacFlowLayout(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, credit in
                Button { router.go(.person(credit.personId)) } label: {
                    Text(credit.name + (index < list.count - 1 ? ", " : ""))
                }
                .skjoldPlainButton()
            }
        }
    }

    private var subtitleTracks: [SubtitleTrack] { source?.subtitleTracks ?? [] }

    private var subtitleMenu: some View {
        Menu {
            Button { subChoice = "auto" } label: { checked("Automatisk (fra innstillinger)", subChoice == "auto") }
            Button { subChoice = "off" } label: { checked("Av", subChoice == "off") }
            ForEach(subtitleTracks) { track in
                Button { subChoice = track.id } label: { checked(track.displayName, subChoice == track.id) }
            }
        } label: {
            pickLabel(subLabel)
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func versionMenu(_ current: MediaSource) -> some View {
        Menu {
            ForEach(Array(detail.mediaSources.enumerated()), id: \.element.id) { index, s in
                Button {
                    versionId = index == 0 ? nil : s.id
                    subChoice = "auto"
                } label: { checked(versionName(s, index), s.id == current.id) }
            }
        } label: {
            pickLabel(versionName(current, detail.mediaSources.firstIndex(of: current) ?? 0))
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func pickLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 7))
        }
        .font(.web(WebUI.fsBody, .semibold))
        .foregroundStyle(WebUI.accent)
    }

    @ViewBuilder
    private func checked(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func versionName(_ s: MediaSource, _ index: Int) -> String {
        let file = (s.path as NSString).lastPathComponent
        let badges = s.badges.prefix(2).joined(separator: " ")
        return badges.isEmpty ? (file.isEmpty ? "Versjon \(index + 1)" : file) : "\(badges) – \(file)"
    }

    private var subLabel: String {
        switch subChoice {
        case "off": return "Av"
        case "auto": return model.preferences.subtitleMode == .off || subtitleTracks.isEmpty ? "Av" : "Auto"
        default: return subtitleTracks.first { $0.id == subChoice }?.displayName ?? "Auto"
        }
    }

    private var source: MediaSource? {
        detail.mediaSources.first { $0.id == versionId } ?? detail.mediaSources.first
    }

    /// «4K (HEVC Main 10 HDR10)»
    private var videoLabel: String? {
        guard let v = source?.video else { return nil }
        let h = max(v.height, Int((Double(v.width) * 9 / 16).rounded()))
        let res = v.width >= 3200 || h >= 2000 ? "4K" : h >= 1400 ? "1440p" : h >= 1000 ? "1080p" : h >= 700 ? "720p" : h >= 560 ? "576p" : "\(v.height)p"
        let codecs = ["hevc": "HEVC", "h265": "HEVC", "h264": "H.264", "avc": "H.264", "av1": "AV1", "vp9": "VP9", "mpeg2video": "MPEG-2", "mpeg4": "MPEG-4"]
        let codec = codecs[v.codec.lowercased()] ?? v.codec.uppercased()
        let hdr: String? = v.hdr == .sdr ? nil : (v.hdr == .dolbyVision ? "Dolby Vision" : v.hdr.rawValue)
        return "\(res) (\([codec, v.profile, hdr].compactMap { $0 }.joined(separator: " ")))"
    }

    /// «Norsk (EAC3 5.1)»
    private var audioLabel: String? {
        guard let a = source?.audioTracks.first(where: { $0.default }) ?? source?.audioTracks.first else { return nil }
        let atmos = (a.title ?? "").lowercased().contains("atmos") ? " + Atmos" : ""
        return "\(Lang.name(a.language)) (\(a.codec.uppercased()) \(Format.channels(a.channels))\(atmos))"
    }

    // MARK: Seksjonene under

    @ViewBuilder
    private var sections: some View {
        if isShow, let seasons = detail.seasons, !seasons.isEmpty {
            MacShelf(title: "Sesonger", items: seasons, cardWidth: size.width) { season in
                MacPosterCard(item: season).frame(width: size.width)
            }
        }
        if isSeason {
            VStack(alignment: .leading, spacing: 12) {
                Text(episodes.map { "\($0.count) \($0.count == 1 ? "episode" : "episoder")" } ?? "Episoder")
                    .font(.web(WebUI.fsHeading, .bold))
                if let episodes {
                    if episodes.isEmpty {
                        Text("Ingen episoder i denne sesongen.").foregroundStyle(WebUI.text2)
                    } else {
                        let w = size.width * 1.6
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: w, maximum: w), spacing: 16, alignment: .top)],
                                  alignment: .leading, spacing: 24) {
                            ForEach(episodes) { ep in
                                MacPosterCard(item: ep, variant: .thumb,
                                              note: ep.userData.played || ep.userData.position <= 0 ? nil
                                                  : Format.remaining(position: ep.userData.position, runtime: ep.runtime),
                                              inSeason: true)
                            }
                        }
                    }
                } else {
                    WebLoader()
                }
            }
            .padding(.horizontal, WebUI.gutter)
            .padding(.top, 30)
        }
        let groups = detail.creditGroups
        if !groups.crew.isEmpty || !groups.cast.isEmpty {
            let entries = MacCreditEntry.build(crew: groups.crew, cast: groups.cast)
            MacShelf(title: "Skuespillere og team", items: entries, cardWidth: WebUI.personWidth, spacing: 24) { entry in
                switch entry {
                case .divider:
                    MacCastDivider()
                case .person(let credit):
                    MacPersonCard(personId: credit.personId, name: credit.name, role: credit.displayRole, profileUrl: credit.profileUrl)
                }
            }
        }
        if (isMovie || isShow), !extras.isEmpty {
            let w = size.width * 1.6
            MacShelf(title: "Ekstra", items: extras, cardWidth: w) { extra in
                MacExtraCard(extra: extra) { theme.release(fade: true) }.frame(width: w)
            }
        }
        if !similar.isEmpty {
            MacShelf(title: "Lignende", items: similar, cardWidth: size.width) { item in
                MacPosterCard(item: item).frame(width: size.width)
            }
        }
    }

    // MARK: Avspilling

    private var seasonTarget: ItemSummary? {
        guard let episodes else { return nil }
        return episodes.first { !$0.userData.played && $0.userData.position > 0 }
            ?? episodes.first { !$0.userData.played } ?? episodes.first
    }

    private var playTarget: ItemSummary? {
        if isShow { return detail.nextUp }
        if isSeason { return seasonTarget }
        return detail.summary
    }

    private var resumeAt: Double {
        guard let t = playTarget, t.userData.isResumable else { return 0 }
        return t.userData.position
    }

    private var remaining: String? {
        guard (isMovie || isEpisode), detail.userData.position > 0, !detail.userData.played else { return nil }
        return Format.remaining(position: detail.userData.position, runtime: detail.runtime)
    }

    private func playNow() {
        guard let target = playTarget else { return }
        play(target, fromStart: false)
    }

    private func play(_ target: ItemSummary, fromStart: Bool) {
        theme.release(fade: false)
        let choice: String? = subChoice == "auto" ? nil : (subChoice == "off" ? "" : subChoice)
        model.play(target.id, startPosition: fromStart ? 0 : (resumeAt > 0 ? nil : 0), subtitleChoice: choice,
                   mediaSourceId: target.id == detail.id ? versionId : nil)
    }

    private var trailerAvailable: Bool {
        extras.contains { $0.kind == "trailer" } || parentExtras.contains { $0.kind == "trailer" }
            || detail.trailerUrl != nil || inheritedTrailer != nil
    }

    @Environment(\.openURL) private var openURL

    private func playTrailer() {
        theme.release(fade: true)
        if let local = extras.first(where: { $0.kind == "trailer" }) ?? parentExtras.first(where: { $0.kind == "trailer" }) {
            model.play(local.id, startPosition: 0)
        } else if let raw = detail.trailerUrl ?? inheritedTrailer, let url = URL(string: raw) {
            openURL(url)
        }
    }

    private var themeOwner: String? { (isSeason || isEpisode) ? detail.showId : detail.id }

    // MARK: Lasting og handlinger

    private func loadExtras() async {
        let api = model.api
        let id = detail.id
        if isSeason {
            episodes = ((try? await api.children(id)) ?? []).filter { $0.type == .episode }
        }
        async let rating = try? api.macRating(id)
        async let own = try? api.macExtras(id)
        async let sim: [ItemSummary]? = (isMovie || isShow) ? (try? api.similar(id)) : []
        let (r, o, s) = await (rating, own, sim)
        myRating = r
        extras = o ?? []
        similar = s ?? []
        if (isSeason || isEpisode), let showId = detail.showId {
            parentExtras = (try? await api.macExtras(showId)) ?? []
            if detail.trailerUrl == nil {
                for parent in [isEpisode ? detail.seasonId : nil, showId].compactMap({ $0 }) {
                    if let d = try? await api.item(parent), let t = d.trailerUrl {
                        inheritedTrailer = t
                        break
                    }
                }
            }
        }
        if model.isAdmin { canDelete = await api.macAllowsMediaDeletion() }
        // Temamusikken: serien eller filmen sin sang lavt i bakgrunnen (Innstillinger › Avspilling › Temamusikk).
        // Episodesidene spiller seriens sang (eierens ønske 4.12.2026).
        if isShow || isSeason || isEpisode || isMovie {
            await theme.want(itemId: id, api: api)
        }
    }

    private func consumePendingAction() {
        guard let action = router.pendingDetailAction else { return }
        router.pendingDetailAction = nil
        switch action {
        case .edit: if model.isAdmin { sheet = .edit }
        case .identify: if model.isAdmin && (isMovie || isShow) { sheet = .identify }
        case .download: if !isShow { downloadTarget = detail.summary }
        case .subtitles: if isMovie || isEpisode { sheet = .subtitles }
        }
    }

    private func toggleFavorite() async {
        let wasFavorite = detail.userData.favorite
        if let ud = try? await model.api.setFavorite(detail.id, !wasFavorite) {
            var d = detail
            d.summary.userData = ud
            setDetail(d)
            router.show(wasFavorite ? "Fjernet fra favoritter" : "Lagt til i favoritter", tone: .success)
        }
    }

    private func togglePlayed() async {
        busy = true
        defer { busy = false }
        if let ud = try? await model.api.setPlayed(detail.id, !detail.userData.played) {
            var d = detail
            d.summary.userData = ud
            setDetail(d)
            if isShow || isSeason { model.libraryVersion += 1 }
        }
    }

    private func refresh() async {
        busy = true
        defer { busy = false }
        do {
            setDetail(try await model.api.refreshMetadata(detail.id))
            router.show("Metadata oppdatert", tone: .success)
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }

    private func share() {
        guard let url = model.api.url("/item/\(APIClient.pathComponent(detail.id))") else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        router.show("Lenken er kopiert", tone: .success)
    }

    private func startDownload(_ target: ItemSummary, quality: String) {
        Task {
            do {
                try await model.downloads.download(target, quality: quality)
                router.show("«\(target.title)» er lagt i nedlastingskøen.", tone: .success)
            } catch {
                router.show(error.localizedDescription, tone: .error)
            }
        }
    }

    private func deleteMedia() async {
        do {
            try await model.api.macDeleteMedia(detail.id)
            router.show("Slettet fra disken", tone: .success)
            model.libraryVersion += 1
            if let showId = detail.showId, !isShow { router.go(.item(showId)) } else { router.go(.start) }
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }

    /// «Fiks treff …» under «Avansert» i «Rediger …» (bare filmer og serier): bytter til «Fiks treff».
    private var identifyFromEditor: (() -> Void)? {
        guard isMovie || isShow else { return nil }
        return { sheet = .identify }
    }

    @ViewBuilder
    private func sheetContent(_ kind: MacDetailSheet) -> some View {
        Group {
            switch kind {
            // Webdialogene (MacEditDialogs.swift, MacMediaInfoDialog.swift), ikke iOS-skjemaene
            case .identify:
                MacIdentifyDialog(item: detail) { updated in setDetail(updated) }
            case .edit:
                MacEditMetadataDialog(item: detail, onDone: { updated in setDetail(updated) },
                                      onIdentify: identifyFromEditor)
            case .segments:
                MacSegmentsDialog(item: detail) { reload() }
            case .subtitles:
                MacSubtitlesSheet(detail: detail, source: source) { reload() }
            case .rating:
                MacRatingSheet(itemId: detail.id, title: isEpisode || isSeason ? "\(mainTitle) – \(subtitle ?? "")" : mainTitle,
                               rating: myRating) { myRating = $0 }
            case .mediainfo:
                // «Slett filer»: til serien (episoder) eller forsiden, som «Slett fra disk»
                MacMediaInfoDialog(itemId: detail.id) {
                    router.show("Slettet fra disken", tone: .success)
                    if let showId = detail.showId, !isShow { router.go(.item(showId)) } else { router.go(.start) }
                }
            }
        }
        .environment(model)
        .environment(router)
        .tint(WebUI.accent)
        .presentationBackground(WebUI.surfacePop)
    }
}

// MARK: - Plakaten til venstre

private struct MacDetailPoster: View {
    let url: URL?
    let title: String
    let aspect: CGFloat
    let played: Bool
    let unplayed: Int
    let progress: Double
    let canPlay: Bool
    let play: () -> Void
    @State private var hovering = false

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { MacArtwork(url: url, title: title, cornerRadius: 0) }
            .overlay(alignment: .topTrailing) {
                if played || unplayed > 0 {
                    Group {
                        if played { Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)) } else { Text("\(unplayed)").font(.webMono(WebUI.fsSmall)) }
                    }
                    .foregroundStyle(.white)
                    .frame(minWidth: 34, minHeight: 34)
                    .background(UnevenRoundedRectangle(bottomLeadingRadius: 4).fill(Color.black.opacity(0.78)))
                }
            }
            .overlay(alignment: .bottom) {
                if progress > 0.005 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.black.opacity(0.6))
                            Rectangle().fill(WebUI.accent).frame(width: proxy.size.width * min(1, progress))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .overlay {
                if canPlay && hovering {
                    ZStack {
                        Color.black.opacity(0.35)
                        Button(action: play) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(WebUI.accentContrast)
                                .padding(.leading, 4)
                                .frame(width: 72, height: 72)
                                .background(Circle().fill(WebUI.accent))
                        }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel("Spill av \(title)")
                    }
                    .transition(.opacity)
                }
            }
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.2), value: hovering)
    }
}

// MARK: - «Skuespillere og team»

enum MacCreditEntry {
    case person(Credit)
    case divider

    static func build(crew: [Credit], cast: [Credit]) -> [MacCreditEntry] {
        var list = crew.map { MacCreditEntry.person($0) }
        if !crew.isEmpty, !cast.isEmpty { list.append(.divider) }
        list += cast.map { MacCreditEntry.person($0) }
        return list
    }
}

/// Skillelinjen mellom team og skuespillere: tynn linje med SKUESPILLERE skrevet oppover.
struct MacCastDivider: View {
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(WebUI.line).frame(width: 1)
            Text("SKUESPILLERE")
                .font(.webMono(WebUI.fsLabel))
                .tracking(2.4)
                .foregroundStyle(WebUI.text3)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: 12)
        }
        .frame(height: WebUI.personWidth)
        .padding(.horizontal, 2)
        .accessibilityHidden(true)
    }
}

// MARK: - Ekstra

struct MacExtraCard: View {
    @Environment(AppModel.self) private var model
    let extra: MacExtra
    var willPlay: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay { MacArtwork(url: model.api.imageURL(extra.thumbUrl, width: 560), title: extra.title) }
                .overlay(alignment: .topLeading) {
                    WebQualityBadge(text: extra.kindLabel).padding(8)
                }
                .overlay(alignment: .bottomTrailing) {
                    if let runtime = Format.runtime(extra.runtime) {
                        Text(runtime)
                            .font(.webMono(WebUI.fsLabel))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.7)))
                            .padding(8)
                    }
                }
                .overlay {
                    if hovering {
                        ZStack {
                            Color.black.opacity(0.45)
                            Image(systemName: "play.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(WebUI.accentContrast)
                                .padding(.leading, 3)
                                .frame(width: 56, height: 56)
                                .background(Circle().fill(WebUI.accent))
                        }
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: WebUI.rSM).strokeBorder(WebUI.accent, lineWidth: 2).opacity(hovering ? 1 : 0) }
                .clipShape(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous))
                .onHover { hovering = $0 }
            VStack(alignment: .leading, spacing: 1) {
                Text(extra.title).font(.web(WebUI.fsBody, .medium)).lineLimit(1)
                Text(extra.kindLabel).font(.web(WebUI.fsControl)).foregroundStyle(WebUI.text2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            willPlay()
            model.play(extra.id, startPosition: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Spill av \(extra.kindLabel.lowercased()): \(extra.title)")
    }
}

// MARK: - Forrige / neste episode i sidehodet

private struct MacSiblingStepper: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let detail: ItemDetail
    @State private var siblings: [ItemSummary] = []

    var body: some View {
        let index = siblings.firstIndex { $0.id == detail.id }
        HStack(spacing: 0) {
            WebIconButton(systemImage: "chevron.left", label: detail.type == .season ? "Forrige sesong" : "Forrige episode",
                          size: 36, iconSize: 15, weight: .semibold) {
                if let index, index > 0 { router.replace(.item(siblings[index - 1].id)) }
            }
            .disabled(index == nil || index == 0)
            WebIconButton(systemImage: "list.bullet", label: detail.type == .season ? "Alle sesonger" : "Alle episoder",
                          size: 36, iconSize: 15) {
                if let parent = detail.type == .season ? detail.showId : detail.seasonId { router.go(.item(parent)) }
            }
            WebIconButton(systemImage: "chevron.right", label: detail.type == .season ? "Neste sesong" : "Neste episode",
                          size: 36, iconSize: 15, weight: .semibold) {
                if let index, index + 1 < siblings.count { router.replace(.item(siblings[index + 1].id)) }
            }
            .disabled(index == nil || index! + 1 >= siblings.count)
        }
        .task(id: detail.id) {
            guard let parent = detail.type == .season ? detail.showId : detail.seasonId else { return }
            siblings = ((try? await model.api.children(parent)) ?? []).filter { $0.type == detail.type }
        }
    }
}
#endif
