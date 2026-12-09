import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Colours (DESIGN.md tokens)

enum Theme {
    // Skjold-merkevaren (brand/README.md): gull og nesten svart bakgrunn.
    static let accent = Color.dynamic(light: 0xB8852A, dark: 0xF0C46A)
    #if os(macOS)
    // Mac (like the web, owner's choice 30.11.2026): lighter charcoal canvas
    static let background = Color.dynamic(light: 0xF2F2EE, dark: 0x1F1F1F)
    #elseif os(iOS)
    // iPhone/iPad (owner's choice 30.11.2026): charcoal; the screens use `PhoneCanvas` for the soft gradient
    static let background = Color.dynamic(light: 0xF2F2EE, dark: 0x111111)
    #else
    static let background = Color.dynamic(light: 0xF2F2EE, dark: 0x0B0B0C)
    #endif
    static let label = Color.dynamic(light: 0x1D1D1F, dark: 0xFFFFFF)
    static let secondaryLabel = Color.dynamic(light: 0x3C3C43, dark: 0xEBEBF5, lightAlpha: 0.62, darkAlpha: 0.62)
    static let separator = Color.dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.10)
    static let played = Color.dynamic(light: 0x28A745, dark: 0x32D74B)
    static let placeholder = Color.gray.opacity(0.22)

    static let cardRadius: CGFloat = 12
    static let sheetRadius: CGFloat = 20
}

extension Color {
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        #if os(macOS)
        let color = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return platformColor(isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        }
        return Color(nsColor: color)
        #else
        let color = UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            return platformColor(isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        }
        return Color(uiColor: color)
        #endif
    }
}

#if os(macOS)
private func platformColor(_ hex: UInt32, alpha: CGFloat) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
#else
private func platformColor(_ hex: UInt32, alpha: CGFloat) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
#endif

// MARK: - Layout metrics

/// Platform / size-class dependent sizes. Injected at the root through the environment.
struct LayoutMetrics: Sendable {
    var gutter: CGFloat
    var posterWidth: CGFloat
    var thumbWidth: CGFloat
    var heroHeight: CGFloat
    var cardSpacing: CGFloat
    var shelfSpacing: CGFloat
    var castSize: CGFloat
    var episodeThumbWidth: CGFloat

    static let phone = LayoutMetrics(gutter: 16, posterWidth: 118, thumbWidth: 250, heroHeight: 540,
                                     cardSpacing: 12, shelfSpacing: 28, castSize: 76, episodeThumbWidth: 150)
    static let tablet = LayoutMetrics(gutter: 40, posterWidth: 150, thumbWidth: 300, heroHeight: 620,
                                      cardSpacing: 22, shelfSpacing: 32, castSize: 140, episodeThumbWidth: 200)
    static let desktop = LayoutMetrics(gutter: 40, posterWidth: 160, thumbWidth: 300, heroHeight: 560,
                                       cardSpacing: 22, shelfSpacing: 32, castSize: 130, episodeThumbWidth: 200)
    static let tv = LayoutMetrics(gutter: 80, posterWidth: 240, thumbWidth: 440, heroHeight: 860,
                                  cardSpacing: 40, shelfSpacing: 48, castSize: 160, episodeThumbWidth: 400)

    static var platformDefault: LayoutMetrics {
        #if os(tvOS)
        .tv
        #elseif os(macOS)
        .desktop
        #else
        .phone
        #endif
    }
}

private struct LayoutMetricsKey: EnvironmentKey {
    static let defaultValue: LayoutMetrics = .platformDefault
}

extension EnvironmentValues {
    var layout: LayoutMetrics {
        get { self[LayoutMetricsKey.self] }
        set { self[LayoutMetricsKey.self] = newValue }
    }
}

// MARK: - Liquid Glass
//
// Build with Xcode 26 to get Liquid Glass. On iOS / iPadOS / tvOS 26 the system chrome
// (tab bar, sidebar, toolbars, sheets, menus, search) becomes glass automatically; the helpers below
// add glass to Skjold's own controls and fall back to system materials on older OS versions.
//
// Mac (eierens beslutning 9.12.2026): ingen Liquid Glass. Mac-appen følger webklienten, så hjelperne gir webens
// flater der: fyll + 1 px kant (`--surface-pop`/`--line-strong`, eller `.btn--glass`-fyllet over bilder), uten
// materiale og uskarphet. Det fanger også de delte visningene (spilleren, varsler, innlogging) på Mac.

/// Which Liquid Glass variant to use. `.clear` is more transparent – for controls over artwork/video.
enum SkjoldGlassKind {
    case regular, clear
}

