#if os(macOS)
import SwiftUI
import AppKit
import Combine

// Kortene, hyllene og sidehodet fra webklienten (MediaCard.tsx, Shelf.tsx, PageHeader.tsx, styles/browse.css).

// MARK: - Avspilling

@MainActor
enum MacPlayback {
    /// «Spill av» for et kort: filmer og episoder fortsetter der du slapp; serier og sesonger starter neste episode.
    static func play(_ item: ItemSummary, model: AppModel, fromStart: Bool = false) {
        MacThemeMusic.shared.release(fade: false)
        switch item.type {
        case .movie, .episode, .unknown:
            model.play(item.id, startPosition: fromStart ? 0 : nil)
        case .show, .season:
            Task {
                if let target = await nextEpisode(for: item, api: model.api) {
                    model.play(target.id, startPosition: fromStart ? 0 : nil)
                }
            }
        }
    }

    /// Neste episode i en serie (serverens «neste») eller sesong (første påbegynte, ellers første usette).
    static func nextEpisode(for item: ItemSummary, api: APIClient) async -> ItemSummary? {
        if item.type == .show {
            if let detail = try? await api.item(item.id), let next = detail.nextUp { return next }
        }
        guard let children = try? await api.children(item.id) else { return nil }
        let episodes: [ItemSummary]
        if item.type == .show {
            var all: [ItemSummary] = []
            for season in children where season.type == .season {
                all += (try? await api.children(season.id))?.filter { $0.type == .episode } ?? []
            }
            episodes = all
        } else {
            episodes = children.filter { $0.type == .episode }
        }
        return episodes.first { !$0.userData.played && $0.userData.position > 0 }
            ?? episodes.first { !$0.userData.played }
            ?? episodes.first
    }
}

// MARK: - Bilder

/// Bilde med webens plassholder (`Img`): mørk flate med tittelen når bildet mangler.
struct MacArtwork: View {
    let url: URL?
    var title: String = ""
    var cornerRadius: CGFloat = WebUI.rSM
    var showsTitle = true

    var body: some View {
        ZStack {
            WebUI.placeholder
            if url == nil, showsTitle, !title.isEmpty {
                Text(title)
                    .font(.web(WebUI.fsControl, .semibold))
                    .foregroundStyle(WebUI.text2)
                    .multilineTextAlignment(.center)
                    .padding(10)
            }
            if url != nil {
                RemoteImage(url: url, contentMode: .fill, placeholderSymbol: nil)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Rundt portrett med initialer når bildet mangler (`Img round`).
struct MacPortrait: View {
    let name: String
    let url: URL?

    var body: some View {
        ZStack {
            Circle().fill(webPlaceholderColor(name))
            Text(webInitials(name))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .minimumScaleFactor(0.4)
            if url != nil {
                RemoteImage(url: url, contentMode: .fill, placeholderSymbol: nil)
                    .clipShape(Circle())
            }
        }
        .clipShape(Circle())
    }
}

// MARK: - Plakatkort

enum MacCardVariant { case poster, thumb }

/// `.card`: 2:3-plakat (eller 16:9) med små hjørner, kvalitetsmerker, ✓ / antall usette, fremdrift; ved hover gull ring,
/// mørk flate, gull spill-knapp, ✎ (administratorer) og ⋮-meny. Under: tittel og dempede linjer.
struct MacPosterCard: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let item: ItemSummary
    var variant: MacCardVariant = .poster
    /// Erstatter linjene under tittelen (nil = standard, "" = ingen).
    var subtitle: String? = nil
    var note: String? = nil
    var inSeason = false
    var onOpen: (() -> Void)? = nil
    @Environment(\.itemRowKey) private var rowKey

    @State private var hovering = false
    /// Kortmenyen (⋮) er åpen: verktøyene står til den lukkes, selv om pekeren er i menyen.
    @State private var menuOpen = false
    private var lit: Bool { hovering || menuOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            art
            if let linked {
                // Episoder (eierens ønske 3.12.2026, som web): serienavnet åpner serien, episodenavnet og «S2 · E3»
                // åpner episoden. Klikket på en lenke når ikke kortet.
                VStack(alignment: .leading, spacing: 1) {
                    partsLine(linked.title)
                        .font(.web(WebUI.fsBody, .medium))
                        .foregroundStyle(WebUI.text)
                    ForEach(Array(linkedLines(linked).enumerated()), id: \.offset) { _, line in
                        partsLine(line)
                            .font(.web(WebUI.fsControl))
                            .foregroundStyle(WebUI.text2)
                    }
                    if let note, !note.isEmpty {
                        partsLine([MacCaption.Part(text: note, target: .episode)])
                            .font(.web(WebUI.fsControl))
                            .foregroundStyle(WebUI.accent)
                    }
                }
                .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption.title)
                        .font(.web(WebUI.fsBody, .medium))
                        .foregroundStyle(WebUI.text)
                        .lineLimit(1)
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .font(.web(WebUI.fsControl))
                            .foregroundStyle(WebUI.text2)
                            .lineLimit(1)
                    }
                    if let note, !note.isEmpty {
                        Text(note)
                            .font(.web(WebUI.fsControl))
                            .foregroundStyle(WebUI.accent)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
            }
        }
        .macWebContextMenu { MacItemMenu.nodes(item, model: model, router: router, rowKey: rowKey) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .modifier(MacCardLinkActions(item: item, enabled: linked != nil, router: router))
    }

    /// Lenkene i teksten (episoder utenom sesongsiden), ellers nil.
    private var linked: MacCaption.Linked? {
        guard onOpen == nil else { return nil }
        return MacCaption.linked(item, variant: variant, inSeason: inSeason)
    }

    /// Linjene under tittelen; `subtitle` erstatter dem (og åpner episoden).
    private func linkedLines(_ linked: MacCaption.Linked) -> [[MacCaption.Part]] {
        if let subtitle { return subtitle.isEmpty ? [] : [[MacCaption.Part(text: subtitle, target: .episode)]] }
        return linked.lines
    }

    /// Én linje: delene med « · » mellom, hver del en lenke til serien eller episoden.
    private func partsLine(_ parts: [MacCaption.Part]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { Text(" · ") }
                MacTextLink(text: part.text, help: help(for: part)) { go(part) }
            }
        }
    }

