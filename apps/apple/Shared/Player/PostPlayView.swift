import SwiftUI
#if os(iOS)
import UIKit
#endif

// «Etter avspilling» på iPhone og iPad (eierens ønske 1.12.2026, som Plex): når det er ca. 10 sekunder igjen av
// episoden (eller filen er ferdig) tar en helside over spilleren. Videoen står på pause bak.
//
//   Nettopp avspilt        Neste • 4             Neste episodes tittel
//   [kort med ↻▶]          [kort med ▶]          S3 • E2
//   Tittel / S3 • E1       Tittel / S3 • E2      Omtalen …
//
//   På dekk
//   [kort] [kort] [kort] …   (Fortsett å se og neste episoder i andre serier, fra Hjem)
//
// Målene er tatt fra Plex på iPad (1210 × 834 pt): overskriftene 21 pt fet 16 fra kanten, kortene 157 × 88 med
// hjørner 5, «Neste» 190 fra kanten, tittelen til høyre 369 fra kanten, «På dekk» 264 ned. iPhone liggende får de samme
// kolonnene litt høyere opp, og siden ruller; iPhone stående får en loddrett utgave. Nedtellingen («Neste • 4») spiller neste episode når den når null; etter tre episoder på rad av seg selv
// (AutoNextChain) står det bare «Neste», og brukeren må trykke. Filmer har ingen «Neste»: siden viser «Nettopp avspilt»
// og «På dekk». ✕ lukker spilleren, sveip ned lukker bare siden (videoen står på pause der den var).
// Små, egne View-typer og AnyView mellom de store delene: hold de generiske typene grunne (se CLAUDE.md om demangleren).

/// Det helsiden viser. Ligger utenfor `#if os(iOS)` fordi PlayerController (alle plattformer) holder den.
struct PostPlayContent: Equatable {
    var justPlayed: ItemSummary
    var next: ItemSummary?
    var nextOverview: String?
    /// Sekunder igjen til neste episode starter av seg selv; nil = ingen nedtelling (brukeren må trykke).
    var countdown: Int?
    var onDeck: [ItemSummary]
}

enum PostPlayText {
    /// «S3 • E1» for episoder, året for filmer.
    static func code(_ item: ItemSummary) -> String {
        let parts = [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: " • ") }
        return item.year.map(String.init) ?? ""
    }

    /// «S1 • E1 • Serie • 24 min» (episoder) eller «2019 • 1 t 52 min» (filmer).
    static func onDeckLine(_ item: ItemSummary) -> String {
        var parts: [String] = []
        if item.type == .episode {
            if let s = item.seasonNumber { parts.append("S\(s)") }
            if let e = item.episodeNumber { parts.append("E\(e)") }
            if let show = item.showTitle, !show.isEmpty { parts.append(show) }
        } else if let year = item.year {
            parts.append(String(year))
        }
        if let runtime = Format.runtime(item.runtime) { parts.append(runtime) }
        return parts.joined(separator: " • ")
    }

    /// «Neste • 4» / «Neste»
    static func nextHeader(_ countdown: Int?) -> String {
        countdown.map { "Neste • \($0)" } ?? "Neste"
    }
}

#if os(iOS)
struct PostPlayView: View {
    @Environment(AppModel.self) private var model
    let content: PostPlayContent
    /// «Nettopp avspilt»: spill av fra start.
    let onReplay: () -> Void
    /// «Neste»: spill av neste med en gang.
    let onPlayNext: () -> Void
    /// «På dekk»: spill av den tittelen.
    let onPlay: (ItemSummary) -> Void
    /// Sveip ned: lukk bare siden.
    let onDismiss: () -> Void
    /// ✕: lukk spilleren.
    let onClosePlayer: () -> Void

    @State private var palette: CornerPalette?
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Bakgrunnen tones etter neste episodes bilde (eller det som nettopp ble spilt).
    private var tintURL: URL? {
        let item = content.next ?? content.justPlayed
        return model.api.imageURL(item.landscapeImagePath, width: 320)
    }

