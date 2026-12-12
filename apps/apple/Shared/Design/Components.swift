import SwiftUI

// MARK: - Small building blocks

struct ProgressBar: View {
    let value: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3))
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(value * 100)) prosent")
    }
}

/// Small progress ring for the white play capsule (iPad «Fortsett S3 · E22»): grey track, black progress.
struct ResumeRing: View {
    let progress: Double
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().stroke(Color.black.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(progress, 0.02), 1))
                .stroke(Color.black, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(progress * 100)) prosent")
    }
}

/// Uppercase metadata pill ("4K", "HDR10", "15").
struct MetaPill: View {
    let text: String
    var prominent = false

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.5)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(prominent ? Color.black : Color.primary)
            .skjoldGlass(.clear, in: Capsule(), tint: prominent ? Theme.accent : nil)
    }
}

struct PlayedBadge: View {
    let item: ItemSummary

    var body: some View {
        if item.userData.played {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Theme.played)
                .font(.title3)
                .shadow(radius: 2)
                .accessibilityLabel("Sett")
        } else if let count = item.unplayedCount, count > 0, item.type == .show || item.type == .season {
            Text("\(count)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .skjoldGlass(in: Capsule(), tint: Theme.accent)
                .accessibilityLabel("\(count) usette")
        }
    }
}

struct SectionTitle: View {
    let title: String
    @Environment(\.layout) private var layout

    var body: some View {
        Text(title)
            .font(.title2.weight(.bold))
            .padding(.horizontal, layout.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Lenker i kortteksten

/// Én del av teksten under et episodekort som er en egen lenke (eierens ønske 3.12.2026, samme regel som web og
/// Android): serienavnet åpner serien, episodenavnet og episodelinjen («S2 • E3») åpner episoden. Plakaten over er
/// kortets egen knapp som før, og teksten står utenfor den, så et trykk her når aldri kortet. Understrek når pekeren er
/// over (iPad med styreflate), og VoiceOver leser «Åpne serien …» / «Åpne episoden …» som en lenke.
/// Apple TV har ikke lenker i teksten (fokus går bare til kortene); der står «Gå til serien» / «Gå til episoden» i
/// kortets meny.
struct CardTextLink: View {
    /// Teksten under kortet kan ha egne lenker (ikke på Apple TV).
    static var isAvailable: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }

    let text: String
    let route: Route
    let accessibilityLabel: String
    @State private var hovering = false

    /// Serienavnet: åpner serien (episoden når serien mangler id).
    init(show item: ItemSummary, text: String? = nil) {
        let label = text ?? item.cardTitle
        self.text = label
        if let showId = item.showId {
            route = .item(showId)
            accessibilityLabel = "Åpne serien \(label)"
        } else {
            route = .item(item.id)
            accessibilityLabel = "Åpne episoden \(label)"
        }
    }

    /// Episodenavnet eller episodelinjen: åpner episoden.
    init(episode item: ItemSummary, text: String) {
        self.text = text
        route = .item(item.id)
        accessibilityLabel = "Åpne episoden \(text)"
    }

    /// «S1» på episodesiden: åpner sesongen.
    init(seasonId: String, number: Int) {
        text = "S\(number)"
        route = .item(seasonId)
        accessibilityLabel = "Gå til sesong \(number)"
    }

    var body: some View {
        #if os(tvOS)
        Text(text)
        #else
        NavigationLink(value: route) {
            Text(text)
                .underline(hovering)
                .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isLink)
        #if os(iOS)
        .onHover { hovering = $0 }
        .hoverEffect(.highlight)
        #elseif os(macOS)
        .onHover { hovering = $0 }
        #endif
        #endif
    }
}

extension ItemSummary {
    /// Episodekortene har egne lenker i teksten (`CardTextLink`): serien og episoden.
    var hasCardTextLinks: Bool { CardTextLink.isAvailable && type == .episode }
}

extension View {
    /// Kortets VoiceOver-etikett på hele kortet (`whole`). Kort med lenker i teksten har den bare på plakaten, så
    /// lenkene under leses for seg.
    @ViewBuilder
    func cardAccessibilityLabel(_ label: String, whole: Bool) -> some View {
        if whole { accessibilityLabel(label) } else { self }
    }
}

// MARK: - Cards

enum CardAction {
    case navigate(Route)
    case perform(() -> Void)
}

/// A focusable/tappable card. On tvOS only the artwork gets the `.card` platter and the caption sits
/// below it; elsewhere the whole stack is one plain button – unless the caption has its own links
/// (`textLinks`, episodes: `CardTextLink`), then the artwork is the button and the caption sits below it.
struct MediaCard<Artwork: View, Caption: View>: View {
    let action: CardAction
    var textLinks = false
    /// VoiceOver-etiketten på plakaten når teksten har egne lenker (ellers settes den på hele kortet av kallet).
    var artworkLabel: String?
    let artwork: Artwork
    let caption: Caption

    init(action: CardAction, textLinks: Bool = false, artworkLabel: String? = nil,
         @ViewBuilder artwork: () -> Artwork, @ViewBuilder caption: () -> Caption) {
        self.action = action
        self.textLinks = textLinks
        self.artworkLabel = artworkLabel
        self.artwork = artwork()
        self.caption = caption()
    }

    var body: some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 16) {
            button { artwork }
                .buttonStyle(.card)
            caption
        }
        #else
        if textLinks {
            VStack(alignment: .leading, spacing: 6) {
                button { artwork.contentShape(Rectangle()) }
                    .skjoldCardPress()
                    .cardAccessibilityLabel(artworkLabel ?? "", whole: artworkLabel != nil)
                caption
            }
        } else {
            button {
                VStack(alignment: .leading, spacing: 6) {
                    artwork
                    caption
                }
                .contentShape(Rectangle())
            }
            .skjoldCardPress()
        }
        #endif
    }