    private func help(for part: MacCaption.Part) -> String {
        part.target == .show && item.showId != nil ? "Åpne serien \(part.text)" : "Åpne episoden"
    }

    private func go(_ part: MacCaption.Part) {
        if part.target == .show, let showId = item.showId { router.go(.item(showId)) } else { router.go(.item(item.id)) }
    }

    private var art: some View {
        let shape = RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous)
        return Color.clear
            .aspectRatio(variant == .poster ? 2.0 / 3.0 : 16.0 / 9.0, contentMode: .fit)
            .overlay { MacArtwork(url: imageURL, title: caption.title, cornerRadius: WebUI.rSM) }
            .overlay(alignment: .topLeading) { badges }
            .overlay(alignment: .topTrailing) { corner }
            .overlay(alignment: .bottom) { progress }
            .overlay {
                shape.fill(Color.black.opacity(lit ? 0.5 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
            .onTapGesture(perform: open)
            .overlay { if lit { hoverTools } }
            .overlay { shape.strokeBorder(WebUI.accent, lineWidth: 2).opacity(lit ? 1 : 0).allowsHitTesting(false) }
            .clipShape(shape)
            .shadow(color: .black.opacity(lit ? 0.45 : 0), radius: 8, y: 5)
            .offset(y: lit ? -3 : 0)
            .animation(.easeOut(duration: 0.2), value: lit)
            .onHover { hovering = $0 }
    }

    private var hoverTools: some View {
        ZStack {
            Button {
                MacPlayback.play(item, model: model)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: variant == .poster ? 22 : 24))
                    .foregroundStyle(WebUI.accentContrast)
                    .padding(.leading, 3)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(WebUI.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .help("Spill av")
            .accessibilityLabel("Spill av \(caption.title)")
            VStack {
                Spacer()
                HStack {
                    if model.isAdmin {
                        cardTool("pencil", "Rediger") { router.open(item: item.id, action: .edit) }
                    }
                    Spacer()
                    MacWebMenu(alignment: .trailing, onOpenChange: { menuOpen = $0 }) {
                        MacItemMenu.nodes(item, model: model, router: router, rowKey: rowKey)
                    } label: {
                        Image(systemName: "ellipsis")
                            .rotationEffect(.degrees(90))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .fixedSize()
                    .help("Flere valg")
                }
                .padding(6)
            }
        }
        .transition(.opacity)
    }

    private func cardTool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        MacCardToolButton(symbol: symbol, label: label, action: action)
    }

    @ViewBuilder
    private var badges: some View {
        if !lit {
            VStack(alignment: .leading, spacing: 4) {
                if item.unmatched {
                    WebQualityBadge(text: "Uten treff", unmatched: true)
                } else {
                    ForEach(qualityBadges, id: \.self) { WebQualityBadge(text: $0) }
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private var corner: some View {
        let played = item.userData.played
        let unplayed = !played && (item.type == .show || item.type == .season) ? (item.unplayedCount ?? 0) : 0
        if played || unplayed > 0 {
            Group {
                if played {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy))
                } else {
                    Text("\(unplayed)").font(.webMono(WebUI.fsSmall))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(minWidth: 28, minHeight: 28)
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 4).fill(Color.black.opacity(0.78)))
            .help(played ? "Sett" : "\(unplayed) usette")
        }
    }

    @ViewBuilder
    private var progress: some View {
        let p = item.userData.progress
        if (item.type == .movie || item.type == .episode), p > 0.005, !item.userData.played {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.black.opacity(0.6))
                    Rectangle().fill(WebUI.accent).frame(width: proxy.size.width * min(1, max(0.02, p)))
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: Tekst

    /// Bildet: episoder på plakatrader viser seriens plakat (Plex: «grandparent»).
    private var imageURL: URL? {
        if variant == .poster { return Self.posterURL(item, api: model.api) }
        return model.api.imageURL(item.thumbUrl ?? item.backdropUrl ?? item.posterUrl, width: 560)
    }

    /// Plakaten kortet viser (`.poster`); også brukt til forhåndslasting i bibliotekets rutenett.
    static func posterURL(_ item: ItemSummary, api: APIClient) -> URL? {
        if item.type == .episode, let showId = item.showId {
            return api.imageURL("/api/images/items/\(APIClient.pathComponent(showId))/poster", width: 342)
        }
        return api.imageURL(item.posterUrl ?? item.thumbUrl, width: 342)
    }

    /// Bare de merkbare formatene som piller (Silo): 4K, HDR, Dolby Vision, Atmos – høyst to.
    private var qualityBadges: [String] {
        Array(item.badges.filter { b in
            let u = b.uppercased()
            return u == "4K" || u == "UHD" || u.hasPrefix("HDR") || u == "DV" || u.hasPrefix("DOLBY") || u == "ATMOS"
        }.prefix(2))
    }

    private var caption: (title: String, lines: [String]) {
        MacCaption.make(item, variant: variant, inSeason: inSeason)
    }

    private var lines: [String] {
        if let subtitle { return subtitle.isEmpty ? [] : [subtitle] }
        return caption.lines
    }

    private func open() {
        if let onOpen { onOpen() } else { router.go(.item(item.id)) }
    }
}

/// Serien eller episoden i teksten under et kort: understrek og pekerhånd når pekeren er over, og et klikk åpner bare
/// den siden (barnets trykk går foran kortets).
struct MacTextLink: View {
    let text: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text(text)
            .underline(hovering)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
            .help(help)
    }
}

/// VoiceOver: kortet er ett element, så lenkene i teksten er egne handlinger på det («Åpne serien …», «Åpne episoden»).
private struct MacCardLinkActions: ViewModifier {
    let item: ItemSummary
    let enabled: Bool
    let router: MacRouter

    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: "Åpne serien \(item.showTitle ?? "")") {
                    if let showId = item.showId { router.go(.item(showId)) }
                }
                .accessibilityAction(named: "Åpne episoden") { router.go(.item(item.id)) }
        } else {
            content
        }
    }
}

/// Tekstene under kortene (`caption` i MediaCard.tsx).
enum MacCaption {
    /// En del av teksten under et episodekort og siden den åpner (som `CaptionPart` i MediaCard.tsx).
    struct Part {
        enum Target { case show, episode }
        let text: String
        let target: Target
    }

