import SwiftUI

// iPhone som Plex (eierens ønske 1.12.2026: «iPhone-appen skal være en pikselnøyaktig kopi av Plex-appen på iPhone»).
// Oppsett, mål og farger er tatt med PIL fra eierens skjermbilder av Plex på en iPhone 17 Pro (1206 × 2622 px =
// 402 × 874 pt @3x). Ingen logoer, navn eller grafikk fra Plex: vår logo er BrandWordmark, ikonene er SF Symbols.
// iPad (PhoneMetrics.regular) bruker egne komponenter (PadRow, PadPosterCard …) og er uendret.

/// Målene fra skjermbildene (pt). Utenfor `#if os(iOS)`: PhoneScreens.swift bygges også for Mac.
enum PhonePlex {
    /// Marg 16 til venstre og høyre overalt.
    static let gutter: CGFloat = 16
    /// Plakatene på Hjem og seriesiden: 118 × 177, 8 mellom, hjørner 6.
    static let poster: CGFloat = 118
    static let posterSpacing: CGFloat = 8
    static let posterRadius: CGFloat = 6
    /// Rundt portrett i «Rolleliste og stab»: like stort som plakatene.
    static let portrait: CGFloat = 118
    /// Kortene i «Trailere og ekstra»: 16:9, 185 brede.
    static let extraWidth: CGFloat = 185
    /// Fra overskriftens ramme til plakatene (versalhøyde 13, plakatene 17 under grunnlinjen).
    static let headerToContent: CGFloat = 13
    /// Fra bunnen av en rad (undertekstene) til neste overskrift: 41,5 fra grunnlinje til versaltopp.
    static let section: CGFloat = 34
    /// Plex-gult i fremdriften og «Av» i tabellen (målt på telefonen: 219, 163, 58).
    static let yellow = PadPlexColor.phoneYellow
    /// Overskriftene («Fortsett å se», «Rolleliste og stab»): systemskriften fet, versalhøyde 13.
    static let heading = Font.system(size: 18.5, weight: .bold)
    /// Feltet over kortet på detaljsiden (statuslinjen), som hos Plex.
    static let statusZone = Color(red: 25 / 255, green: 28 / 255, blue: 31 / 255)
}

#if os(iOS)

// MARK: - Overskrift og rader

/// Overskrift med › (når den kan trykkes) og en grå linje under (servernavnet på Hjem). Plex: fet 18,5, › 14 til høyre,
/// undertekstlinjen 12 pt halvfet grå rett under.
struct PhonePlexHeader: View {
    let title: String
    var subtitle: String?
    var route: Route?
    var action: (() -> Void)?