    @ViewBuilder
    private func button<L: View>(@ViewBuilder label: () -> L) -> some View {
        switch action {
        case .navigate(let route):
            NavigationLink(value: route) { label() }
        case .perform(let perform):
            Button(action: perform) { label() }
        }
    }
}

struct PosterCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    var width: CGFloat?
    var caption: String?

    var body: some View {
        MediaCard(action: .navigate(.item(item.id))) {
            ArtworkView(url: model.api.imageURL(item.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                        placeholderSymbol: item.type == .movie ? "film" : "tv")
                .overlay(alignment: .topTrailing) {
                    PlayedBadge(item: item).padding(6)
                }
                .overlay(alignment: .bottom) {
                    if item.userData.isResumable {
                        ProgressBar(value: item.userData.progress).padding(8)
                    }
                }
                .skjoldZoomSource(item.id)
        } caption: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let sub = caption ?? item.posterCaption {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width)
        .itemContextMenu(item)
        .accessibilityLabel(item.title)
    }
}

/// 16:9 card used for "Fortsett å se" / "Neste episode" / episode shelves.
struct ThumbCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    var width: CGFloat?
    var playsOnTap = true

    var body: some View {
        MediaCard(action: playsOnTap ? .perform({ model.play(item.id) }) : .navigate(.item(item.id)),
                  textLinks: item.hasCardTextLinks, artworkLabel: accessibilityText) {
            ArtworkView(url: model.api.imageURL(item.landscapeImagePath, width: ImageWidth.thumb), aspectRatio: 16.0 / 9.0,
                        placeholderSymbol: "play.rectangle")
                .overlay(alignment: .bottom) {
                    if item.userData.isResumable {
                        ProgressBar(value: item.userData.progress).padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    PlayedBadge(item: item).padding(6)
                }
                .skjoldZoomSource(item.id)
        } caption: {
            // Episoder: serienavnet åpner serien, episodelinjene åpner episoden (CardTextLink).
            VStack(alignment: .leading, spacing: 2) {
                textLine(item.cardTitle, show: true)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let line = secondaryLine {
                    textLine(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                // «Neste episode» / «Fortsett å se»: «52 min · ★ 7,3»
                if item.type == .episode, let facts = item.episodeFacts {
                    textLine(facts)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width)
        .itemContextMenu(item)
        .cardAccessibilityLabel(accessibilityText, whole: !item.hasCardTextLinks)
    }

    private var accessibilityText: String {
        [item.cardTitle, secondaryLine, item.type == .episode ? item.episodeFacts : nil].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder
    private func textLine(_ text: String, show: Bool = false) -> some View {
        if item.hasCardTextLinks {
            if show { CardTextLink(show: item, text: text) } else { CardTextLink(episode: item, text: text) }
        } else {
            Text(text)
        }
    }

    private var secondaryLine: String? {
        if item.userData.isResumable, item.type == .movie {
            return Format.remaining(position: item.userData.position, runtime: item.runtime)
        }
        return item.cardSubtitle
    }
}

/// Circular portrait for cast rows and people results.
struct PersonCircle: View {
    @Environment(AppModel.self) private var model
    let personId: String
    let name: String
    let detail: String?
    let profileUrl: String?
    let size: CGFloat

    var body: some View {
        let portrait = RemoteImage(url: model.api.imageURL(profileUrl, width: ImageWidth.profile), placeholderSymbol: "person.fill")
            .frame(width: size, height: size)
            .clipShape(Circle())

        let caption = VStack(spacing: 2) {
            Text(name)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: size + 16)

        #if os(tvOS)
        VStack(spacing: 12) {
            NavigationLink(value: Route.person(personId)) { portrait }
                .buttonStyle(.borderless)
            caption
        }
        #else
        NavigationLink(value: Route.person(personId)) {
            VStack(spacing: 8) {
                portrait
                caption
            }
        }
        .skjoldCardPress()
        #endif
    }
}

// MARK: - Shelves

/// Horizontal shelf with a title. Focus scaling on tvOS is not clipped.
struct Shelf<Items: RandomAccessCollection, Card: View>: View where Items.Element: Identifiable {
    let title: String
    let items: Items
    let card: (Items.Element) -> Card

    @Environment(\.layout) private var layout

    init(_ title: String, items: Items, @ViewBuilder card: @escaping (Items.Element) -> Card) {
        self.title = title
        self.items = items
        self.card = card
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: layout.cardSpacing) {
                        // The first cards fade and rise in once, the first time the shelf appears (Motion.swift).
                        StaggeredForEach(items) { item in
                            card(item)
                        }
                    }
                    .padding(.horizontal, layout.gutter)
                    #if os(tvOS)
                    .padding(.vertical, 24)
                    #endif
                }
                .scrollClipDisabled()
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
    }
}

/// «Skuespillere og team»: the people behind the camera first, a thin line marked SKUESPILLERE, then the cast – one
/// horizontal row like the other shelves.
struct CreditShelf<Card: View>: View {
    let title: String
    let crew: [Credit]
    let cast: [Credit]
    /// Height of the portrait the divider lines up with.
    let portrait: CGFloat
    let card: (Credit) -> Card

    @Environment(\.layout) private var layout

    init(_ title: String, crew: [Credit], cast: [Credit], portrait: CGFloat, @ViewBuilder card: @escaping (Credit) -> Card) {
        self.title = title
        self.crew = crew
        self.cast = cast
        self.portrait = portrait
        self.card = card
    }

    var body: some View {
        if !crew.isEmpty || !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: layout.cardSpacing) {
                        ForEach(crew) { card($0) }
                        if !crew.isEmpty && !cast.isEmpty {
                            CreditDivider(height: portrait)
                        }
                        ForEach(cast) { card($0) }
                    }
                    .padding(.horizontal, layout.gutter)
                    #if os(tvOS)
                    .padding(.vertical, 24)
                    #endif
                }
                .scrollClipDisabled()
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
    }
}

/// Thin vertical line with «SKUESPILLERE» written upwards next to it, between the crew and the cast.
struct CreditDivider: View {
    let height: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Theme.separator)
                .frame(width: 1, height: height)
            Text(verbatim: "SKUESPILLERE")
                .font(.plexMono(height > 120 ? 15 : 10, medium: true))
                .tracking(2)
                .foregroundStyle(.secondary)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: height > 120 ? 18 : 12, height: height)
        }
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }
}

