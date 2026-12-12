#if os(iOS)
import SwiftUI

// Personsiden på iPad og iPhone (eierens ønske 1.12.2026): oppsettet, målene og fargene fra Plex-appens personside på
// iPad, men med Skjolds egne kort og ingen logoer fra Plex eller strømmetjenester. Rekkefølgen nedover: portrett med
// navn, yrke, lenker, «Del», biografi og fødselsdato; «Filmer og serier i mediebiblioteker»; «Mediebiblioteker»;
// «Kjent for»; «Utvalgte videoer»; «Du har sett dem i»; «Filmografi» med faner. Dataene: GET /api/people/:id
// (docs/API.md «Personsiden»).

/// Mål (pt) målt med PIL på eierens skjermbilder av Plex på iPad Pro 11" (2000 × 1379 px ≈ 1210 × 834 pt, 1.12.2026).
/// iPhone bruker samme struktur med mindre mål.
struct PersonPageMetrics {
    var compact: Bool
    var gutter: CGFloat
    /// Toppen av portrettet fra skjermkanten (Plex: 101,6).
    var top: CGFloat
    var portrait: CGSize
    var portraitRadius: CGFloat
    /// Fra portrettet til tekstkolonnen (Plex: navnet starter 320,6 fra kanten).
    var columnGap: CGFloat
    var nameSize: CGFloat
    var jobSize: CGFloat
    var nameTop: CGFloat
    var jobTop: CGFloat
    var linksTop: CGFloat
    var circle: CGFloat
    var shareWidth: CGFloat
    var bioSize: CGFloat
    var bioTop: CGFloat
    var bornTop: CGFloat
    var bornLabelWidth: CGFloat
    /// Fra bunnen av portrettet til den første overskriften.
    var firstHeadingTop: CGFloat
    /// Fra overskriften til innholdet under.
    var headingToContent: CGFloat
    var posterWidth: CGFloat
    var cardSize: CGSize
    var videoSize: CGSize
    var rowFont: CGFloat
    var tabFont: CGFloat
    var tabHeight: CGFloat

    /// iPad (Plex): marg 48, portrett 240 × 360, navnet 32 pt fet, yrket 20 pt halvfet, runde lenker 31,5 pt med 12
    /// mellom og «Del» 79 × 31, biografien 15 pt (tre linjer), «Født» 15 pt; plakater 157 brede, bibliotekkortene
    /// 270 × 83,5, videoene 287 × 161; filmografien 16,5 pt med radhøyde 37,8 (54,4 med «På …»).
    static let pad = PersonPageMetrics(
        compact: false, gutter: 48, top: 101.6, portrait: CGSize(width: 240, height: 360), portraitRadius: 3,
        columnGap: 32.6, nameSize: 32, jobSize: 20, nameTop: 2, jobTop: 4, linksTop: 28, circle: 31.5, shareWidth: 79,
        bioSize: 15, bioTop: 24.5, bornTop: 24, bornLabelWidth: 52, firstHeadingTop: 28.4, headingToContent: 15.5,
        posterWidth: 157, cardSize: CGSize(width: 270, height: 83.5), videoSize: CGSize(width: 287, height: 161),
        rowFont: 16.5, tabFont: 15, tabHeight: 24.8
    )

    /// iPhone: samme rekkefølge, portrettet 112 × 168 med navnet ved siden av og biografien under.
    static let phone = PersonPageMetrics(
        compact: true, gutter: 20, top: 112, portrait: CGSize(width: 112, height: 168), portraitRadius: 3,
        columnGap: 16, nameSize: 24, jobSize: 16, nameTop: 0, jobTop: 2, linksTop: 16, circle: 30, shareWidth: 70,
        bioSize: 15, bioTop: 20, bornTop: 14, bornLabelWidth: 48, firstHeadingTop: 30, headingToContent: 12,
        posterWidth: 120, cardSize: CGSize(width: 250, height: 74), videoSize: CGSize(width: 250, height: 140),
        rowFont: 15, tabFont: 14, tabHeight: 26
    )
}