    struct Linked {
        let title: [Part]
        let lines: [[Part]]
    }

    /// Episoder (utenom sesongsiden): serienavnet åpner serien, episodenavnet og episodelinjen åpner episoden.
    /// Samme tekst som `make`, men delt opp etter hvor den går. Nil for alt annet.
    static func linked(_ item: ItemSummary, variant: MacCardVariant, inSeason: Bool = false) -> Linked? {
        guard item.type == .episode, !(variant == .thumb && inSeason) else { return nil }
        let code = Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber)
        let star = Format.stars(item.rating)
        func join(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        func ep(_ text: String?) -> [Part]? {
            guard let text, !text.isEmpty else { return nil }
            return [Part(text: text, target: .episode)]
        }
        let show = item.showTitle.map { Part(text: $0, target: .show) }
        let name = item.episodeName
        if variant == .thumb {
            let title = name.map { [Part(text: $0, target: .episode)] } ?? show.map { [$0] } ?? [Part(text: item.title, target: .episode)]
            var second: [Part] = []
            if name != nil, let show { second.append(show) }
            if let code { second.append(Part(text: code, target: .episode)) }
            return Linked(title: title, lines: [second.isEmpty ? nil : second, ep(join(Format.runtime(item.runtime), star))].compactMap { $0 })
        }
        return Linked(title: show.map { [$0] } ?? [Part(text: item.title, target: .episode)],
                      lines: [show != nil ? ep(name) : nil, ep(join(code, star))].compactMap { $0 })
    }

