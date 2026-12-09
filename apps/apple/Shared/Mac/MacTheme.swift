#if os(macOS)
import SwiftUI
import AppKit

// Mac-appen er en kopi av webklienten (eierens ønske 01.12.2026: «Mac-appen skal være en kopi av web siden, bare laget i
// app format og kode»). Verdiene her er de samme som i web/src/styles/tokens.css (docs/DESIGN.md «Designsystemet på
// web»): koksgrå flate #1f1f1f, systemskrift for tekst, Sora bare i ordmerket, IBM Plex Mono for små etiketter.
// Flytende kontroller får Liquid Glass på macOS 26 (CLAUDE.md regel 2) via hjelperne i Design/Theme.swift.

extension Color {
    /// Farge fra en sekssifret hex-verdi (0x1F1F1F).
    init(macHex hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Webens tokens (tokens.css) for Mac-appen.
enum WebUI {
    // MARK: Farger
    static let bg = Color(macHex: 0x1F1F1F)
    static let surface1 = Color(macHex: 0x252525)
    static let surface2 = Color(macHex: 0x2A2A2A)
    static let surface3 = Color(macHex: 0x333333)
    static let surfacePop = Color(macHex: 0x2C2C2C)
    static let topbar = Color(macHex: 0x181818)
    static let placeholder = Color(macHex: 0x262626)
    static let line = Color.white.opacity(0.08)
    static let lineStrong = Color.white.opacity(0.14)
    static let text = Color(macHex: 0xF2F2EE)
    static let text2 = Color(macHex: 0xF2F2EE, opacity: 0.64)
    static let text3 = Color(macHex: 0xF2F2EE, opacity: 0.40)
    static let fill = Color.white.opacity(0.07)
    static let fillHover = Color.white.opacity(0.12)
    static let fillActive = Color.white.opacity(0.18)

    /// Aksenten (standard Skjold-gull): `--accent`, `--accent-base`, `--accent-light`, `--accent-contrast`.
    static let accent = Color(.sRGB, red: 224 / 255, green: 169 / 255, blue: 62 / 255, opacity: 1)
    static let accentBase = Color(.sRGB, red: 217 / 255, green: 164 / 255, blue: 65 / 255, opacity: 1)
    static let accentLight = Color(.sRGB, red: 240 / 255, green: 196 / 255, blue: 106 / 255, opacity: 1)
    static let accentContrast = Color(macHex: 0x1A1204)
    static let accentSoft = accent.opacity(0.16)

    static let success = Color(macHex: 0x5BD38A)
    static let danger = Color(macHex: 0xF2685E)
    static let warning = Color(macHex: 0xE8A33A)
    static let info = Color(macHex: 0x7AA7FF)

    // MARK: Hjørner
    static let rXS: CGFloat = 4
    static let rSM: CGFloat = 8
    static let rMD: CGFloat = 12
    static let rLG: CGFloat = 16
    static let rXL: CGFloat = 24

    // MARK: Skrift (px = punkter)
    static let fsMicro: CGFloat = 10
    static let fsLabel: CGFloat = 11
    static let fsCaption: CGFloat = 12
    static let fsSmall: CGFloat = 13
    static let fsControl: CGFloat = 14
    static let fsBody: CGFloat = 15
    static let fsHeadline: CGFloat = 17
    static let fsSubtitle: CGFloat = 20
    static let fsHeading: CGFloat = 22
    static let fsTitle: CGFloat = 28

    // MARK: Oppsett
    /// Sidemargen (`--gutter`).
    static let gutter: CGFloat = 40
    /// Luften rundt toppfeltet og sidepanelet (`--shell-gap`).
    static let shellGap: CGFloat = 8
    /// Høyden på den mørke toppfelt-flaten (`--nav-h` minus luften over).
    static let topbarHeight: CGFloat = 56
    /// Sidepanelet: full bredde og ikonskinne (`--sidebar-w`, `--sidebar-w-compact`).
    static let sidebarWidth: CGFloat = 260
    static let sidebarRail: CGFloat = 76

    // MARK: Plakater
    static let posterMin: Double = 150
    static let posterMax: Double = 260
    static let posterDefault: Double = 182
    /// Portrettene i «Skuespillere og team».
    static let personWidth: CGFloat = 140

    /// Hero-titler på detaljsidene (`--fs-hero`: clamp(26px, 2.4vw, 36px)).
    static func heroSize(for width: CGFloat) -> CGFloat { min(36, max(26, width * 0.024)) }
}

extension Font {
    /// Systemskriften i en av webens størrelser.
    static func web(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// IBM Plex Mono (`--font-mono`) for små etiketter, tall og koder.
    static func webMono(_ size: CGFloat, medium: Bool = true) -> Font {
        .custom(medium ? "IBMPlexMono-Medium" : "IBMPlexMono-Regular", fixedSize: size)
    }
}

// MARK: - Knapper (.btn)

/// `.btn` med variantene fra components.css. Fargeregelen (eierens valg 30.11.2026): `.play` (gull) bare for avspilling,
/// `.primary` (hvit med svart tekst) for alle andre hovedhandlinger, ellers standard (grå flate med tynn ramme).
struct WebButtonStyle: ButtonStyle {
    enum Kind { case standard, play, primary, ghost, danger }
    var kind: Kind = .standard
    var height: CGFloat = 38
    var pill = false
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        WebButtonBody(configuration: configuration, kind: kind, height: height, pill: pill, isOn: isOn)
    }
}

private struct WebButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let kind: WebButtonStyle.Kind
    let height: CGFloat
    let pill: Bool
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: pill ? height / 2 : WebUI.rMD, style: .continuous)
        configuration.label
            .font(.web(WebUI.fsControl, .semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .frame(height: height)
            .background(shape.fill(background))
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
            .onHover { hovering = $0 && isEnabled }
    }

    private var foreground: Color {
        switch kind {
        case .play: WebUI.accentContrast
        case .primary: Color(macHex: 0x0B0B0C)
        case .ghost: hovering ? WebUI.text : WebUI.text2
        case .danger: WebUI.danger
        case .standard: isOn ? WebUI.accent : WebUI.text
        }
    }

    private var background: Color {
        switch kind {
        case .play: hovering ? WebUI.accentLight : WebUI.accent
        case .primary: hovering ? .white : WebUI.text
        case .ghost: hovering ? WebUI.fill : .clear
        case .danger: WebUI.danger.opacity(hovering ? 0.2 : 0.12)
        case .standard: hovering ? WebUI.fillHover : WebUI.fill
        }
    }

    private var border: Color {
        switch kind {
        case .play, .primary, .ghost: .clear
        case .danger: WebUI.danger.opacity(0.3)
        case .standard: isOn ? WebUI.accent.opacity(0.4) : (hovering ? WebUI.lineStrong : WebUI.line)
        }
    }
}

extension ButtonStyle where Self == WebButtonStyle {
    static var web: WebButtonStyle { WebButtonStyle() }
    static var webPlay: WebButtonStyle { WebButtonStyle(kind: .play) }
    static var webPrimary: WebButtonStyle { WebButtonStyle(kind: .primary) }
    static var webGhost: WebButtonStyle { WebButtonStyle(kind: .ghost) }
}

/// Rund ikonknapp (`.dbtn`, `.phead__icon`, `.shelf__arrow`, `.topbar__icon`): gjennomsiktig, lys flate ved hover.
/// På macOS 26 er den flytende varianten (`glass: true`) Liquid Glass.
struct WebIconButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 40
    var iconSize: CGFloat = 18
    var isOn = false
    var tint: Color? = nil
    var glass = false
    var weight: Font.Weight = .regular
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background {
                    if !glass {
                        Circle().fill(hovering ? WebUI.fillHover : .clear)
                    }
                }
                .modifier(OptionalGlass(on: glass, shape: Circle()))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 && isEnabled }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }

    private var foreground: Color {
        if !isEnabled { return WebUI.text3 }
        if let tint { return tint }
        if isOn { return WebUI.accent }
        return hovering ? .white : Color.white.opacity(0.82)
    }
}