    var body: some View {
        Group {
            if let route {
                NavigationLink(value: route) { label }.skjoldPlainButton()
            } else if let action {
                Button(action: action) { label }.skjoldPlainButton()
            } else {
                label
            }
        }
        .padding(.horizontal, PhonePlex.gutter)
        .accessibilityAddTraits(.isHeader)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 14) {
                Text(title)
                    .font(PhonePlex.heading)
                    .lineLimit(1)
                if route != nil || action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Overskrift + plakatrad (118 brede, 8 mellom, marg 16).
struct PhonePlexRow: View {
    let title: String
    var subtitle: String?
    var route: Route?
    var action: (() -> Void)?
    let items: [ItemSummary]
    /// Egen undertekst per kort (sesongene: «12 episoder»). nil bruker kortets egen.
    var cardSubtitle: ((ItemSummary) -> String?)?

    var body: some View {
        VStack(alignment: .leading, spacing: PhonePlex.headerToContent) {
            PhonePlexHeader(title: title, subtitle: subtitle, route: route, action: action)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: PhonePlex.posterSpacing) {
                    StaggeredForEach(items) { PhonePosterCard(item: $0, subtitle: cardSubtitle?($0)) }
                }
                .padding(.horizontal, PhonePlex.gutter)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Kort

/// Plakatkort (Plex på iPhone): 2:3, hjørner 6, fremdriften inne i plakaten (7 høy, 4,5 inn), haken / antallet usette
/// i hjørnet, tittelen 15 pt og «S1 • E1» / året 12 pt grått under.
struct PhonePosterCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    var width: CGFloat = PhonePlex.poster
    var subtitle: String?

    var body: some View {
        if item.hasCardTextLinks {
            // Episoder: plakaten er kortet (åpner episoden som før); serienavnet og «S1 • E1» under er egne lenker.
            VStack(alignment: .leading, spacing: 8) {
                NavigationLink(value: Route.item(item.id)) { artwork.contentShape(Rectangle()) }
                    .skjoldCardPress()
                    .accessibilityLabel(accessibilityText)
                VStack(alignment: .leading, spacing: 1) {
                    CardTextLink(show: item)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let line = subtitle ?? defaultSubtitle {
                        CardTextLink(episode: item, text: line)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .itemContextMenu(item)
        } else {
            NavigationLink(value: Route.item(item.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    artwork
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.cardTitle)
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let line = subtitle ?? defaultSubtitle {
                            Text(line)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                }
                .frame(width: width, alignment: .leading)
                .contentShape(Rectangle())
            }
            .skjoldCardPress()
            .itemContextMenu(item)
            .accessibilityLabel(accessibilityText)
        }
    }

    private var artwork: some View {
        ArtworkView(url: model.api.imageURL(item.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                    cornerRadius: PhonePlex.posterRadius, placeholderSymbol: item.type == .movie ? "film" : "tv")
            .frame(width: width, height: width * 1.5)
            .overlay(alignment: .topTrailing) { PhoneCornerBadge(item: item) }
            .overlay(alignment: .bottom) {
                if item.userData.isResumable {
                    PhoneProgress(value: item.userData.progress)
                        .padding(.horizontal, 4.5)
                        .padding(.bottom, 4.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: PhonePlex.posterRadius, style: .continuous))
            .skjoldZoomSource(item.id, cornerRadius: PhonePlex.posterRadius)
    }

    private var accessibilityText: String {
        [item.cardTitle, subtitle ?? defaultSubtitle].compactMap { $0 }.joined(separator: ", ")
    }

    /// «S1 • E1» for episoder, «12 episoder» for sesonger, ellers året.
    private var defaultSubtitle: String? {
        if let season = item.seasonNumber, let episode = item.episodeNumber { return "S\(season) • E\(episode)" }
        if item.type == .season, let count = item.childCount { return count == 1 ? "1 episode" : "\(count) episoder" }
        return item.year.map(String.init)
    }
}

/// Den mørke firkanten i hjørnet (31 pt, avrundet nede til venstre): antallet usette, eller en hake når alt er sett.
struct PhoneCornerBadge: View {
    let item: ItemSummary

    var body: some View {
        if !item.userData.played, let count = item.unplayedCount, count > 0, item.type == .show || item.type == .season {
            box {
                Text("\(count)")
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
            }
            .accessibilityLabel("\(count) usette")
        } else if item.userData.played {
            box {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
            }
            .accessibilityLabel("Sett")
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(minWidth: 31, minHeight: 31)
            .background(
                UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: PhonePlex.posterRadius), style: .continuous)
                    .fill(Color.black.opacity(0.72))
            )
    }
}

/// Fremdriften inne i plakaten: én kapsel, 7 høy, mørkt spor og Plex-gult.
struct PhoneProgress: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.8))
                Capsule()
                    .fill(PhonePlex.yellow)
                    .padding(1)
                    .frame(width: max(7, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 7)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(value * 100)) prosent")
    }
}

/// Rundt portrett i «Rolleliste og stab»: 118 pt, navnet 15 pt hvitt og rollen 12,5 pt grått, sentrert under.
struct PhonePersonCircle: View {
    @Environment(AppModel.self) private var model
    let personId: String
    let name: String
    let role: String?
    let profileUrl: String?

    var body: some View {
        NavigationLink(value: Route.person(personId)) {
            VStack(spacing: 8.5) {
                RemoteImage(url: model.api.imageURL(profileUrl, width: ImageWidth.profile), placeholderSymbol: "person.fill")
                    .frame(width: PhonePlex.portrait, height: PhonePlex.portrait)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
                VStack(spacing: 0.5) {
                    Text(name)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let role, !role.isEmpty {
                        Text(role)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(width: PhonePlex.portrait)
            }
            .contentShape(Rectangle())
        }
        .skjoldCardPress()
        .accessibilityElement(children: .combine)
    }
}

/// «Trailere og ekstra»: 16:9-kort, 185 bredt, tittelen og typen («Trailer») i grått under. Trykk spiller av.
struct PhoneExtraCard: View {
    @Environment(AppModel.self) private var model
    let extra: ItemExtra
    var fallbackImage: String?

    var body: some View {
        Button { model.play(extra.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkView(url: model.api.imageURL(extra.thumbUrl ?? fallbackImage, width: ImageWidth.thumb),
                            aspectRatio: 16.0 / 9.0, cornerRadius: PhonePlex.posterRadius, placeholderSymbol: "film")
                    .frame(width: PhonePlex.extraWidth, height: PhonePlex.extraWidth * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: PhonePlex.posterRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(extra.title)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(extra.kindLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .frame(width: PhonePlex.extraWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .skjoldCardPress()
        .accessibilityLabel("Spill av \(extra.title), \(extra.kindLabel)")
    }
}

/// «Trailere og ekstra ›»-raden.
struct PhoneExtrasRow: View {
    let extras: [ItemExtra]
    var fallbackImage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: PhonePlex.headerToContent) {
            PhonePlexHeader(title: "Trailere og ekstra")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: PhonePlex.posterSpacing) {
                    ForEach(extras) { PhoneExtraCard(extra: $0, fallbackImage: fallbackImage) }
                }
                .padding(.horizontal, PhonePlex.gutter)
            }
            .scrollClipDisabled()
        }
    }
}

/// Episoderaden på iPhone (Plex, målt i episodelisten): bildet 119 × 67 (hjørner 6) med «✓ E1» i en mørk boks oppe til
/// høyre, teksten 11 til høyre: tittelen 15 pt hvit, datoen 13 pt halvfet og omtalen 13 pt (to linjer), begge grå.
/// Trykk spiller av.
struct PhoneEpisodeRow: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary

    var body: some View {
        Button { model.play(item.id) } label: {
            HStack(alignment: .top, spacing: 11) {
                ArtworkView(url: model.api.imageURL(item.thumbUrl ?? item.backdropUrl, width: ImageWidth.smallThumb),
                            aspectRatio: 16.0 / 9.0, cornerRadius: PhonePlex.posterRadius, placeholderSymbol: "play.rectangle")
                    .frame(width: 119, height: 67)
                    .overlay(alignment: .topTrailing) { code }
                    .overlay(alignment: .bottom) {
                        if item.userData.isResumable {
                            PhoneProgress(value: item.userData.progress)
                                .padding(.horizontal, 4.5)
                                .padding(.bottom, 4.5)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: PhonePlex.posterRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(Format.episodeTitle(item))
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        if let date = Format.shortDate(item.premiereDate) { Text(date) }
                        if item.userData.isResumable, let left = Format.remaining(position: item.userData.position, runtime: item.runtime) {
                            Text(left).foregroundStyle(PhonePlex.yellow)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2)
                            .padding(.top, 1)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .skjoldCardPress()
        .itemContextMenu(item)
        .accessibilityLabel([episodeCode, item.episodeName].compactMap { $0 }.joined(separator: ", "))
    }

    private var episodeCode: String? { item.episodeNumber.map { "E\($0)" } }

    @ViewBuilder
    private var code: some View {
        if let episodeCode {
            HStack(spacing: 6) {
                if item.userData.played {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                }
                Text(episodeCode).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: PhonePlex.posterRadius), style: .continuous)
                    .fill(Color.black.opacity(0.72))
            )
        }
    }
}

// MARK: - Detaljsiden: toppen

/// Den runde knappen oppe i kortet (✕ / ‹ og Cast): 44 pt Liquid Glass, 16 fra kanten og 16 under kortets topp.
struct PhoneDetailCircleButton: View {
    /// Klart glass med et mørkt skjær: hvitt ikon synes også mot lys himmel og snø i bildet bak (eieren 9.12.2026).
    static let glassTint = Color.black.opacity(0.32)

    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .skjoldGlass(.clear, in: Circle(), tint: Self.glassTint, interactive: true)
        }
        .skjoldPlainButton()
        .accessibilityLabel(label)
    }
}

/// Hvor langt innholdet på iPhone-detaljsiden er rullet: toppen av siden og toppen av avspillingsknappen.
/// Min-verdien: seksjonene under toppen setter ikke nøkkelen, og med `value = nextValue()` overskrev standardverdien
/// toppens verdi (tittelen dukket aldri opp, simulatorbildene 1.12.2026).
struct PhoneDetailScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

struct PhonePlayButtonOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Toppen av kortet når siden er rullet: et mykt, uskarpt felt i sidens farge, tittelen midt mellom knappene
/// («Serie (2026)», 17,5 pt halvfet) og – på filmer og episoder – avspillingsknappen festet under (Plex: 54 under
/// kortets topp).
struct PhoneScrolledBand: View {
    let color: Color
    let height: CGFloat

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            color.opacity(0.72)
        }
        .frame(height: height)
        .mask {
            LinearGradient(stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: 0.62),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension CornerPalette {
    /// Fargen øverst på siden (snittet av de to øverste hjørnene), til feltet bak tittelen når siden er rullet.
    var topColor: Color {
        let c = (topLeading + topTrailing) / 2
        return Color(red: c.x, green: c.y, blue: c.z)
    }
}

// MARK: - Navigasjonsdybden

private struct NavigationDepthKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// Antallet sider på fanens stakk (TabRoot). iPhone-detaljsiden viser ✕ når den er den første siden, ellers ‹.
    var navigationDepth: Int {
        get { self[NavigationDepthKey.self] }
        set { self[NavigationDepthKey.self] = newValue }
    }
}
#endif