    var body: some View {
        GeometryReader { geo in
            // iPad, og iPhone liggende: kolonnene side om side. Lav skjerm (iPhone liggende): litt høyere opp, og siden ruller.
            let wide = geo.size.width >= 700
            let short = geo.size.height < 560
            ZStack(alignment: .topLeading) {
                PostPlayBackground(palette: palette)
                    .ignoresSafeArea()
                layout(wide: wide, short: short)
                PostPlayCloseButton(top: wide ? (short ? 10 : 40) : 6, trailing: wide ? 18 : 8, ignoresTop: wide && !short,
                                    action: onClosePlayer)
            }
        }
        // Hele flaten tar imot trykk og sveip, så ingenting går gjennom til spilleren bak.
        .contentShape(Rectangle())
        .offset(y: drag)
        .simultaneousGesture(dismissDrag)
        .task(id: tintURL) {
            let found = await ArtworkTint.palette(for: tintURL)
            withAnimation(.easeOut(duration: 0.4)) { palette = found }
        }
        .accessibilityAction(.escape, onDismiss)
        .preferredColorScheme(.dark)
    }

    private func layout(wide: Bool, short: Bool) -> AnyView {
        let actions = PostPlayActions(onReplay: onReplay, onPlayNext: onPlayNext, onPlay: onPlay)
        if wide, short {
            return AnyView(
                ScrollView(.vertical, showsIndicators: false) {
                    PostPlayWideLayout(content: content, actions: actions, top: 22, fills: false)
                        .padding(.bottom, 24)
                }
            )
        }
        if wide {
            return AnyView(PostPlayWideLayout(content: content, actions: actions))
        }
        return AnyView(PostPlayCompactLayout(content: content, actions: actions))
    }

    /// Dra ned: siden følger fingeren og lukkes etter et stykke (eller et raskt kast).
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                let dy = value.translation.height
                guard dy > 0, abs(dy) > abs(value.translation.width) * 1.2 else { return }
                drag = dy
            }
            .onEnded { value in
                let dy = value.translation.height
                let vertical = abs(dy) > abs(value.translation.width) * 1.2
                if vertical, dy > 110 || value.predictedEndTranslation.height > 260 {
                    onDismiss()
                } else {
                    withAnimation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion)) { drag = 0 }
                }
            }
    }
}

struct PostPlayActions {
    let onReplay: () -> Void
    let onPlayNext: () -> Void
    let onPlay: (ItemSummary) -> Void
}

// MARK: - Bakgrunn

/// Mørk gradient fra plomme øverst til dyp blå nederst (Plex), tonet mot fargene i bildet.
private struct PostPlayBackground: View {
    let palette: CornerPalette?

    private static let baseTop = SIMD3<Double>(45, 18, 30) / 255
    private static let baseBottom = SIMD3<Double>(18, 30, 55) / 255

    var body: some View {
        LinearGradient(colors: [color(top), color(bottom)], startPoint: .top, endPoint: .bottom)
    }

    private var top: SIMD3<Double> {
        guard let palette else { return Self.baseTop }
        return Self.mix(Self.baseTop, Self.deep((palette.topLeading + palette.topTrailing) / 2, level: 0.2), 0.55)
    }

    private var bottom: SIMD3<Double> {
        guard let palette else { return Self.baseBottom }
        return Self.mix(Self.baseBottom, Self.deep((palette.bottomLeading + palette.bottomTrailing) / 2, level: 0.22), 0.35)
    }

    private func color(_ c: SIMD3<Double>) -> Color { Color(red: c.x, green: c.y, blue: c.z) }

    /// Samme fargetone, men så mørk at den sterkeste kanalen er `level`.
    private static func deep(_ c: SIMD3<Double>, level: Double) -> SIMD3<Double> {
        let peak = max(c.x, c.y, c.z, 0.001)
        return c * (level / peak)
    }

    private static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        a * (1 - t) + b * t
    }
}

// MARK: - iPad

/// Plex på iPad, målt i pt fra øverste venstre hjørne av skjermen (statuslinjen synes).
private struct PostPlayWideLayout: View {
    let content: PostPlayContent
    let actions: PostPlayActions
    /// Fra toppen av skjermen til midten av overskriftene minus halve høyden (Plex på iPad: 52).
    var top: CGFloat = 52
    /// Fyller skjermen og går opp under statuslinjen (iPad). Av når siden ruller (iPhone liggende).
    var fills = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                PostPlayColumn(header: "Nettopp avspilt", item: content.justPlayed, replay: true, width: 157,
                               action: actions.onReplay)
                if let next = content.next {
                    PostPlayColumn(header: PostPlayText.nextHeader(content.countdown), item: next, replay: false,
                                   width: 157, action: actions.onPlayNext)
                        .padding(.leading, 17)
                    PostPlayNextDetails(next: next, overview: content.nextOverview, compact: false)
                        .padding(.leading, 22)
                        .padding(.top, 35)
                        .padding(.trailing, 70)
                }
            }
            // «På dekk» står 264 ned (midten av overskriften) selv om omtalen er kort.
            .frame(minHeight: 200, alignment: .top)
            PostPlayOnDeck(items: content.onDeck, cardWidth: 157, gutter: 16, onPlay: actions.onPlay)
        }
        .padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .padding(.leading, 16)
        .ignoresSafeArea(edges: fills ? .top : [])
    }
}