    static func make(_ item: ItemSummary, variant: MacCardVariant, inSeason: Bool = false) -> (title: String, lines: [String]) {
        let code = Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber)
        let star = Format.stars(item.rating)
        func join(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        switch item.type {
        case .episode:
            if variant == .thumb {
                // Sesongsiden: «3. Brevet» (bare «Episode 3» når navnet er generisk), så «39 min · ★ 7,3»
                if inSeason {
                    return (Format.episodeTitle(item), [join(Format.runtime(item.runtime), star)].filter { !$0.isEmpty })
                }
                // «Neste episode» / «Fortsett»: ekte navn, ellers serien (koden under har nummeret)
                let name = item.episodeName
                return (name ?? item.showTitle ?? item.title,
                        [join(name != nil ? item.showTitle : nil, code), join(Format.runtime(item.runtime), star)].filter { !$0.isEmpty })
            }
            return (item.showTitle ?? item.title, [item.showTitle != nil ? item.episodeName : nil, join(code, star)]
                .compactMap { $0 }.filter { !$0.isEmpty })
        case .season:
            let name = item.title.isEmpty ? (item.seasonNumber.map { "Sesong \($0)" } ?? "Sesong") : item.title
            let count = item.childCount ?? 0
            return (name, count > 0 ? ["\(count) \(count == 1 ? "episode" : "episoder")"] : [])
        case .show:
            let first = item.year.map(String.init) ?? item.childCount.map { "\($0) \($0 == 1 ? "sesong" : "sesonger")" }
            let line = join(first, star)
            return (item.title, line.isEmpty ? [] : [line])
        default:
            let line = join(item.year.map(String.init), star)
            return (item.title, line.isEmpty ? [] : [line])
        }
    }
}

// MARK: - Kortmenyen (⋮ og høyreklikk)

/// Samme valg og rekkefølge som menyen på kortene på web: avspilling først, så navigasjon, så administrasjon.
/// Kortmenyen (⋮ og høyreklikk): samme valg og rekkefølge som `ItemMenu` på web.
@MainActor
enum MacItemMenu {
    /// `rowKey`: «Anbefalt»-raden kortet står i («Fjern fra Nylig sett», som web).
    @MacMenuBuilder
    static func nodes(_ item: ItemSummary, model: AppModel, router: MacRouter, rowKey: String?) -> [MacMenuNode] {
        let ud = item.userData
        let isGroup = item.type == .show || item.type == .season
        let isMedia = item.type == .movie || item.type == .episode
        MacMenuItem("Spill av", systemImage: "play.fill") { MacPlayback.play(item, model: model) }
        if isMedia, !ud.played, ud.position >= 30 {
            MacMenuItem("Spill av fra start", systemImage: "gobackward") { MacPlayback.play(item, model: model, fromStart: true) }
        }
        MacMenuItem("Se sammen …", systemImage: "person.2") { Task { await PartySession.shared.start(with: item) } }
        MacMenuDivider()
        if isGroup {
            MacMenuItem("Merk som sett", systemImage: "checkmark.circle") { Task { await setPlayed(item, true, model, router) } }
            MacMenuItem("Merk som usett", systemImage: "circle") { Task { await setPlayed(item, false, model, router) } }
        } else {
            MacMenuItem(ud.played ? "Merk som usett" : "Merk som sett", systemImage: "checkmark.circle") {
                Task { await setPlayed(item, !ud.played, model, router) }
            }
        }
        if isMedia, !ud.played, ud.position >= 30 {
            MacMenuItem("Fjern fra Fortsett å se", systemImage: "xmark") {
                Task {
                    try? await model.api.macHideResume(item.id)
                    model.libraryVersion += 1
                    router.show("Fjernet fra Fortsett å se", tone: .success)
                }
            }
        }
        if let rowKey, watchedRowKeys.contains(rowKey) {
            MacMenuItem("Fjern fra Nylig sett", systemImage: "eye.slash") {
                Task {
                    try? await model.api.hideWatched(item.id)
                    model.libraryVersion += 1
                    router.show("Fjernet fra Nylig sett", tone: .success)
                }
            }
        }
        MacMenuItem(ud.favorite ? "Fjern fra favoritter" : "Legg til i favoritter", systemImage: "bookmark") {
            Task {
                await model.toggleFavorite(item)
                router.show(ud.favorite ? "Fjernet fra favoritter" : "Lagt til i favoritter", tone: .success)
            }
        }
        MacMenuItem("Legg til i samling …", systemImage: "square.stack") { router.collectionPickerItem = item }
        if item.type != .show {
            MacMenuItem("Last ned", systemImage: "arrow.down.to.line") { router.open(item: item.id, action: .download) }
        }
        MacMenuItem("Del …", systemImage: "square.and.arrow.up") {
            if let url = model.api.url("/item/\(APIClient.pathComponent(item.id))") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                router.show("Lenken er kopiert", tone: .success)
            }
        }
        if let showId = item.showId {
            MacMenuItem("Gå til serie", systemImage: "tv") { router.go(.item(showId)) }
        }
        if item.type == .episode, let seasonId = item.seasonId {
            MacMenuItem("Gå til sesong", systemImage: "list.bullet") { router.go(.item(seasonId)) }
        }
        if model.isAdmin {
            MacMenuDivider()
            MacMenuItem("Oppdater metadata", systemImage: "arrow.clockwise") {
                Task {
                    _ = try? await model.api.refreshMetadata(item.id)
                    model.libraryVersion += 1
                    router.show("Metadata oppdateres", tone: .success)
                }
            }
            MacMenuItem("Analyser", systemImage: "waveform") {
                Task {
                    try? await model.api.detectSegments(item.id)
                    router.show("Analyserer intro og rulletekst – det kan ta noen minutter", tone: .success)
                }
            }
            if item.type != .episode, item.type != .season {
                MacMenuItem("Fiks treff …", systemImage: "link") { router.open(item: item.id, action: .identify) }
            }
            MacMenuItem("Rediger …", systemImage: "pencil") { router.open(item: item.id, action: .edit) }
        }
    }