/// Liquid Glass når `on` (interaktivt glass på macOS 26, materiale ellers).
struct OptionalGlass<S: Shape>: ViewModifier {
    let on: Bool
    let shape: S
    var kind: SkjoldGlassKind = .clear

    func body(content: Content) -> some View {
        if on {
            content.skjoldGlass(kind, in: shape, interactive: true)
        } else {
            content
        }
    }
}

// MARK: - Merker

/// `.qbadge`: kvalitetsmerket på kortene (4K, HDR, ATMOS) i mono-versaler. `unmatched` = «UTEN TREFF» i rødt.
struct WebQualityBadge: View {
    let text: String
    var unmatched = false
    var inline = false

    var body: some View {
        Text(text.uppercased())
            .font(.webMono(inline ? WebUI.fsCaption : WebUI.fsLabel))
            .tracking(inline ? 0.6 : 0.55)
            .lineLimit(1)
            .foregroundStyle(unmatched ? Color(macHex: 0xFF7A70) : .white)
            .padding(.horizontal, inline ? 11 : 7)
            .frame(height: inline ? 30 : 19)
            .background(Capsule().fill(background))
            .overlay(Capsule().strokeBorder(unmatched ? WebUI.danger.opacity(0.85) : WebUI.lineStrong, lineWidth: 1))
    }