/// Fargene på personsiden (Plex): navn og yrke (218), biografien (215), «Født» (167), grå undertekster (165–172),
/// lenkeknappene (54) og kortene i «Mediebiblioteker» (svart over flaten, ≈ 21).
enum PersonColor {
    static let name = Color(white: 218 / 255)
    static let bio = Color(white: 215 / 255)
    static let label = Color(white: 167 / 255)
    static let muted = Color(white: 165 / 255)
    static let button = Color(white: 54 / 255)
    static let card = Color.black.opacity(0.34)
    static let tabBorder = Color.white.opacity(0.42)
    static let tabIdle = Color(white: 214 / 255)
}

/// Hele personsiden (iOS). Toppen og hver seksjon er AnyView, så typen holdes grunn (se lærdommen i DetailView).
struct PersonPage: View {
    @Environment(AppModel.self) private var model
    let person: PersonDetail
    let metrics: PersonPageMetrics
    @Binding var scrolled: Bool

    @State private var showBio = false
    @State private var library: PersonLibrary?
    @State private var tab: String?

    /// Navnet midt i toppen vises når navnet på siden er rullet bort.
    private func updateScrolled(_ distance: CGFloat) {
        let past = distance > metrics.top + metrics.nameSize * 1.4 - 70
        if past != scrolled { withAnimation(.easeInOut(duration: 0.2)) { scrolled = past } }
    }