// MARK: - States

/// Feilsiden (eierens ønske 30.11.2026): ikke Apples standard «ContentUnavailableView» og glassknapp, men en egen side
/// i Skjold-stil – merket i en myk glød, liten etikett, stor tittel, forklaring og hvit kapselknapp (som oppsettet).
/// Teksten og fargen følger hva som er galt; når medie-motoren starter, prøver siden igjen av seg selv.
struct ErrorStateView: View {
    let message: String
    var retry: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false
    @State private var countdown: Int?

    /// Sekunder mellom hvert nytt forsøk mens medie-motoren starter.
    private static let autoRetrySeconds = 6

    private enum Kind {
        case starting, engine, offline, signedOut, notFound, generic
    }

    private var kind: Kind {
        let m = message.lowercased()
        if m.contains("motoren") && m.contains("starter") { return .starting }
        if m.contains("motoren") { return .engine }
        if m.contains("får ikke kontakt") || m.contains("frakoblet") || m.contains("tidsavbrudd") { return .offline }
        if m.contains("logg inn på nytt") { return .signedOut }
        if m.contains("fant ikke") { return .notFound }
        return .generic
    }

    private var tint: Color {
        switch kind {
        case .starting: Brand.gold
        case .offline: Color(red: 0.49, green: 0.55, blue: 1)
        case .notFound, .signedOut: Brand.khaki
        case .engine, .generic: Color(red: 1, green: 0.45, blue: 0.38)
        }
    }

