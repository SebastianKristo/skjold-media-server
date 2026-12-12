import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Bevegelsesspråket
//
// Felles for alle Skjold Media-klientene (web og Android bruker de samme verdiene):
// - mikrointeraksjoner (trykk, fokus, små tilstandsskift) 120–200 ms,
// - innganger og overganger 250–400 ms,
// - fjær uten synlig sprett, bare opasitet / skala / forskyvning,
// - aldri animasjon på hver dataoppdatering,
// - «Reduser bevegelse» gir en enkel toning eller ingenting.

enum Motion {
    /// Mikrointeraksjoner: trykk, fokus, små tilstandsskift (160 ms).
    static let quick = Animation.easeOut(duration: 0.16)
    /// Trykk på kort og knapper: rask fjær uten sprett.
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.9)
    /// De fleste overganger (paneler, kort, menyer): fjær uten synlig sprett.
    static let standard = Animation.spring(response: 0.35, dampingFraction: 0.85)
    /// Innganger (rader, overskrifter, kort i spilleren).
    static let entrance = Animation.spring(response: 0.4, dampingFraction: 0.9)
    /// Krysstoning av innhold (episodelister, tekst, tellere).
    static let fade = Animation.easeInOut(duration: 0.28)
    /// Den eneste animasjonen når «Reduser bevegelse» er på: en kort, rolig toning.
    static let reduced = Animation.easeInOut(duration: 0.2)

    /// Bilder toner inn på 300 ms og «setter seg» fra denne skalaen.
    static let imageReveal: Double = 0.3
    static let imageSettleScale: CGFloat = 1.03

    /// Trinnvis inngang i rader og rutenett: 35 ms mellom kortene, bare de første åtte, 8 pt løft.
    static let staggerStep: Double = 0.035
    static let staggerLimit = 8
    static let rise: CGFloat = 8
    /// Kort som kommer til syne senere enn dette etter at raden dukket opp (rulling), vises uten inngang.
    static let staggerWindow: TimeInterval = 0.6

    /// Systeminnstillingen «Reduser bevegelse» for kode utenfor visninger (visninger bruker miljøverdien).
    static var prefersReducedMotion: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    /// `animation`, eller den korte toningen når «Reduser bevegelse» er på.
    static func respecting(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

// MARK: - Inngang

/// Holder tiden en rad eller et rutenett først ble vist, så bare kortene som er synlige da får inngangen.
final class EntranceClock {
    private var start: Date?

    /// Sekunder siden første kort i raden dukket opp (0 for det første).
    func elapsed() -> TimeInterval {
        let now = Date()
        guard let start else {
            self.start = now
            return 0
        }
        return now.timeIntervalSince(start)
    }
}

/// Toner inn og løfter seg 8 pt første gang visningen dukker opp – aldri igjen ved ny data eller tilbakenavigering.
private struct SkjoldAppearModifier: ViewModifier {
    let delay: Double
    let clock: EntranceClock?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool

    init(delay: Double, enabled: Bool = true, clock: EntranceClock? = nil) {
        self.delay = delay
        self.clock = clock
        #if os(tvOS)
        // Apple TV: no entrance – a fully transparent card can miss the first focus, and focus has its own motion.
        _shown = State(initialValue: true)
        #else
        _shown = State(initialValue: !enabled)
        #endif
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : Motion.rise)
            .onAppear {
                guard !shown else { return }
                if let clock, clock.elapsed() > Motion.staggerWindow {
                    shown = true
                    return
                }
                withAnimation(reduceMotion ? Motion.reduced : Motion.entrance.delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// Første inngang: toning + 8 pt løft (bare toning med «Reduser bevegelse»).
    func skjoldAppear(delay: Double = 0) -> some View {
        modifier(SkjoldAppearModifier(delay: delay))
    }

    /// Trinnvis inngang for kort nummer `index` i en rad. Bare de første åtte animeres.
    func skjoldAppear(index: Int, clock: EntranceClock?) -> some View {
        modifier(SkjoldAppearModifier(delay: Double(min(index, Motion.staggerLimit)) * Motion.staggerStep,
                                      enabled: index < Motion.staggerLimit, clock: clock))
    }
}

/// `ForEach` der de første kortene toner inn trinnvis første gang raden vises.
struct StaggeredForEach<Data: RandomAccessCollection, Content: View>: View where Data.Element: Identifiable {
    let data: Data
    let content: (Data.Element) -> Content

    @State private var clock = EntranceClock()

    init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.content = content
    }

    var body: some View {
        // Bare de første `staggerLimit` kortene trenger plassen sin (resten får ingen inngang), så listen kopieres
        // ikke (`Array(data.enumerated())` kopierte hele listen hver gang).
        let lead = data.prefix(Motion.staggerLimit).map(\.id)
        ForEach(data) { element in
            content(element)
                .skjoldAppear(index: lead.firstIndex(of: element.id) ?? Motion.staggerLimit, clock: clock)
        }
    }
}

// MARK: - Trykk

/// Diskret trykkrespons for egne knapper (skala 0,97). På Apple TV løfter den fokuserte knappen seg og får en lys kant.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressScaleBody(configuration: configuration)
    }

    private struct PressScaleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            #if os(tvOS)
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.05 : 1))
                .brightness(isFocused ? 0.06 : 0)
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 18, y: 10)
                .overlay {
                    Capsule().stroke(Color.white.opacity(isFocused ? 0.85 : 0), lineWidth: 2)
                }
                .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: isFocused)
                .animation(Motion.press, value: configuration.isPressed)
            #else
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(configuration.isPressed ? 0.9 : 1)
                .animation(Motion.press, value: configuration.isPressed)
                .skjoldTrykkHaptikk(configuration.isPressed)
                .skjoldHover(.highlight)
            #endif
        }
    }
}