#if compiler(>=6.2)
@available(iOS 26, macOS 26, tvOS 26, *)
private func makeGlass(_ kind: SkjoldGlassKind, tint: Color?, interactive: Bool) -> Glass {
    var glass: Glass = kind == .clear ? .clear : .regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

extension View {
    /// Liquid Glass on iOS/macOS/tvOS 26, system material elsewhere.
    /// - Parameters:
    ///   - tint: colours the glass (e.g. the accent for a selected chip).
    ///   - interactive: glass reacts to touch/pointer (scale, shimmer) – use for tappable controls.
    @ViewBuilder
    func skjoldGlass<S: Shape>(_ kind: SkjoldGlassKind = .regular, in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if os(macOS)
        self.macWebSurface(kind, in: shape, tint: tint)
        #elseif compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            self.glassEffect(makeGlass(kind, tint: tint, interactive: interactive), in: shape)
        } else {
            self.legacyGlass(in: shape, tint: tint)
        }
        #else
        self.legacyGlass(in: shape, tint: tint)
        #endif
    }

    /// Rounded-rect glass using the card radius.
    func skjoldGlass(_ kind: SkjoldGlassKind = .regular, cornerRadius: CGFloat = Theme.cardRadius, tint: Color? = nil, interactive: Bool = false) -> some View {
        skjoldGlass(kind, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), tint: tint, interactive: interactive)
    }

    #if os(macOS)
    /// Mac: webens flate i stedet for glass. `.regular` = `--surface-pop` med `--line-strong` (menyer, kort, paneler);
    /// `.clear` = `.btn--glass`/`.icon-btn--glass` over bilder og video (rgba(20, 20, 22, 0.45) med lys kant), uten blur.
    /// En `tint` legges oppå fyllet (aksent for valgt, mørkere over video).
    private func macWebSurface<S: Shape>(_ kind: SkjoldGlassKind, in shape: S, tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    shape.fill(kind == .clear ? Color(.sRGB, red: 20 / 255, green: 20 / 255, blue: 22 / 255, opacity: 0.45) : WebUI.surfacePop)
                    if let tint { shape.fill(tint) }
                }
            }
            .overlay {
                shape.stroke(kind == .clear ? Color.white.opacity(0.22) : WebUI.lineStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
    #endif

    private func legacyGlass<S: Shape>(in shape: S, tint: Color?) -> some View {
        self.background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                if let tint { shape.fill(tint.opacity(0.85)) }
                shape.stroke(Color.white.opacity(0.12), lineWidth: 0.5)
            }
        }
    }

    /// Lets glass shapes inside a `GlassGroup` morph into each other when they appear/disappear.
    @ViewBuilder
    func skjoldGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        #if os(macOS)
        self
        #elseif compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Artwork that should continue (mirrored + blurred) underneath the glass sidebar and toolbars
    /// on iPad / Mac / Apple TV – the signature Liquid Glass "edge-to-edge" look.
    @ViewBuilder
    func skjoldBackgroundExtension() -> some View {
        #if os(macOS)
        self
        #elseif compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Soft fade of content under the floating glass navigation bar / toolbar.
    @ViewBuilder
    func skjoldSoftScrollEdge() -> some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26, macOS 26, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Lists/forms inside glass sheets and popovers: hide the opaque list background on 26.
    @ViewBuilder
    func skjoldGlassListBackground() -> some View {
        #if os(tvOS)
        self
        #else
        if #available(iOS 26, macOS 26, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
        #endif
    }

    /// Prominent (accent) button – glass prominent on 26, bordered prominent elsewhere.
    @ViewBuilder
    func skjoldPrimaryButton() -> some View {
        #if os(macOS)
        // Mac som web: `.btn--primary` (hvit med mørk tekst)
        self.buttonStyle(WebButtonStyle(kind: .primary))
        #elseif compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            self.buttonStyle(.glassProminent).tint(Theme.accent)
        } else {
            self.buttonStyle(.borderedProminent).tint(Theme.accent)
        }
        #else
        self.buttonStyle(.borderedProminent).tint(Theme.accent)
        #endif
    }

    /// Secondary button – glass on 26, bordered elsewhere.
    @ViewBuilder
    func skjoldSecondaryButton() -> some View {
        #if os(macOS)
        // Mac som web: `.btn` (grå flate med tynn kant)
        self.buttonStyle(WebButtonStyle())
        #elseif compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        self.buttonStyle(.bordered)
        #endif
    }

    /// `.card` on tvOS (focus lift + parallax), plain elsewhere.
    @ViewBuilder
    func skjoldCardButtonStyle() -> some View {
        #if os(tvOS)
        self.buttonStyle(.card)
        #else
        self.skjoldPlainButton()
        #endif
    }

    /// `.controlSize(.large)` where available (not used on tvOS).
    @ViewBuilder
    func largeControlSize() -> some View {
        #if os(tvOS)
        self
        #else
        self.controlSize(.large)
        #endif
    }

    @ViewBuilder
    func smallControlSize() -> some View {
        #if os(tvOS)
        self
        #else
        self.controlSize(.small)
        #endif
    }

    /// Pull-to-refresh where it exists (not wired up on tvOS).
    @ViewBuilder
    func skjoldRefreshable(_ action: @escaping @Sendable () async -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        self.refreshable(action: action)
        #endif
    }

    /// Inline navigation title on iOS, no-op elsewhere.
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// Round glass icon button (detail actions, player controls). Interactive glass on 26.
struct GlassIconButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 44
    var tint: Color? = nil
    var kind: SkjoldGlassKind = .regular
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(tint == nil ? Color.primary : Color.black)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .skjoldGlass(kind, in: Circle(), tint: tint, interactive: true)
        }
        .skjoldPlainHaptikkButton()
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Groups glass elements so they blend/morph together on 26; plain container elsewhere (and always on Mac).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        content
        #elseif compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// iPad som Plex: fargene målt i eierens Plex-skjermbilder (eieren tillater Plex-fargen på uthevinger, 1.12.2026).