    private static func setPlayed(_ item: ItemSummary, _ played: Bool, _ model: AppModel, _ router: MacRouter) async {
        _ = try? await model.api.setPlayed(item.id, played)
        model.libraryVersion += 1
        router.show(played ? "Merket som sett" : "Merket som usett", tone: .success)
    }
}

// MARK: - Personkort

/// `.pcard`: stort rundt portrett (140), navn og rolle.
struct MacPersonCard: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let personId: String
    let name: String
    var role: String?
    var profileUrl: String?
    var size: CGFloat = WebUI.personWidth
    @State private var hovering = false

    var body: some View {
        Button { router.go(.person(personId)) } label: {
            VStack(spacing: 2) {
                MacPortrait(name: name, url: model.api.imageURL(profileUrl, width: 342))
                    .frame(width: size, height: size)
                    .overlay(Circle().stroke(WebUI.accent, lineWidth: 2).opacity(hovering ? 1 : 0))
                    .padding(.bottom, 10)
                Text(name)
                    .font(.web(WebUI.fsBody, .medium))
                    .foregroundStyle(WebUI.text)
                    .lineLimit(1)
                if let role, !role.isEmpty {
                    Text(role)
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.text2)
                        .lineLimit(1)
                }
            }
            .frame(width: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel([name, role].compactMap { $0 }.joined(separator: ", "))
    }
}

// MARK: - Hyller