    private var eyebrow: String {
        switch kind {
        case .starting: "STRAKS KLAR"
        case .engine: "MEDIE-MOTOREN"
        case .offline: "INGEN KONTAKT"
        case .signedOut: "INNLOGGING"
        case .notFound: "FINNES IKKE"
        case .generic: "FEIL"
        }
    }

    private var title: String {
        switch kind {
        case .starting: "Medie-motoren starter"
        case .engine: "Medie-motoren svarer ikke"
        case .offline: "Får ikke kontakt med serveren"
        case .signedOut: "Du er logget ut"
        case .notFound: "Fant ikke innholdet"
        case .generic: "Noe gikk galt"
        }
    }

    /// Forklaringen: egen tekst for de kjente tilfellene, ellers meldingen fra serveren.
    private var detail: String {
        switch kind {
        case .starting: "Jellyfin våkner på serveren. Det tar som regel under et minutt – siden prøver igjen av seg selv."
        case .offline: message.replacingOccurrences(of: "Får ikke kontakt med serveren.", with: "")
            .trimmingCharacters(in: .whitespaces).isEmpty
            ? "Sjekk at serveren er på, og at du er på samme nett eller har fjerntilgang."
            : message
        default: message
        }
    }

    private var symbol: String? {
        switch kind {
        case .starting: nil
        case .engine: "bolt.horizontal.circle"
        case .offline: "wifi.exclamationmark"
        case .signedOut: "person.crop.circle.badge.exclamationmark"
        case .notFound: "questionmark.square.dashed"
        case .generic: "exclamationmark.triangle"
        }
    }

    #if os(tvOS)
    private let scale: CGFloat = 1.7
    #else
    private let scale: CGFloat = 1
    #endif

    var body: some View {
        VStack(spacing: 0) {
            emblem
                .padding(.bottom, 26 * scale)

            Text(verbatim: eyebrow)
                .font(.plexMono(12 * scale, medium: true))
                .tracking(2.4 * scale)
                .foregroundStyle(tint)
                .padding(.bottom, 10 * scale)

            Text(title)
                .font(.sora(27 * scale, .semibold, relativeTo: .title))
                .foregroundStyle(Theme.label)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10 * scale)

            Text(detail)
                .font(.system(size: 16 * scale))
                .foregroundStyle(Brand.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440 * scale)

            if let retry {
                Button {
                    countdown = nil
                    retry()
                } label: {
                    Label("Prøv igjen", systemImage: "arrow.clockwise")
                        .font(.system(size: 16 * scale, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 26 * scale)
                        .frame(minHeight: 48 * scale)
                        .background(Capsule().fill(Color(white: 0.94)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.top, 28 * scale)

                if kind == .starting, let countdown {
                    Text("Prøver igjen om \(countdown) s")
                        .font(.plexMono(12 * scale))
                        .foregroundStyle(Brand.muted)
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .padding(.top, 12 * scale)
                }
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .skjoldAppear(delay: 0.05)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { breathe = true }
        }
        .task(id: message) {
            // Medie-motoren starter: tell ned og prøv igjen av deg selv (siden lages på nytt hvis det feiler igjen).
            guard kind == .starting, let retry else { return }
            for left in stride(from: Self.autoRetrySeconds, to: 0, by: -1) {
                withAnimation(.snappy) { countdown = left }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            retry()
        }
        .accessibilityElement(children: .contain)
    }

    /// Merket eller symbolet i en rund flate med en pustende glød i feilens farge.
    private var emblem: some View {
        let size = 96 * scale
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.42), tint.opacity(0)], center: .center,
                                     startRadius: 0, endRadius: size * 1.15))
                .frame(width: size * 2.4, height: size * 2.4)
                .scaleEffect(breathe ? 1.08 : 0.92)
                .opacity(breathe ? 1 : 0.7)
            Circle()
                .fill(Brand.card)
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(
                    LinearGradient(colors: [tint.opacity(0.7), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.5))
                .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 38 * scale, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolRenderingMode(.hierarchical)
            } else {
                MediaLogo(height: 40 * scale)
                    .opacity(breathe ? 1 : 0.75)
            }
        }
        .frame(height: size * 1.4)
        .accessibilityHidden(true)
    }
}

