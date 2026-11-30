import SwiftUI

// Felles Skjold-merkevare (brand/README.md): merket med fem stolper (midterste i gull), Sora + IBM Plex Mono,
// gull #D9A441 / #F0C46A, bakgrunn #0B0B0C. Fontene ligger i Resources/Fonts og registreres i Info.plist.

enum Brand {
    static let gold = Color(red: 0xD9 / 255, green: 0xA4 / 255, blue: 0x41 / 255)
    static let goldLight = Color(red: 0xF0 / 255, green: 0xC4 / 255, blue: 0x6A / 255)
    static let light = Color(red: 0xF2 / 255, green: 0xF2 / 255, blue: 0xEE / 255)
    static let khaki = Color(red: 0xD8 / 255, green: 0xCF / 255, blue: 0xB4 / 255)
    static let dark = Color(red: 0x15 / 255, green: 0x15 / 255, blue: 0x16 / 255)
    static let background = Color(red: 0x0B / 255, green: 0x0B / 255, blue: 0x0C / 255)
    static let card = Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x15 / 255)
    static let muted = Color(red: 0x8B / 255, green: 0x8B / 255, blue: 0x86 / 255)
}

extension Font {
    enum SoraWeight { case light, regular, semibold }

    /// Sora with Dynamic Type scaling; falls back to the system font if the font file is missing.
    static func sora(_ size: CGFloat, _ weight: SoraWeight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        #if os(macOS)
        // Mac (like the web, owner's choice 30.11.2026): the system font (SF Pro) for all text; Sora only in the logo
        switch weight {
        case .light: return .system(size: size, weight: .light)
        case .regular: return .system(size: size, weight: .regular)
        case .semibold: return .system(size: size, weight: .bold)
        }
        #else
        let name: String
        switch weight {
        case .light: name = "Sora-Light"
        case .regular: name = "Sora-Regular"
        case .semibold: name = "Sora-SemiBold"
        }
        return .custom(name, size: size, relativeTo: style)
        #endif
    }

    /// IBM Plex Mono for small labels and numbers.
    static func plexMono(_ size: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "IBMPlexMono-Medium" : "IBMPlexMono-Regular", size: size, relativeTo: .caption)
    }
}

/// The Skjold mark: five bars hanging from a common top forming a shield; the middle one is gold.
/// Geometry from brand/logo/skjold-merke-*.svg (viewBox 169 × 118). Do not recolour parts of it.
struct BrandMark: View {
    var height: CGFloat = 28
    /// `.light` on dark backgrounds, `.dark` on light ones.
    var onDark = true

    var body: some View {
        Canvas { context, size in
            let scale = size.height / 117.65
            let bars: [(x: CGFloat, h: CGFloat, gold: Bool)] = [
                (0, 58.82, false), (36.76, 88.24, false), (73.53, 117.65, true), (110.29, 88.24, false), (147.06, 58.82, false),
            ]
            for bar in bars {
                let rect = CGRect(x: bar.x * scale, y: 0, width: 22.06 * scale, height: bar.h * scale)
                let path = Path(roundedRect: rect, cornerRadius: 11.03 * scale)
                let color: Color = bar.gold ? Brand.gold : (onDark ? Brand.light : Brand.dark)
                context.fill(path, with: .color(color))
            }
        }
        .frame(width: height * 169.12 / 117.65, height: height)
        .accessibilityHidden(true)
    }
}

/// The Skjold Media logo «Vifte»: five glossy play triangles fanned out (yellow → orange → pink → purple → white).
/// Geometry from brand/appikon/ikon-1-merke.svg (viewBox 150 222 720 600). Drawn, so it stays sharp at every size.
struct MediaLogo: View {
    var height: CGFloat = 28

    /// Gradient (top, bottom) per triangle, back (yellow) to front (white).
    static let colors: [(Color, Color)] = [
        (Color(red: 1, green: 0.902, blue: 0.427), Color(red: 1, green: 0.714, blue: 0.153)),
        (Color(red: 1, green: 0.714, blue: 0.153), Color(red: 1, green: 0.482, blue: 0)),
        (Color(red: 1, green: 0.439, blue: 0.588), Color(red: 1, green: 0.239, blue: 0.431)),
        (Color(red: 0.780, green: 0.490, blue: 1), Color(red: 0.616, green: 0.306, blue: 0.867)),
        (Color.white, Color(red: 0.906, green: 0.863, blue: 1)),
    ]