    private var serverName: String { person.serverName ?? model.serverInfo?.name ?? "Skjold" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AnyView(header)
                        .background(alignment: .top) {
                            GeometryReader { geo in
                                Color.clear.preference(key: PadScrollOffsetKey.self, value: geo.frame(in: .named("personPage")).minY)
                            }
                        }
                    AnyView(sections)
                }
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Testkroken (-SkjoldScrollY): et usynlig merke så langt ned som siden skal rulles
                // (offset flytter ikke rammen scrollTo bruker, så merket står etter en tom blokk med riktig høyde)
                .background(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        Color.clear.frame(width: 1, height: LaunchHook.scrollY)
                        Color.clear.frame(width: 1, height: 1).id("skjoldScrollHook")
                        Spacer(minLength: 0)
                    }
                }
            }
            .coordinateSpace(name: "personPage")
            .onPreferenceChange(PadScrollOffsetKey.self) { offset in
                // Navnet midt i toppen når navnet på siden er rullet bort (som Plex)
                updateScrolled(-offset)
            }
            // iOS 18 og nyere: rulleposisjonen direkte fra ScrollView (fanger også rulling fra koden)
            .modifier(ScrollDistanceWatcher { distance in updateScrolled(distance) })
            .task {
                guard LaunchHook.scrollY > 0 else { return }
                try? await Task.sleep(for: .milliseconds(900))
                proxy.scrollTo("skjoldScrollHook", anchor: .top)
            }
        }
        .skjoldSoftScrollEdge()
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $showBio) { PersonBioSheet(name: person.name, text: person.biography ?? "") }
        .fullScreenCover(item: $library) { lib in
            PersonLibrarySheet(person: person, library: lib, serverName: serverName).environment(model)
        }
    }

    // MARK: Toppen

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: metrics.columnGap) {
                RemoteImage(url: model.api.imageURL(person.profileUrl, width: ImageWidth.profile * 2), placeholderSymbol: "person.fill")
                    .frame(width: metrics.portrait.width, height: metrics.portrait.height)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: metrics.portraitRadius, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    AnyView(titleBlock)
                    if !metrics.compact { AnyView(details).padding(.top, metrics.bioTop) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if metrics.compact {
                AnyView(details).padding(.top, metrics.bioTop)
            }
        }
        .padding(.top, metrics.top)
        .padding(.horizontal, metrics.gutter)
    }

    /// Navnet, yrket og raden med lenker og «Del».
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(person.name)
                .font(.system(size: metrics.nameSize, weight: .bold))
                .foregroundStyle(PersonColor.name)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.top, metrics.nameTop)
                .accessibilityAddTraits(.isHeader)
            if let job = jobLine {
                Text(job)
                    .font(.system(size: metrics.jobSize, weight: .semibold))
                    .foregroundStyle(PersonColor.name)
                    .lineLimit(1)
                    .padding(.top, metrics.jobTop)
            }
            PersonLinkRow(person: person, metrics: metrics)
                .padding(.top, metrics.linksTop)
        }
    }

    /// Plex viser ett yrke («Skuespiller»); vi viser opptil to.
    private var jobLine: String? {
        let jobs = person.jobs.isEmpty ? [Self.department(person.knownFor)].compactMap { $0 } : person.jobs
        return jobs.isEmpty ? nil : jobs.prefix(2).joined(separator: ", ")
    }

    private static func department(_ raw: String?) -> String? {
        switch raw ?? "" {
        case "Acting": "Skuespiller"
        case "Directing": "Regissør"
        case "Writing": "Manusforfatter"
        case "Production": "Produsent"
        case "Sound": "Komponist"
        case let other where !other.isEmpty && !other.contains(" "): other
        default: nil
        }
    }

    /// Biografien (tre linjer, trykk for alt) og «Født» / «Død».
    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let bio = person.biography, !bio.isEmpty {
                Button { showBio = true } label: {
                    Text(bio)
                        .font(.system(size: metrics.bioSize))
                        .foregroundStyle(PersonColor.bio)
                        .lineLimit(metrics.compact ? 4 : 3)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .accessibilityHint("Viser hele biografien")
            }
            let facts = lifeFacts
            if !facts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(facts, id: \.label) { fact in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(fact.label)
                                .foregroundStyle(PersonColor.label)
                                .frame(width: metrics.bornLabelWidth, alignment: .leading)
                            Text(fact.value)
                                .foregroundStyle(.white)
                        }
                        .font(.system(size: metrics.bioSize))
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, (person.biography ?? "").isEmpty ? 0 : metrics.bornTop)
            }
        }
        .padding(.trailing, metrics.compact ? 0 : metrics.gutter)
    }

    private struct Fact {
        let label: String
        let value: String
    }

    /// «Født  5. januar 2009 (17 år)»; med dødsdato står alderen der i stedet.
    private var lifeFacts: [Fact] {
        var facts: [Fact] = []
        let died = PersonAge.date(person.deathday)
        if let born = Format.date(person.birthday) {
            let age = died == nil ? PersonAge.years(from: person.birthday, to: Date()) : nil
            facts.append(Fact(label: "Født", value: born + (age.map { " (\($0) år)" } ?? "")))
        }
        if let deathText = Format.date(person.deathday) {
            let age = died.flatMap { PersonAge.years(from: person.birthday, to: $0) }
            facts.append(Fact(label: "Død", value: deathText + (age.map { " (\($0) år)" } ?? "")))
        }
        return facts
    }

    // MARK: Seksjonene

    /// Avstandene mellom seksjonene er målt hos Plex (fra bunnen av en seksjon til toppen av neste overskrift):
    /// 75,5 etter den første plakatraden, 68,5 etter bibliotekkortene og 37 ellers.
    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            let local = person.items.map(\.summary)
            let firstGap = metrics.compact ? 30 : metrics.firstHeadingTop
            if !local.isEmpty {
                section("Filmer og serier i mediebiblioteker", top: firstGap) {
                    AnyView(posterRow(local) { item in (Self.countLine(item), Optional(serverName)) })
                }
            }
            if !person.libraries.isEmpty {
                section("Mediebiblioteker", top: local.isEmpty ? firstGap : (metrics.compact ? 34 : 75.5)) {
                    AnyView(libraryCards)
                }
            }
            if !person.knownForTitles.isEmpty {
                section("Kjent for", top: person.libraries.isEmpty ? 37 : (metrics.compact ? 34 : 68.5)) {
                    AnyView(knownForRow)
                }
            }
            if !person.extras.isEmpty {
                section("Utvalgte videoer", top: 37) { AnyView(videoRow) }
            }
            if !person.watched.isEmpty {
                section("Du har sett dem i", top: 37) {
                    AnyView(posterRow(person.watched) { item in (Self.countLine(item), String?.none) })
                }
            }
            let tabs = FilmographyTabs.make(person.filmography)
            if !tabs.isEmpty {
                section("Filmografi", top: 37) {
                    AnyView(FilmographyView(tabs: tabs, selected: $tab, serverName: serverName, metrics: metrics))
                }
                .onAppear {
                    if tab == nil, let wanted = LaunchHook.personTab {
                        tab = tabs.first { $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame }?.key
                    }
                }
            }
        }
    }

    private func section(_ title: String, top: CGFloat, @ViewBuilder content: () -> AnyView) -> some View {
        VStack(alignment: .leading, spacing: metrics.headingToContent) {
            Text(title)
                .font(metrics.compact ? .system(size: 19, weight: .bold) : .padHeading)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, metrics.gutter)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.top, top)
    }

    /// «3 sesonger» for serier (Plex), året ellers.
    static func countLine(_ item: ItemSummary) -> String? {
        if item.type == .show, let n = item.childCount, n > 0 { return n == 1 ? "1 sesong" : "\(n) sesonger" }
        return item.year.map(String.init)
    }

    private func posterRow(_ items: [ItemSummary], lines: @escaping (ItemSummary) -> (String?, String?)) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(items) { item in
                    let text = lines(item)
                    PadPosterCard(item: item, width: metrics.posterWidth, subtitle: text.0, detail: text.1)
                }
            }
            .padding(.horizontal, metrics.gutter)
        }
        .scrollClipDisabled()
    }

    private var libraryCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 17) {
                ForEach(person.libraries) { lib in
                    Button { library = lib } label: {
                        PersonLibraryCard(library: lib, serverName: serverName, size: metrics.cardSize)
                    }
                    .skjoldPlainButton()
                    .skjoldCardPress()
                }
            }
            .padding(.horizontal, metrics.gutter)
        }
        .scrollClipDisabled()
    }

    private var knownForRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(person.knownForTitles) { title in
                    let line = Self.knownForLine(title)
                    if let item = title.item {
                        PadPosterCard(item: item, width: metrics.posterWidth, subtitle: line)
                    } else {
                        ExternalPosterCard(title: title, subtitle: line, width: metrics.posterWidth)
                    }
                }
            }
            .padding(.horizontal, metrics.gutter)
        }
        .scrollClipDisabled()
    }

    static func knownForLine(_ title: PersonKnownFor) -> String? {
        if title.mediaType == "show", let n = title.seasonCount ?? title.item?.childCount, n > 0 {
            return n == 1 ? "1 sesong" : "\(n) sesonger"
        }
        return title.year.map(String.init)
    }

    private var videoRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(person.extras) { extra in
                    PersonVideoCard(extra: extra, size: metrics.videoSize)
                }
            }
            .padding(.horizontal, metrics.gutter)
        }
        .scrollClipDisabled()
    }
}