struct LoadingView: View {
    var body: some View {
        ProgressView()
            .largeControlSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Fades in after a short pause, so a fast load never flashes a spinner.
            .skjoldAppear(delay: 0.25)
    }
}

// MARK: - Context menu

private struct ItemRowKeyKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Nøkkelen til «Anbefalt»-raden kortet står i (`watched`, `continue` …). Menyen bruker den til
    /// «Fjern fra Nylig sett» og «Fjern fra Fortsett å se». Settes av radene på biblioteksidene.
    var itemRowKey: String? {
        get { self[ItemRowKeyKey.self] }
        set { self[ItemRowKeyKey.self] = newValue }
    }
}

/// Radene som viser det brukeren har sett («Nylig sett» og «Nylig sette episoder»).
let watchedRowKeys: Set<String> = ["watched", "watched-episodes"]

private struct ItemContextMenuModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    @Environment(\.itemRowKey) private var rowKey
    let item: ItemSummary

    func body(content: Content) -> some View {
        content.contextMenu {
            if item.type == .movie || item.type == .episode {
                Button {
                    model.play(item.id)
                } label: {
                    Label(item.userData.isResumable ? "Fortsett" : "Spill av", systemImage: "play.fill")
                }
                if item.userData.isResumable {
                    Button {
                        model.play(item.id, startPosition: 0)
                    } label: {
                        Label("Spill fra start", systemImage: "backward.end.fill")
                    }
                }
            }
            if item.type != .unknown {
                PartyMenuButton(item: item)
            }
            // Episoder: «Gå til serien» og «Gå til episoden» (samme sider som lenkene i kortteksten, CardTextLink;
            // på Apple TV er menyen eneste vei dit)
            if item.type == .episode, let showId = item.showId {
                Button {
                    navigate(.item(showId))
                } label: {
                    Label("Gå til serien", systemImage: "tv")
                }
            }
            Button {
                navigate(.item(item.id))
            } label: {
                if item.type == .episode {
                    Label("Gå til episoden", systemImage: "play.rectangle")
                } else {
                    Label("Vis detaljer", systemImage: "info.circle")
                }
            }
            Button {
                Task { await model.togglePlayed(item) }
            } label: {
                Label(item.userData.played ? "Marker som usett" : "Marker som sett",
                      systemImage: item.userData.played ? "eye.slash" : "checkmark.circle")
            }
            Button {
                Task { await model.toggleFavorite(item) }
            } label: {
                Label(item.userData.favorite ? "Fjern fra favoritter" : "Legg til i favoritter",
                      systemImage: item.userData.favorite ? "heart.slash" : "heart")
            }
            // Bare radene endres; sett-merket og historikken står som før
            if rowKey == "continue", item.type == .movie || item.type == .episode, !item.userData.played {
                Button(role: .destructive) {
                    Task { await model.hideFromResume(item) }
                } label: {
                    Label("Fjern fra Fortsett å se", systemImage: "xmark.circle")
                }
            }
            if let rowKey, watchedRowKeys.contains(rowKey) {
                Button(role: .destructive) {
                    Task { await model.hideFromWatched(item) }
                } label: {
                    Label("Fjern fra Nylig sett", systemImage: "eye.slash")
                }
            }
        }
    }
}

extension View {
    func itemContextMenu(_ item: ItemSummary) -> some View {
        modifier(ItemContextMenuModifier(item: item))
    }
}