    /// The white gloss over every triangle (strongest at the top).
    static let gloss = Gradient(stops: [
        .init(color: .white.opacity(0.5), location: 0),
        .init(color: .white.opacity(0.06), location: 0.45),
        .init(color: .white.opacity(0), location: 1),
    ])

    /// Logo units (viewBox 720 × 600) between two neighbouring triangles.
    static let triangleSpacing: CGFloat = 62

    /// Triangle `index` (0 = yellow at the back … 4 = white in front) in its place in the fan.
    /// `scale` = points per logo unit; `origin` = where the viewBox' top-left corner (150, 222) lands.
    static func trianglePath(index: Int, scale: CGFloat, origin: CGPoint = .zero) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + (x - 150) * scale, y: origin.y + (y - 222) * scale)
        }
        let x = 190 + CGFloat(index) * triangleSpacing
        var path = Path()
        path.move(to: pt(x, 322))
        path.addQuadCurve(to: pt(x + 51.56, 292.69), control: pt(x, 262))
        path.addLine(to: pt(x + 368.44, 481.31))
        path.addQuadCurve(to: pt(x + 368.44, 542.69), control: pt(x + 420, 512))
        path.addLine(to: pt(x + 51.56, 731.31))
        path.addQuadCurve(to: pt(x, 702), control: pt(x, 762))
        path.closeSubpath()
        return path
    }

    /// Top and bottom of triangle `index` – the gradients run vertically between them.
    static func triangleSpan(index: Int, scale: CGFloat, origin: CGPoint = .zero) -> (top: CGPoint, bottom: CGPoint) {
        let x = origin.x + (190 + CGFloat(index) * triangleSpacing - 150) * scale
        return (CGPoint(x: x, y: origin.y + 40 * scale), CGPoint(x: x, y: origin.y + 540 * scale))
    }

    var body: some View {
        Canvas { context, size in
            let scale = size.height / 600
            for (i, pair) in Self.colors.enumerated() {
                let path = Self.trianglePath(index: i, scale: scale)
                let span = Self.triangleSpan(index: i, scale: scale)
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: .black.opacity(0.4), radius: 20 * scale, x: 0, y: 20 * scale))
                    layer.fill(path, with: .linearGradient(Gradient(colors: [pair.0, pair.1]), startPoint: span.top, endPoint: span.bottom))
                }
                // gloss
                context.fill(path, with: .linearGradient(Self.gloss, startPoint: span.top, endPoint: span.bottom))
            }
        }
        .frame(width: height * 720 / 600, height: height)
        .accessibilityHidden(true)
    }
}

/// One triangle of the «Vifte» logo as a Shape, laid out in a rect with the logo's 6 : 5 proportions
/// (so five of them stacked in the same frame make the whole logo). Fill with `MediaLogoTriangle.gradient(index)`.
struct MediaLogoTriangle: Shape {
    let index: Int

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 720, rect.height / 600)
        let origin = CGPoint(x: rect.midX - 360 * scale, y: rect.midY - 300 * scale)
        return MediaLogo.trianglePath(index: index, scale: scale, origin: origin)
    }

    /// The triangle's own colours (it spans y 262…762 of the 222…822 viewBox).
    static func gradient(_ index: Int) -> LinearGradient {
        let pair = MediaLogo.colors[min(max(index, 0), MediaLogo.colors.count - 1)]
        return LinearGradient(colors: [pair.0, pair.1],
                              startPoint: UnitPoint(x: 0.5, y: 40.0 / 600), endPoint: UnitPoint(x: 0.5, y: 540.0 / 600))
    }
}

/// The app's logo in headers (onboarding, home, Apple TV, profiles): the «Vifte» logo followed by the word SKJOLD in
/// Sora SemiBold, the same written logo as the web's top bar (owner's choice 30.11.2026: a logo that can also be read,
/// without a glass bubble around it). `height` is the height of the letters; `showsProduct` has no effect.
struct BrandWordmark: View {
    var height: CGFloat = 26
    var showsProduct = true

    var body: some View {
        HStack(alignment: .center, spacing: height * 0.32) {
            MediaLogo(height: height * 1.2)
            // Sora directly (also on the Mac, where Font.sora gives the system font for ordinary text)
            Text(verbatim: "SKJOLD")
                .font(.custom("Sora-SemiBold", size: height * 1.05))
                .tracking(height * 0.05)
                .foregroundStyle(Theme.label)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Skjold Media")
    }
}
