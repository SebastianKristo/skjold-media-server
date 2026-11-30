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

    private static let colors: [(Color, Color)] = [
        (Color(red: 1, green: 0.902, blue: 0.427), Color(red: 1, green: 0.714, blue: 0.153)),
        (Color(red: 1, green: 0.714, blue: 0.153), Color(red: 1, green: 0.482, blue: 0)),
        (Color(red: 1, green: 0.439, blue: 0.588), Color(red: 1, green: 0.239, blue: 0.431)),
        (Color(red: 0.780, green: 0.490, blue: 1), Color(red: 0.616, green: 0.306, blue: 0.867)),
        (Color.white, Color(red: 0.906, green: 0.863, blue: 1)),
    ]

    var body: some View {
        Canvas { context, size in
            let scale = size.height / 600
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - 150) * scale, y: (y - 222) * scale) }
            for (i, pair) in Self.colors.enumerated() {
                let x = 190 + CGFloat(i) * 62
                var path = Path()
                path.move(to: pt(x, 322))
                path.addQuadCurve(to: pt(x + 51.56, 292.69), control: pt(x, 262))
                path.addLine(to: pt(x + 368.44, 481.31))
                path.addQuadCurve(to: pt(x + 368.44, 542.69), control: pt(x + 420, 512))
                path.addLine(to: pt(x + 51.56, 731.31))
                path.addQuadCurve(to: pt(x, 702), control: pt(x, 762))
                path.closeSubpath()
                let top = pt(x, 262), bottom = pt(x, 762)
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: .black.opacity(0.4), radius: 20 * scale, x: 0, y: 20 * scale))
                    layer.fill(path, with: .linearGradient(Gradient(colors: [pair.0, pair.1]), startPoint: top, endPoint: bottom))
                }
                // gloss
                context.fill(path, with: .linearGradient(Gradient(stops: [
                    .init(color: .white.opacity(0.5), location: 0),
                    .init(color: .white.opacity(0.06), location: 0.45),
                    .init(color: .white.opacity(0), location: 1),
                ]), startPoint: top, endPoint: bottom))
            }
        }
        .frame(width: height * 720 / 600, height: height)
        .accessibilityHidden(true)
    }
}

/// The app's logo in headers (onboarding, home, Apple TV, profiles): only the «Vifte» logo, no «SKJOLD MEDIA» text
/// (decided by the owner). `showsProduct` is kept so existing call sites compile; it has no effect.
struct BrandWordmark: View {
    var height: CGFloat = 26
    var showsProduct = true

    var body: some View {
        MediaLogo(height: height * 1.35)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Skjold Media")
    }
}