/// Plex-hylle (`Shelf.tsx`): fet tittel til venstre (valgfritt lenke med ›), ‹ › til høyre som blar én side om gangen.
struct MacShelf<Element, Card: View>: View {
    let title: String
    let items: [Element]
    var cardWidth: CGFloat
    var spacing: CGFloat = 16
    var onTitle: (() -> Void)? = nil
    var extra: AnyView? = nil
    /// Rutenett i stedet for en rad (knappen «Vis som rutenett» på Hjem).
    var wrap = false
    @ViewBuilder var card: (Element) -> Card

    @State private var position: Int?
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                titleView
                if let extra { extra }
                Spacer(minLength: 0)
                if !wrap, canPrev || canNext {
                    HStack(spacing: 4) {
                        WebIconButton(systemImage: "chevron.left", label: "Forrige", size: 36, iconSize: 17, weight: .semibold) {
                            page(-1)
                        }
                        .disabled(!canPrev)
                        WebIconButton(systemImage: "chevron.right", label: "Neste", size: 36, iconSize: 17, weight: .semibold) {
                            page(1)
                        }
                        .disabled(!canNext)
                    }
                }
            }
            .frame(minHeight: 36)
            .padding(.horizontal, WebUI.gutter)

            if wrap {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth, maximum: cardWidth), spacing: spacing, alignment: .top)],
                          alignment: .leading, spacing: 22) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, element in card(element) }
                }
                .padding(.horizontal, WebUI.gutter)
                .padding(.top, 4)
            } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, element in
                        card(element)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
            .contentMargins(.horizontal, WebUI.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $position, anchor: .leading)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { width = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, w in width = w }
                }
            }
            }
        }
        .padding(.top, 30)
    }

    @ViewBuilder
    private var titleView: some View {
        if let onTitle {
            Button(action: onTitle) {
                HStack(spacing: 4) {
                    Text(title)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(WebUI.text3)
                }
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .font(.web(WebUI.fsHeading, .bold))
            .foregroundStyle(WebUI.text)
        } else {
            Text(title)
                .font(.web(WebUI.fsHeading, .bold))
                .foregroundStyle(WebUI.text)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Hvor mange kort som får plass i bredden.
    private var visibleCount: Int {
        max(1, Int((width - 2 * WebUI.gutter + spacing) / (cardWidth + spacing)))
    }

    private var index: Int { position ?? 0 }
    private var canPrev: Bool { index > 0 }
    private var canNext: Bool { index + visibleCount < items.count }

    private func page(_ direction: Int) {
        let target = min(max(0, index + direction * visibleCount), max(0, items.count - 1))
        withAnimation(.easeInOut(duration: 0.4)) { position = target }
    }
}

/// Rutenett i full bredde (`.poster-grid`): plakatstørrelsen er minstebredden, kortene strekker seg så raden fyller.
struct MacPosterGrid<Content: View>: View {
    var minWidth: CGFloat
    var rowSpacing: CGFloat = 24
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 16, alignment: .top)], alignment: .leading,
                  spacing: rowSpacing) {
            content
        }
    }
}

// MARK: - Sidehodet (PageHeader)

/// `.phead`: navn og server til venstre (med ⋮), faner i midten (gull strek under valgt), verktøy til høyre.
/// Fanene er (id, tittel); `selected` er id-en til valgt fane.
struct MacPageHeader<Tools: View>: View {
    let title: String
    var subtitle: String? = nil
    var onTitle: (() -> Void)? = nil
    var tabs: [(String, String)] = []
    var selected: String? = nil
    var onTab: ((String) -> Void)? = nil
    var showsSlider = false
    /// ⋮ ved siden av tittelen (bibliotekmenyen for administratorer).
    var menu: AnyView? = nil
    @ViewBuilder var tools: Tools

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if let onTitle {
                    Button(action: onTitle) { Text(title) }
                        .skjoldPlainButton()
                        .font(.web(WebUI.fsHeadline, .semibold))
                } else {
                    Text(title).font(.web(WebUI.fsHeadline, .semibold))
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text2)
                        .lineLimit(1)
                }
            }
            .lineLimit(1)
            if let menu { menu }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !tabs.isEmpty {
                HStack(spacing: 18) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { _, tab in
                        MacUnderlineTab(title: tab.1, active: tab.0 == selected) { onTab?(tab.0) }
                    }
                }
                .fixedSize()
            }

            HStack(spacing: 6) {
                tools
                if showsSlider { WebSizeSlider() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(minHeight: 48)
        .padding(.horizontal, WebUI.gutter)
    }
}