// MARK: - iPhone

/// Samme innhold loddrett: de to kortene side om side, så neste episode og «På dekk».
private struct PostPlayCompactLayout: View {
    let content: PostPlayContent
    let actions: PostPlayActions

    var body: some View {
        GeometryReader { geo in
            let width = min(200, max(120, (geo.size.width - 16 * 2 - 14) / 2))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .top, spacing: 14) {
                        PostPlayColumn(header: "Nettopp avspilt", item: content.justPlayed, replay: true, width: width,
                                       action: actions.onReplay)
                        if let next = content.next {
                            PostPlayColumn(header: PostPlayText.nextHeader(content.countdown), item: next, replay: false,
                                           width: width, action: actions.onPlayNext)
                        }
                    }
                    .padding(.horizontal, 16)
                    if let next = content.next {
                        PostPlayNextDetails(next: next, overview: content.nextOverview, compact: true)
                            .padding(.horizontal, 16)
                    }
                    PostPlayOnDeck(items: content.onDeck, cardWidth: 157, gutter: 16, onPlay: actions.onPlay)
                        .padding(.leading, 16)
                }
                .padding(.top, 58)
                .padding(.bottom, 32)
            }
        }
    }
}

// MARK: - Deler

/// Overskrift, 16:9-kort med rund knapp i midten, tittel og «S3 • E1» midtstilt under.
private struct PostPlayColumn: View {
    @Environment(AppModel.self) private var model
    let header: String
    let item: ItemSummary
    let replay: Bool
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(header)
                .font(.system(size: 21, weight: .bold))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: header)
                .lineLimit(1)
                .fixedSize()
                .frame(height: 25, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button(action: action) {
                VStack(spacing: 0) {
                    ArtworkView(url: model.api.imageURL(item.landscapeImagePath, width: ImageWidth.thumb),
                                aspectRatio: 16 / 9, cornerRadius: 5, placeholderSymbol: "tv")
                        .frame(width: width)
                        .overlay { PostPlayGlyph(replay: replay) }
                    Text(item.type == .episode ? Format.episodeTitle(item) : item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.top, 7)
                    Text(PostPlayText.code(item))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 3)
                }
                .frame(width: width)
                .multilineTextAlignment(.center)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .padding(.top, 19)
            .accessibilityLabel(replay ? "Spill av \(item.title) på nytt" : "Spill av \(item.title)")
            .accessibilityHint(PostPlayText.code(item))
        }
        .foregroundStyle(.white)
        .frame(width: width, alignment: .leading)
    }
}

/// Mørk glassirkel (46 pt) med ▶ eller ↻▶ («spill av på nytt»).
private struct PostPlayGlyph: View {
    let replay: Bool

    var body: some View {
        ZStack {
            if replay {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 22, weight: .medium))
                Image(systemName: "play.fill")
                    .font(.system(size: 7, weight: .black))
                    .offset(x: 0.5, y: 1.5)
            } else {
                Image(systemName: "play.fill")
                    .font(.system(size: 20, weight: .bold))
                    .offset(x: 1.5)
            }
        }
        .foregroundStyle(.white)
        .frame(width: 46, height: 46)
        .skjoldGlass(.clear, in: Circle(), tint: Color.black.opacity(0.55))
        .shadow(color: .black.opacity(0.35), radius: 8)
        .accessibilityHidden(true)
    }
}

/// Til høyre for kortene: neste episodes tittel stor, «S3 • E2» og omtalen.
private struct PostPlayNextDetails: View {
    let next: ItemSummary
    let overview: String?
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // «3. Brevet» (bare «Episode 3» når navnet er generisk)
            Text(next.type == .episode ? Format.episodeTitle(next) : next.title)
                .font(.system(size: compact ? 20 : 22, weight: .bold))
                .lineLimit(2)
            Text(PostPlayText.code(next))
                .font(.system(size: compact ? 18 : 22, weight: .bold))
                .padding(.top, compact ? 8 : 18)
            if let overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineSpacing(2)
                    .lineLimit(compact ? 6 : 4)
                    .padding(.top, compact ? 10 : 16)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: 500, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// «På dekk»: en vannrett rad med kort (Fortsett å se og neste episoder i andre serier).
private struct PostPlayOnDeck: View {
    let items: [ItemSummary]
    let cardWidth: CGFloat
    let gutter: CGFloat
    let onPlay: (ItemSummary) -> Void

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("På dekk")
                    .font(.system(size: 21, weight: .bold))
                    .frame(height: 25, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(items) { item in
                            PostPlayOnDeckCard(item: item, width: cardWidth) { onPlay(item) }
                        }
                    }
                    .padding(.trailing, gutter)
                }
                // En vannrett ScrollView tar all høyden den får.
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .transition(.opacity)
        }
    }
}