/// Alder i hele år mellom to datoer.
enum PersonAge {
    private static let parser: DateFormatter = {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        return parser
    }()

    static func date(_ iso: String?) -> Date? {
        guard let iso, iso.count >= 10 else { return nil }
        return parser.date(from: String(iso.prefix(10)))
    }

    static func years(from birthday: String?, to end: Date) -> Int? {
        guard let start = date(birthday) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let years = calendar.dateComponents([.year], from: start, to: end).year
        return years.flatMap { $0 >= 0 && $0 < 130 ? $0 : nil }
    }
}

// MARK: - Lenker og «Del»

/// Runde grå knapper for profilene (egne symboler, ikke merkenes logoer) og kapselen «Del».
private struct PersonLinkRow: View {
    @Environment(\.openURL) private var openURL
    let person: PersonDetail
    let metrics: PersonPageMetrics

    private static let social = ["instagram", "x", "facebook", "tiktok", "youtube", "web"]

    var body: some View {
        let links = person.links.filter { Self.social.contains($0.kind) }
        GlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                ForEach(links, id: \.url) { link in
                    if let url = URL(string: link.url) {
                        Button { openURL(url) } label: {
                            Image(systemName: Self.symbol(link.kind))
                                .font(.system(size: metrics.circle * 0.46, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: metrics.circle, height: metrics.circle)
                                .skjoldGlass(.clear, in: Circle(), tint: PersonColor.button, interactive: true)
                        }
                        .skjoldPlainButton()
                        .accessibilityLabel(Self.label(link.kind))
                    }
                }
                share
            }
        }
    }

    @ViewBuilder
    private var share: some View {
        let label = Text("Del")
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: metrics.shareWidth, height: metrics.circle)
            .skjoldGlass(.clear, in: Capsule(), tint: PersonColor.button, interactive: true)
        if let url = shareURL {
            ShareLink(item: url, subject: Text(person.name)) { label }.skjoldPlainButton()
        } else {
            ShareLink(item: person.name) { label }.skjoldPlainButton()
        }
    }

    /// TMDB- eller IMDb-siden til personen (lenkene fra serveren).
    private var shareURL: URL? {
        let link = person.links.first { $0.kind == "tmdb" } ?? person.links.first { $0.kind == "imdb" }
        return link.flatMap { URL(string: $0.url) }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "instagram": "camera"
        case "x": "at"
        case "facebook": "person.2"
        case "tiktok": "music.note"
        case "youtube": "play.rectangle"
        default: "globe"
        }
    }

    static func label(_ kind: String) -> String {
        switch kind {
        case "instagram": "Instagram"
        case "x": "X"
        case "facebook": "Facebook"
        case "tiktok": "TikTok"
        case "youtube": "YouTube"
        default: "Nettside"
        }
    }
}