extension MacPageHeader where Tools == EmptyView {
    init(title: String, subtitle: String? = nil, tabs: [(String, String)] = [], selected: String? = nil,
         onTab: ((String) -> Void)? = nil, showsSlider: Bool = false) {
        self.init(title: title, subtitle: subtitle, onTitle: nil, tabs: tabs, selected: selected, onTab: onTab,
                  showsSlider: showsSlider) { EmptyView() }
    }
}

/// `.phead__tab`: 17 pt halvfet, gull med strek under når den er valgt.
struct MacUnderlineTab: View {
    let title: String
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.web(WebUI.fsHeadline, .semibold))
                .foregroundStyle(active ? WebUI.accent : (hovering ? Color.white : Color.white.opacity(0.72)))
                .padding(.horizontal, 16)
                .frame(height: 40)
                .overlay(alignment: .bottom) {
                    Capsule()
                        .fill(WebUI.accent)
                        .frame(height: 3)
                        .scaleEffect(x: active ? 1 : 0, y: 1)
                        .padding(.bottom, 3)
                }
                .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.2), value: active)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Glasskapsel med faner (`.lib-tabs` / `.segmented`): valgt = lysere flate.
struct MacCapsuleTabs<Value: Hashable>: View {
    let options: [(Value, String)]
    let selected: Value
    let onSelect: (Value) -> Void
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let active = option.0 == selected
                Button { onSelect(option.0) } label: {
                    Text(option.1)
                        .font(.web(WebUI.fsControl, .medium))
                        .foregroundStyle(active ? Color.white : WebUI.text2)
                        .padding(.horizontal, 16)
                        .frame(height: 30)
                        .background {
                            if active {
                                Capsule()
                                    .fill(WebUI.fillActive)
                                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "tab", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .skjoldPlainButton()
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(WebUI.fill))
        .overlay(Capsule().strokeBorder(WebUI.lineStrong, lineWidth: 1))
        .animation(.spring(duration: 0.3), value: selected)
    }
}

/// Plakatbredden fra glidebryteren (delt av alle sidene).
struct MacPosterSize: DynamicProperty {
    @AppStorage("skjold.posterSize") private var stored: Double = WebUI.posterDefault
    var width: CGFloat { CGFloat(min(WebUI.posterMax, max(WebUI.posterMin, stored))) }
}
#endif

#if os(macOS)
/// «⋮» for et bibliotek (LibraryMenu.tsx): ved navnet i sidehodet og på hver bibliotekrad i sidepanelet. Samme valg og
/// rekkefølge som på web: festing og rekkefølge i sidepanelet for alle, så «Administrer» for administratorer (skann,
/// tilgang og undermenyen med rediger, metadata, analyse, papirkurv og sletting).
struct MacLibraryMenu: View {
    enum Style { case header, sidebar }

    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(MacShellData.self) private var data
    @Environment(MacSidebarPrefs.self) private var sidebar
    let library: MacLibraryRef
    /// «Endre rekkefølge» (bare i sidepanelet, som `onReorder` på web).
    var onReorder: (() -> Void)? = nil
    /// `.phead__more` ved navnet i sidehodet, eller `.sidebar__row-btn` i sidepanelet.
    var style: Style = .header
    /// Meldes når menyen åpnes og lukkes: raden i sidepanelet viser «⋮» hele tiden mens menyen er åpen
    /// (`.sidebar__row-menu:has([aria-expanded='true'])` på web).
    var onOpenChange: ((Bool) -> Void)? = nil
    @State private var hovering = false
    @State private var confirmDelete = false
    /// Menyen er åpen fra denne knappen (knappen lyser mens den er åpen).
    @State private var menuOpen = false

    var body: some View {
        if model.user != nil, let id = library.id {
            MacWebMenu(onOpenChange: { open in
                menuOpen = open
                onOpenChange?(open)
            }) {
                entries(id)
            } label: {
                label
            }
            .fixedSize()
            .onHover { hovering = $0 }
            .help("Valg for \(library.name)")
            .accessibilityLabel("Valg for \(library.name)")
            .sheet(isPresented: $confirmDelete) {
                MacDeleteLibraryDialog(name: library.name, onCancel: { confirmDelete = false }) {
                    confirmDelete = false
                    delete(id)
                }
            }
        }
    }