#if !os(tvOS)
/// Kort (plakater, «Fortsett å se», kategorier, personer): krymper til 0,97 mens det holdes, og forteller
/// zoom-kilden at det er dette kortet som åpnes. Ser ellers ut som `.plain`. Apple TV bruker `.card` (fokusløft).
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CardPressBody(configuration: configuration)
    }

    private struct CardPressBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .environment(\.skjoldCardPressed, configuration.isPressed)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(configuration.isPressed ? 0.92 : 1)
                .animation(Motion.press, value: configuration.isPressed)
                .skjoldTrykkHaptikk(configuration.isPressed)
                .skjoldHover(.lift)
        }
    }
}

/// Knapper som før var `.plain` (ikonknapper, rader, lenker): dempes og krymper litt mens de holdes, med et lett dunk.
/// Store flater (over 220 pt høye, f.eks. et usynlig lag over hele spilleren) dempes bare. Ser ellers ut som `.plain`.
/// Brukes via `skjoldPlainButton()`, som gir `.plain` på Mac og Apple TV (der har knappene systemets egen respons).
struct TrykkPlainStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TrykkPlainBody(configuration: configuration)
    }

    private struct TrykkPlainBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled
        @State private var hoyde: CGFloat = 0

        var body: some View {
            let trykket = configuration.isPressed && isEnabled
            let liten = hoyde < 220
            configuration.label
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hoyde = $0 }
                .opacity(trykket ? (liten ? 0.6 : 0.85) : 1)
                .scaleEffect(trykket && liten && !reduceMotion ? 0.96 : 1)
                .animation(Motion.press, value: configuration.isPressed)
                .skjoldTrykkHaptikk(trykket)
                // Store flater (f.eks. laget over hele spilleren) lyser ikke opp
                .skjoldHover(liten ? .highlight : .none)
        }
    }
}
#endif

#if os(iOS)
/// `.plain` med et lett dunk når knappen trykkes ned.
struct KunHaptikkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.skjoldTrykkHaptikk(configuration.isPressed).skjoldHover(.highlight)
    }
}
#endif