// MARK: - Kortene

/// «Mediebiblioteker»: mørkt kort (270 × 83,5, hjørner 8) med en rund brikke (52) og servernavn over biblioteksnavnet.
private struct PersonLibraryCard: View {
    let library: PersonLibrary
    let serverName: String
    let size: CGSize

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: library.type == "shows" ? "tv" : "film")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 52, height: 52)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(serverName)
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(library.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(white: 169 / 255))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PersonColor.card))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Viser titlene i biblioteket")
    }
}

/// «Kjent for»: en tittel som ikke finnes på serveren – TMDB-plakaten (gjennom Skjold), tittel og år. Ikke trykkbar.
private struct ExternalPosterCard: View {
    @Environment(AppModel.self) private var model
    let title: PersonKnownFor
    let subtitle: String?
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8.5) {
            ArtworkView(url: model.api.imageURL(title.posterUrl, width: nil), aspectRatio: 2.0 / 3.0,
                        cornerRadius: PadPosterCard.radius, placeholderSymbol: title.mediaType == "show" ? "tv" : "film")
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: PadPosterCard.radius, style: .continuous))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title.title)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Finnes ikke på serveren")
    }
}

/// «Utvalgte videoer»: 16:9-kort (287 × 161), «Tittel • Video» og «Hadde premiere 16. januar 2024». Trykk spiller.
private struct PersonVideoCard: View {
    @Environment(AppModel.self) private var model
    let extra: PersonExtra
    let size: CGSize