    @ViewBuilder
    private var label: some View {
        switch style {
        case .header:
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.8))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        case .sidebar:
            // 30 × 30, rund, `--text-2`; `--surface-3` og `--text` ved hover og mens menyen er åpen
            let lit = hovering || menuOpen
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(lit ? WebUI.text : WebUI.text2)
                .frame(width: 30, height: 30)
                .background(Circle().fill(lit ? WebUI.surface3 : .clear))
                .contentShape(Circle())
        }
    }

    @MacMenuBuilder
    private func entries(_ id: String) -> [MacMenuNode] {
        let pinned = sidebar.isPinned(id)
        if pinned {
            MacMenuItem("Fjern fra sidepanelet", systemImage: "pin.slash") {
                sidebar.setPinned(id, false)
                router.show("\(library.name) ligger nå under «Mer»", tone: .info)
            }
        } else {
            MacMenuItem("Fest til sidepanelet", systemImage: "pin") { sidebar.setPinned(id, true) }
        }
        if let onReorder, pinned, sidebar.pinned(data.libraries ?? []).count >= 2 {
            MacMenuItem("Endre rekkefølge", systemImage: "arrow.up.arrow.down", action: onReorder)
        }
        if model.isAdmin {
            MacMenuSection("Administrer")
            MacMenuItem("Skann bibliotekfiler", systemImage: "viewfinder") { scan(id) }
            MacMenuItem("Gi tilgang …", systemImage: "person.2") {
                router.openSettings(.brukere, query: [URLQueryItem(name: "bibliotek", value: id)])
            }
            MacSubmenu("Administrer bibliotek", systemImage: "books.vertical") {
                MacMenuItem("Rediger …", systemImage: "pencil") {
                    router.openSettings(.biblioteker, query: [URLQueryItem(name: "rediger", value: id)])
                }
                MacMenuItem("Oppdater all metadata", systemImage: "arrow.clockwise") {
                    run("Oppdaterer metadata for \(library.name) …") { try await $0.macRefreshLibraryMetadata(id) }
                }
                MacMenuItem("Analyser", systemImage: "waveform") {
                    run("Analyserer \(library.name) …") { try await $0.macAnalyzeLibrary(id) }
                }
                // Jellyfin fjerner manglende filer selv – papirkurven finnes bare med den innebygde skanneren
                if data.extras?.usesJellyfin != true {
                    MacMenuItem("Tøm papirkurven", systemImage: "trash") {
                        run("Papirkurven er tømt") { try await $0.macEmptyTrash(libraryId: id) }
                    }
                }
                MacMenuDivider()
                MacMenuItem("Slett bibliotek …", systemImage: "trash", danger: true) { confirmDelete = true }
            }
        }
    }

    /// Svar med en gang: melding nå, og aktiviteten oppe til høyre spør serveren med en gang (resultatet kommer når
    /// skanningen er ferdig).
    private func scan(_ id: String) {
        let api = model.api
        let name = library.name
        Task {
            do {
                let label = try await api.macScanLibraryLabel(id)
                router.show("\(label ?? "Skanner \(name)") …", tone: .info)
                router.activityPoke += 1
            } catch {
                router.show(error.localizedDescription, tone: .error)
            }
        }
    }

    private func run(_ ok: String, _ work: @escaping (APIClient) async throws -> Void) {
        let api = model.api
        Task {
            do {
                try await work(api)
                router.show(ok, tone: .success)
            } catch {
                router.show(error.localizedDescription, tone: .error)
            }
        }
    }

    private func delete(_ id: String) {
        let api = model.api
        Task {
            do {
                try await api.macDeleteLibrary(id)
                router.show("Biblioteket er slettet", tone: .success)
                model.libraryVersion += 1
                router.go(.start)
            } catch {
                router.show(error.localizedDescription, tone: .error)
            }
        }
    }
}
#endif

#if os(macOS)
/// `.card__tool--edit` på web: rund 32 pt knapp uten flate, `--fill-active` ved hover (ingen Liquid Glass på Mac).
private struct MacCardToolButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(hovering ? WebUI.fillActive : .clear))
                .contentShape(Circle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}
#endif