    private var background: Color {
        if unmatched { return Color(.sRGB, red: 30 / 255, green: 8 / 255, blue: 8 / 255, opacity: 0.78) }
        return inline ? Color.white.opacity(0.08) : Color(.sRGB, red: 10 / 255, green: 10 / 255, blue: 12 / 255, opacity: 0.72)
    }
}

/// `.pill`: mono-versaler i en kapsel (PERSONLIG, SERVER).
struct WebPill: View {
    let text: String
    var tone: Color = .white

    var body: some View {
        Text(text.uppercased())
            .font(.webMono(WebUI.fsLabel))
            .tracking(0.8)
            .foregroundStyle(tone)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().strokeBorder(WebUI.lineStrong, lineWidth: 1))
    }
}

/// `.chip`: filter (valgt = lys flate med mørk tekst).
struct WebChip: View {
    let title: String
    var count: Int? = nil
    let isActive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if let count {
                    Text("\(count)")
                        .font(.webMono(WebUI.fsLabel, medium: false))
                        .opacity(0.6)
                }
            }
            .font(.web(WebUI.fsSmall, .medium))
            .foregroundStyle(isActive ? Color(macHex: 0x111111) : WebUI.text)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(isActive ? WebUI.text : (hovering ? WebUI.fillHover : WebUI.fill)))
            .overlay(Capsule().strokeBorder(isActive ? .clear : WebUI.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
    }
}

/// Plakatstørrelsen (`.size-slider`), delt av alle sidene som i nettleseren.
struct WebSizeSlider: View {
    @AppStorage("skjold.posterSize") private var size: Double = WebUI.posterDefault

    var body: some View {
        // Uten `step:`: på macOS 26 tegner en Slider med trinn en prikkete rad med merker under sporet (eieren
        // 9.12.2026). Verdien rundes til nærmeste 2 pt i stedet, som før.
        Slider(value: Binding(
            get: { size },
            set: { size = ($0 / 2).rounded() * 2 }
        ), in: WebUI.posterMin...WebUI.posterMax)
            .controlSize(.small)
            .tint(.white)
            .frame(width: 104)
            .padding(.horizontal, 8)
            .help("Plakatstørrelse")
            .accessibilityLabel("Plakatstørrelse")
    }
}

// MARK: - Tilstander (Feedback.tsx)

struct WebEmptyState<Action: View>: View {
    let systemImage: String
    let title: String
    var message: String? = nil
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 24))
                .foregroundStyle(WebUI.text2)
                .frame(width: 64, height: 64)
                .background(Circle().fill(WebUI.fillHover))
            Text(title)
                .font(.web(WebUI.fsSubtitle, .bold))
                .foregroundStyle(WebUI.text)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.web(WebUI.fsBody))
                    .foregroundStyle(WebUI.text2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            action
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

extension WebEmptyState where Action == EmptyView {
    init(systemImage: String, title: String, message: String? = nil) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

struct WebLoader: View {
    var body: some View {
        ProgressView()
            .controlSize(.regular)
            .tint(WebUI.text2)
            .frame(maxWidth: .infinity, minHeight: 240)
    }
}

struct WebErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        WebEmptyState(systemImage: "exclamationmark.triangle", title: "Noe gikk galt", message: message) {
            Button("Prøv igjen", action: retry)
                .buttonStyle(.web)
        }
    }
}

// MARK: - Hjelpere

extension View {
    /// Peker over: kaller `action` med true/false.
    func webHover(_ hovering: Binding<Bool>) -> some View {
        onHover { hovering.wrappedValue = $0 }
    }

    /// Flytende flater (menyer, lister, søkelisten): `--surface-pop` + `--line-strong` + `--shadow-pop`.
    /// På macOS 26 med Liquid Glass over flaten.
    func webPopSurface(cornerRadius: CGFloat = WebUI.rLG) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(shape.fill(WebUI.surfacePop))
            .skjoldGlass(.regular, in: shape)
            .overlay(shape.strokeBorder(WebUI.lineStrong, lineWidth: 1))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.55), radius: 24, y: 18)
    }
}

/// Initialer til plassholderen for personer uten bilde («Erik Poppe» → «EP»).
func webInitials(_ name: String) -> String {
    let parts = name.split(separator: " ").filter { !$0.isEmpty }
    let letters = [parts.first, parts.count > 1 ? parts.last : nil].compactMap { $0?.first }.map { String($0).uppercased() }
    return letters.joined()
}

/// En dempet farge per navn (plassholdere uten bilde), som `Img` i webklienten.
func webPlaceholderColor(_ seed: String) -> Color {
    var hash: UInt32 = 5381
    for byte in seed.utf8 { hash = (hash &* 33) &+ UInt32(byte) }
    let hue = Double(hash % 360) / 360
    return Color(hue: hue, saturation: 0.35, brightness: 0.32)
}
#endif