// MARK: - Hover (iPad: musepeker, styreflate og Apple Pencil)
//
// Eierens ønske 12.12.2026: hover skal virke i hele iPad-appen, også med Apple Pencil som svever over skjermen.
// Knappestilene over bruker dette, så alle knapper og kort får det. Pekeren får systemets egen form (`hoverEffect`),
// og `onHover` (som også melder Apple Pencil) gir kortene et lite løft og knappene litt lys. Mac og Apple TV har sitt eget.

enum SkjoldHoverKind {
    /// Kort: løftes litt med skygge.
    case lift
    /// Knapper, rader og lenker: litt lysere, og pekeren får knappens form.
    case highlight
    case none
}

#if os(iOS)
private struct SkjoldHoverModifier: ViewModifier {
    let kind: SkjoldHoverKind
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        switch kind {
        case .none:
            content
        case .lift:
            content
                .scaleEffect(hovering && !reduceMotion ? 1.03 : 1)
                .shadow(color: .black.opacity(hovering ? 0.4 : 0), radius: 16, y: 10)
                .brightness(hovering ? 0.03 : 0)
                .zIndex(hovering ? 1 : 0)
                .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: hovering)
                .onHover { hovering = $0 }
        case .highlight:
            content
                .brightness(hovering ? 0.08 : 0)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onHover { hovering = $0 }
                .hoverEffect(.highlight)
        }
    }
}
#endif

extension View {
    /// Hover på iPad (musepeker, styreflate og Apple Pencil). Ingenting på Mac og Apple TV.
    @ViewBuilder
    func skjoldHover(_ kind: SkjoldHoverKind) -> some View {
        #if os(iOS)
        modifier(SkjoldHoverModifier(kind: kind))
        #else
        self
        #endif
    }
}

// MARK: - Haptikk (iPhone og iPad)
//
// Lett dunk når en knapp trykkes ned, valg-dunk når fanen byttes, og varsel ved feil og suksess.
// Mac og Apple TV har ingen haptikk her.

enum Haptikk {
    static func lett() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.8)
        #endif
    }
    static func valg() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
    static func suksess() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
    static func feil() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }
}

extension View {
    /// Lett dunk når `pressed` blir sann (knappen trykkes ned).
    @ViewBuilder
    func skjoldTrykkHaptikk(_ pressed: Bool) -> some View {
        #if os(iOS)
        self.sensoryFeedback(.impact(weight: .light, intensity: 0.8), trigger: pressed) { _, ny in ny }
        #else
        self
        #endif
    }

    /// Valg-dunk når `verdi` endres (faner, filtre, segmenter).
    @ViewBuilder
    func skjoldValgHaptikk<V: Equatable>(_ verdi: V) -> some View {
        #if os(iOS)
        self.sensoryFeedback(.selection, trigger: verdi)
        #else
        self
        #endif
    }

    /// Som `.plain`, men med et lett dunk på iPhone og iPad. For glassknapper som har systemets egen trykkeffekt.
    @ViewBuilder
    func skjoldPlainHaptikkButton() -> some View {
        #if os(iOS)
        self.buttonStyle(KunHaptikkStyle())
        #else
        self.buttonStyle(.plain)
        #endif
    }

    /// Trykkrespons for knapper som ellers ville vært `.plain` (se `TrykkPlainStyle`).
    @ViewBuilder
    func skjoldPlainButton() -> some View {
        #if os(iOS)
        self.buttonStyle(TrykkPlainStyle())
        #else
        self.buttonStyle(.plain)
        #endif
    }
}

extension View {
    /// Trykkrespons for kort: `CardPressStyle` på iPhone, iPad og Mac, `.plain` på Apple TV (fokusløftet tar over).
    @ViewBuilder
    func skjoldCardPress() -> some View {
        #if os(tvOS)
        self.buttonStyle(.plain)
        #else
        self.buttonStyle(CardPressStyle())
        #endif
    }
}

private struct CardPressedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Sant mens kortet rundt holdes nede (satt av `CardPressStyle`).
    var skjoldCardPressed: Bool {
        get { self[CardPressedKey.self] }
        set { self[CardPressedKey.self] = newValue }
    }

    /// Navnerommet for zoom-overgangen plakat → detaljside (ett per navigasjonsstabel, satt av `TabRoot`).
    var skjoldZoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