    var body: some View {
        Button { model.play(extra.id) } label: {
            VStack(alignment: .leading, spacing: 8.5) {
                ArtworkView(url: model.api.imageURL(extra.thumbUrl, width: ImageWidth.thumb), aspectRatio: 16.0 / 9.0,
                            cornerRadius: 7, placeholderSymbol: "play.rectangle")
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text([extra.parentTitle, extra.title].filter { !$0.isEmpty }.joined(separator: " • "))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let date = Format.date(extra.premiereDate) {
                        Text("Hadde premiere \(date)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: size.width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .skjoldCardPress()
    }
}

// MARK: - Filmografi

struct FilmographyTab: Identifiable, Hashable {
    let key: String
    let name: String
    let entries: [FilmographyEntry]
    var id: String { key }
    var title: String { "\(name) (\(entries.count))" }
}

enum FilmographyTabs {
    /// «Skuespiller», «Opptredener» og én fane per stabsavdeling («Regi», «Manus», «Produksjon» først).
    static func make(_ list: [FilmographyEntry]) -> [FilmographyTab] {
        var tabs: [FilmographyTab] = []
        let acting = list.filter { $0.kind == "acting" }
        if !acting.isEmpty { tabs.append(FilmographyTab(key: "acting", name: "Skuespiller", entries: acting)) }
        let selfRoles = list.filter { $0.kind == "self" }
        if !selfRoles.isEmpty { tabs.append(FilmographyTab(key: "self", name: "Opptredener", entries: selfRoles)) }
        var departments: [String] = []
        for entry in list where entry.kind == "crew" {
            let name = entry.department ?? "Stab"
            if !departments.contains(name) { departments.append(name) }
        }
        let first = ["Regi", "Manus", "Produksjon"]
        departments.sort { a, b in
            let ia = first.firstIndex(of: a) ?? first.count, ib = first.firstIndex(of: b) ?? first.count
            return ia != ib ? ia < ib : a.localizedCompare(b) == .orderedAscending
        }
        for name in departments {
            tabs.append(FilmographyTab(key: "crew:" + name, name: name,
                                       entries: list.filter { $0.kind == "crew" && ($0.department ?? "Stab") == name }))
        }
        return tabs
    }
}

/// Fanene som kapsler (den valgte med tynn lys kant, 24,8 høy) og listen: år (grått), tittel (hvitt) og « som Rolle»
/// (grått) på én linje, og «På <server>» i gult under titler som finnes her (raden åpner da detaljsiden).
private struct FilmographyView: View {
    let tabs: [FilmographyTab]
    @Binding var selected: String?
    let serverName: String
    let metrics: PersonPageMetrics

    private var current: FilmographyTab? { tabs.first { $0.key == selected } ?? tabs.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 17) {
                    ForEach(tabs) { tab in
                        let isOn = tab.key == (current?.key ?? "")
                        Button { selected = tab.key } label: {
                            Text(tab.title)
                                .font(.system(size: metrics.tabFont, weight: .semibold))
                                .foregroundStyle(isOn ? Color.white : PersonColor.tabIdle)
                                .padding(.horizontal, 12)
                                .frame(height: metrics.tabHeight)
                                .overlay {
                                    if isOn { Capsule().strokeBorder(PersonColor.tabBorder, lineWidth: 1) }
                                }
                                .contentShape(Capsule())
                        }
                        .skjoldPlainButton()
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(.horizontal, metrics.gutter)
            }
            .scrollClipDisabled()
            if let current {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(current.entries) { entry in
                        FilmographyRow(entry: entry, serverName: serverName, metrics: metrics)
                    }
                }
                .padding(.horizontal, metrics.gutter)
            }
        }
    }
}

private struct FilmographyRow: View {
    let entry: FilmographyEntry
    let serverName: String
    let metrics: PersonPageMetrics

    var body: some View {
        if let itemId = entry.itemId {
            NavigationLink(value: Route.item(itemId)) { content }
                .skjoldPlainButton()
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 17) {
            Text(entry.year.map(String.init) ?? "")
                .font(.system(size: metrics.rowFont))
                .monospacedDigit()
                .foregroundStyle(PersonColor.muted)
            VStack(alignment: .leading, spacing: 1) {
                Text(line)
                    .font(.system(size: metrics.rowFont))
                    .lineLimit(2)
                if entry.itemId != nil {
                    Text("På \(serverName)")
                        .font(.system(size: 13))
                        .foregroundStyle(PadPlexColor.highlight)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// «Tittel som Rolle» – rollen i grått (stab: jobben).
    private var line: AttributedString {
        var text = AttributedString(entry.title)
        text.foregroundColor = .white
        if let role = entry.role, !role.isEmpty {
            var rest = AttributedString(entry.kind == "crew" ? " – \(role)" : " som \(role)")
            rest.foregroundColor = PersonColor.muted
            text += rest
        }
        return text
    }
}

// MARK: - Arkene

/// Hele biografien.
private struct PersonBioSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let text: String

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.system(size: 16))
                    .foregroundStyle(PersonColor.bio)
                    .lineSpacing(3)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
        }
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
    }
}

/// Et bibliotekkort åpner titlene personen er med i fra det biblioteket (rutenettet fra «Se alle»).
private struct PersonLibrarySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let person: PersonDetail
    let library: PersonLibrary
    let serverName: String

    var body: some View {
        TabRoot {
            ScrollView {
                let items = person.items.filter { $0.libraryId == library.id }.map(\.summary)
                LazyVGrid(columns: PadGrid.columns, alignment: .leading, spacing: PadGrid.rowSpacing) {
                    ForEach(items) { item in
                        PadPosterCard(item: item, subtitle: PersonPage.countLine(item))
                    }
                }
                .padding(.horizontal, PhoneMetrics.gutter)
                .padding(.top, PadGrid.top)
                .padding(.bottom, 40)
            }
            .background { PhoneCanvas() }
            .navigationTitle("\(person.name) i \(library.name)")
            .navigationBarTitleDisplayMode(.inline)
            .padScrolledTitle("\(person.name) i \(library.name)", visible: true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { PadCloseButton { dismiss() } }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}
/// Hvor langt en ScrollView er rullet, fra onScrollGeometryChange (iOS 18+). Eldre iOS bruker preferansen.
private struct ScrollDistanceWatcher: ViewModifier {
    let onChange: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, tvOS 18, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, distance in
                onChange(distance)
            }
        } else {
            content
        }
    }
}
#endif