enum PadPlexColor {
    /// Fremdriften i plakatene, «Av» i tabellen og «Slett historikk»: (229, 160, 13).
    static let yellow = Color(red: 229 / 255, green: 160 / 255, blue: 13 / 255)
    /// Valgt fane i fanelinjen (iPad og iPhone): (236, 170, 32) midt i bokstavene.
    static let highlight = Color(red: 236 / 255, green: 170 / 255, blue: 32 / 255)
    /// iPhone: det samme gule målt i eierens skjermbilder fra telefonen (219, 163, 58) – fremdriften og «Av» i tabellen.
    static let phoneYellow = Color(red: 219 / 255, green: 163 / 255, blue: 58 / 255)
}

extension Font {
    /// iPad-overskriftene som Plex («Fortsett å se», «3 sesonger», «Sesong 1 ⌄»): systemskriften, ikke Sora. Målt i
    /// eierens skjermbilder: versalhøyde 15 og «Fortsett å se» 118,6 pt bred; Sora 20 ble 126 bred (eieren tillater
    /// systemskriften på iPad der den ligger nærmere Plex, 1.12.2026).
    static var padHeading: Font { .system(size: 20.5, weight: .bold) }
}

#if os(iOS)
/// iPhone/iPad canvas (owner's choice 30.11.2026): a soft charcoal light in the top-left corner fading to near-black
/// towards the right and the bottom. In light mode it is the plain light background.
struct PhoneCanvas: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark, PhoneMetrics.regular, let image = PadCanvas.image {
            // iPad: Plex-flaten (målt i 85/86.webp)
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.medium)
                .ignoresSafeArea()
        } else if scheme == .dark, !PhoneMetrics.regular {
            // iPhone (Plex, målt i eierens skjermbilde av Hjem): grått 47 øverst som går jevnt over i 8 nederst
            LinearGradient(stops: [
                .init(color: Color(white: 47 / 255), location: 0.07),
                .init(color: Color(white: 8 / 255), location: 0.93),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
        } else if scheme == .dark {
            ZStack {
                Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255)
                RadialGradient(
                    colors: [Color(white: 0x2E / 255), Color(white: 0x1A / 255), Color(white: 0x0A / 255).opacity(0)],
                    center: .topLeading, startRadius: 0, endRadius: 1100
                )
                LinearGradient(colors: [.clear, Color.black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
            }
            .ignoresSafeArea()
        } else {
            Theme.background.ignoresSafeArea()
        }
    }
}

/// iPad-flaten som hos Plex (målt med PIL i 85.webp og 86.webp): grå 8 med to myke lysflekker – øverst til venstre
/// (+42) og nederst til høyre (+29). grå = 8 + 42 · (1 − d₁)^1,2 + 29 · (1 − d₂)^1,2, der d er avstanden til hjørnet
/// målt i skjermbredder/-høyder. Tegnes én gang som et lite bilde og strekkes over skjermen.
enum PadCanvas {
    static let image: CGImage? = {
        let width = 96, height = 66
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let v = Double(y) / Double(height - 1)
            for x in 0..<width {
                let u = Double(x) / Double(width - 1)
                let d1 = (u * u + v * v).squareRoot()
                let d2 = ((1 - u) * (1 - u) + (1 - v) * (1 - v)).squareRoot()
                let gray = 8 + 42 * pow(max(0, 1 - d1), 1.2) + 29 * pow(max(0, 1 - d2), 1.2)
                let value = UInt8(max(0, min(255, gray.rounded())))
                let i = (y * width + x) * 4
                pixels[i] = value
                pixels[i + 1] = value
                pixels[i + 2] = value
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()
}
#endif