private struct PostPlayOnDeckCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                ArtworkView(url: model.api.imageURL(item.landscapeImagePath, width: ImageWidth.thumb),
                            aspectRatio: 16 / 9, cornerRadius: 5, placeholderSymbol: item.type == .movie ? "film" : "tv")
                    .frame(width: width)
                    .overlay(alignment: .bottom) { progress }
                Text(item.type == .episode ? (item.episodeName ?? item.showTitle ?? item.title) : item.title)
                    .font(.system(size: 15))
                    .lineLimit(1)
                    .padding(.top, 6)
                Text(PostPlayText.onDeckLine(item))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, PostPlayText.onDeckLine(item)].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint("Spiller av")
    }

    @ViewBuilder
    private var progress: some View {
        if item.userData.progress > 0, !item.userData.played {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.28))
                    Capsule().fill(Theme.accent).frame(width: geo.size.width * min(max(item.userData.progress, 0), 1))
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 8)
            .padding(.bottom, 7)
        }
    }
}

/// Tynn hvit ✕ øverst til høyre (Plex: 22 pt, midten 40 fra høyre kant og 62 ned på iPad). Lukker spilleren.
private struct PostPlayCloseButton: View {
    let top: CGFloat
    let trailing: CGFloat
    let ignoresTop: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Button(action: action) {
                Image(systemName: "xmark")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Lukk spilleren")
        }
        .padding(.top, top)
        .padding(.trailing, trailing)
        .ignoresSafeArea(edges: ignoresTop ? .top : [])
    }
}

// MARK: - Demo (skjermbilder fra simulatoren)

/// `-SkjoldOpen postplay:<episode-id>` (LaunchHook.swift): viser helsiden med demodata, uten spilleren bak.
final class PostPlayPreviewController: UIHostingController<AnyView> {
    init(model: AppModel, content: PostPlayContent) {
        super.init(rootView: AnyView(EmptyView()))
        modalPresentationStyle = .fullScreen
        view.backgroundColor = .black
        let close: () -> Void = { [weak self] in self?.dismiss(animated: true) }
        let play: (String) -> Void = { [weak self] id in
            self?.dismiss(animated: true) {
                PlayerPresenter.shared.present(PlayRequest(itemId: id, startPosition: nil), model: model)
            }
        }
        rootView = AnyView(
            PostPlayView(content: content,
                         onReplay: { play(content.justPlayed.id) },
                         onPlayNext: { if let next = content.next { play(next.id) } },
                         onPlay: { play($0.id) },
                         onDismiss: close,
                         onClosePlayer: close)
                .environment(model)
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    /// Henter episoden, neste episode i sesongen (eller første i neste sesong) og «På dekk», og viser siden.
    @MainActor
    static func present(itemId: String, model: AppModel) async {
        let api = model.api
        guard let detail = try? await api.item(itemId) else { return }
        let current = detail.summary
        var next: ItemSummary?
        if let seasonId = current.seasonId, let list = try? await api.children(seasonId) {
            let episodes = list.filter { $0.type == .episode }.sorted { ($0.episodeNumber ?? 0) < ($1.episodeNumber ?? 0) }
            if let index = episodes.firstIndex(where: { $0.id == current.id }), index + 1 < episodes.count {
                next = episodes[index + 1]
            }
        }
        let home = try? await api.home()
        let skip = Set([current.id, next?.id].compactMap { $0 })
        var seen = Set<String>()
        let onDeck = ((home?.continueWatching ?? []) + (home?.nextUp ?? [])).filter { item in
            !skip.contains(item.id) && (current.showId == nil || item.showId != current.showId) && seen.insert(item.id).inserted
        }
        let content = PostPlayContent(justPlayed: current, next: next, nextOverview: next?.overview,
                                      countdown: next == nil ? nil : 4, onDeck: Array(onDeck.prefix(12)))
        guard let top = PlayerPresenter.topViewController() else { return }
        top.present(PostPlayPreviewController(model: model, content: content), animated: true)
    }
}
#endif