// MARK: - Zoom plakat → detaljside (iOS 18+)
//
// Samme element kan stå i flere rader (f.eks. «Nylig lagt til» og «Topp vurdert»). For at zoomen skal starte fra
// plakaten som faktisk ble trykket, bærer bare det sist trykkede kortet elementets id som kilde; de andre har en
// egen, unik id. Detaljsiden zoomer bare når den åpnes fra et slikt kort – ellers vanlig push.

/// Ikke observert: hvert kort følger bare sitt eget `ZoomCardToken`, så et trykk tegner bare det nye og det forrige
/// kortet på nytt (ikke alle kortene på siden). `activeItem` leses én gang når detaljsiden bygges.
final class ZoomSourceTracker {
    static let shared = ZoomSourceTracker()

    /// Kortet som sist ble trykket, og elementet det viser.
    private weak var activeCard: ZoomCardToken?
    private(set) var activeItem: String?

    func press(card: ZoomCardToken, item: String) {
        if activeCard !== card {
            activeCard?.isSource = false
            card.isSource = true
            activeCard = card
        }
        activeItem = item
    }
}

/// Ett per kort: om kortet er kilden for zoomen (det sist trykkede).
@Observable
final class ZoomCardToken {
    var isSource = false
    @ObservationIgnored let id = UUID()
}

private struct ZoomSourceModifier: ViewModifier {
    let itemId: String
    let cornerRadius: CGFloat

    @Environment(\.skjoldZoomNamespace) private var namespace
    @Environment(\.skjoldCardPressed) private var pressed
    @State private var card = ZoomCardToken()

    func body(content: Content) -> some View {
        #if os(iOS)
        if let namespace {
            if #available(iOS 18, *) {
                let tracker = ZoomSourceTracker.shared
                let sourceID = card.isSource ? itemId : "kort-\(card.id.uuidString)"
                content
                    .matchedTransitionSource(id: sourceID, in: namespace) { source in
                        source.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    }
                    .onChange(of: pressed) { _, isPressed in
                        if isPressed { tracker.press(card: card, item: itemId) }
                    }
            } else {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Bestemmer én gang (når siden bygges) om detaljsiden skal zoome inn fra et kort, så overgangen ikke bytter
/// underveis og siden aldri bygges på nytt.
private struct ZoomDestinationModifier: ViewModifier {
    @Environment(\.skjoldZoomNamespace) private var namespace
    @State private var sourceID: String?

    init(itemId: String) {
        let tracker = ZoomSourceTracker.shared
        _sourceID = State(initialValue: tracker.activeItem == itemId && !Motion.prefersReducedMotion ? itemId : nil)
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        if let namespace, let sourceID {
            if #available(iOS 18, *) {
                content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
            } else {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// Plakaten detaljsiden zoomer ut fra (iOS 18+; ellers ingen endring).
    func skjoldZoomSource(_ itemId: String, cornerRadius: CGFloat = Theme.cardRadius) -> some View {
        modifier(ZoomSourceModifier(itemId: itemId, cornerRadius: cornerRadius))
    }

    /// Detaljsiden zoomer inn fra plakaten som ble trykket (iOS 18+; ellers vanlig push).
    func skjoldZoomDestination(_ itemId: String) -> some View {
        modifier(ZoomDestinationModifier(itemId: itemId))
    }
}

// MARK: - Lasting

/// Et mykt lysskjær som glir over plassholderen mens bildet lastes. Vises ikke med «Reduser bevegelse».
private struct ShimmerModifier: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if active && !reduceMotion {
                ShimmerBand()
            }
        }
    }
}

private struct ShimmerBand: View {
    @State private var phase: CGFloat = -0.6

    var body: some View {
        GeometryReader { geo in
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.07), .white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geo.size.width * 0.6, height: geo.size.height)
                .offset(x: phase * geo.size.width * 1.6)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}

extension View {
    /// Lysskjær over en plassholder mens noe lastes.
    func skjoldShimmer(_ active: Bool = true) -> some View {
        modifier(ShimmerModifier(active: active))
    }
}
