import SwiftUI
import CoreImage

/// Derives a dark, saturated background colour from artwork (the detail page takes the colour of the
/// backdrop – burgundy for a red poster, petrol for a blue one).
enum ArtworkTint {
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private static var cache: [URL: Color] = [:]

    @MainActor
    static func color(for url: URL?) async -> Color? {
        guard let url else { return nil }
        if let cached = cache[url] { return cached }
        guard let image = await ImagePipeline.shared.image(for: url) else { return nil }
        #if os(macOS)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #else
        guard let cg = image.cgImage else { return nil }
        #endif
        let color = await Task.detached(priority: .utility) { average(cg) }.value
        if let color { cache[url] = color }
        return color
    }

    /// Average colour of the image, rescaled so the brightest channel is `level` (keeps the hue,
    /// gives a deep background that white text reads well on).
    nonisolated private static func average(_ cg: CGImage, level: Double = 0.30) -> Color? {
        let input = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        var r = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, b = Double(pixel[2]) / 255
        let maxC = max(r, g, b, 0.001)
        // Push saturation a little so grey-ish art still gives a hint of colour.
        let mean = (r + g + b) / 3
        r = mean + (r - mean) * 1.35
        g = mean + (g - mean) * 1.35
        b = mean + (b - mean) * 1.35
        let scale = level / maxC
        return Color(red: max(0, min(1, r * scale)), green: max(0, min(1, g * scale)), blue: max(0, min(1, b * scale)))
    }
}

// MARK: - iPad: fargefelt fra bildet (som Plex)

/// Fire hjørnefarger hentet fra et bilde (øverst til venstre, øverst til høyre, nederst til venstre, nederst til høyre),
/// allerede tonet ned til bakgrunnsfarger. Komponentene er 0–1 i sRGB.
struct CornerPalette: Hashable, Sendable {
    var topLeading: SIMD3<Double>
    var topTrailing: SIMD3<Double>
    var bottomLeading: SIMD3<Double>
    var bottomTrailing: SIMD3<Double>

    var corners: [SIMD3<Double>] { [topLeading, topTrailing, bottomLeading, bottomTrailing] }
}

/// iPad-detaljsiden (eierens ønske 1.12.2026: «som Plex»). Målt på eierens skjermbilder av Plex på samme iPad:
/// hele siden er et fast fargefelt (det ruller ikke med innholdet), satt sammen av fire hjørnefarger fra bildet.
/// Hvert hjørne lyser inn mot midten og dør ut før det når de andre hjørnene, så midten er mørkest:
///
///     farge(x, y) = Σ hjørne_k · max(0, 1 − d_k / 1,05)^1,5,   d_k = √((Δx / bredde)² + (Δy / høyde)²)
///
/// Med de fire fargene målt i hjørnene gir formelen Plex-sidene igjen med under 2,5 nivåer (av 255) i snittavvik.
/// Fargene hentes fra bildet her på enheten: bildet skaleres ned til 16 × 16, hvert hjørne er et vektet snitt av
/// pikslene rundt (nærmere hjørnet og mer fargerikt teller mer), og fargen tones (metning × 1,35, lysstyrke
/// 0,08 + 0,62 × lysstyrken, 0,15–0,62). Plex' hjørner har metning 0,65–0,83 og lysstyrke 0,17–0,63; prøvd på
/// sesongplakatene i skjermbildene gir dette de samme blå og oransje fargene som Plex viser på sesongsiden.
extension ArtworkTint {
    @MainActor private static var paletteCache: [URL: CornerPalette] = [:]
    @MainActor private static var fieldCache: [CornerPalette: CGImage] = [:]

    /// Hjørnefargene for et bilde, bufret per adresse. Regnes ut utenfor hovedtråden.
    @MainActor
    static func palette(for url: URL?) async -> CornerPalette? {
        guard let url else { return nil }
        if let cached = paletteCache[url] { return cached }
        guard let image = await ImagePipeline.shared.image(for: url) else { return nil }
        #if os(macOS)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #else
        guard let cg = image.cgImage else { return nil }
        #endif
        let palette = await Task.detached(priority: .utility) { cornerPalette(cg) }.value
        if let palette { paletteCache[url] = palette }
        return palette
    }

    /// Fargefeltet som et lite bilde (96 × 66), bufret per palett. Strekkes over hele skjermen.
    @MainActor
    static func field(for palette: CornerPalette) async -> CGImage? {
        if let cached = fieldCache[palette] { return cached }
        let image = await Task.detached(priority: .utility) { renderField(palette) }.value
        if let image { fieldCache[palette] = image }
        return image
    }

    nonisolated static func cornerPalette(_ cg: CGImage) -> CornerPalette? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        // Rad 0 i bufferen er øverst i bildet (CGContext-bufferen er lagret ovenfra og ned).
        func corner(_ cx: Double, _ cy: Double) -> SIMD3<Double> {
            var sum = SIMD3<Double>(repeating: 0)
            var total = 0.0
            for y in 0..<side {
                for x in 0..<side {
                    let i = (y * side + x) * 4
                    let c = SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2])) / 255
                    let d = ((Double(x) - cx) * (Double(x) - cx) + (Double(y) - cy) * (Double(y) - cy)).squareRoot()
                    let near = max(0, 1 - d / 13)
                    guard near > 0 else { continue }
                    let hi = max(c.x, c.y, c.z), lo = min(c.x, c.y, c.z)
                    let saturation = hi > 0 ? (hi - lo) / hi : 0
                    let weight = near * near * (0.15 + 2 * saturation * saturation)
                    sum += c * weight
                    total += weight
                }
            }
            return total > 0 ? tone(sum / total) : SIMD3(0.1, 0.1, 0.1)
        }
        let last = Double(side - 1)
        return CornerPalette(topLeading: corner(0, 0), topTrailing: corner(last, 0),
                             bottomLeading: corner(0, last), bottomTrailing: corner(last, last))
    }

    /// Dempet, mettet bakgrunnsfarge med samme kulør: metning × 1,35 (høyst 0,82), lysstyrke 0,08 + 0,62 × lysstyrken
    /// (0,15–0,62). Simulatorbildene (1.12.2026) viste at 0,22 + 0,55 ble rundt 1,5 ganger lysere enn Plex.
    nonisolated static func tone(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let hi = max(c.x, c.y, c.z), lo = min(c.x, c.y, c.z)
        guard hi > 0.001 else { return SIMD3(0.18, 0.18, 0.18) }
        let saturation = min(0.82, (hi - lo) / hi * 1.35)
        let brightness = min(0.62, max(0.15, 0.08 + 0.62 * hi))
        // Samme kulør: skaler avstanden fra den sterkeste kanalen
        let spread = hi - lo
        func channel(_ v: Double) -> Double {
            let t = spread > 0.0001 ? (hi - v) / spread : 0   // 0 = sterkeste kanal, 1 = svakeste
            return brightness * (1 - saturation * t)
        }
        return SIMD3(channel(c.x), channel(c.y), channel(c.z))
    }

    nonisolated static func renderField(_ palette: CornerPalette, width: Int = 96, height: Int = 66) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let corners: [(Double, Double, SIMD3<Double>)] = [
            (0, 0, palette.topLeading), (1, 0, palette.topTrailing),
            (0, 1, palette.bottomLeading), (1, 1, palette.bottomTrailing),
        ]
        for y in 0..<height {
            let v = Double(y) / Double(height - 1)
            for x in 0..<width {
                let u = Double(x) / Double(width - 1)
                var c = SIMD3<Double>(repeating: 0)
                for (cu, cv, color) in corners {
                    let d = ((u - cu) * (u - cu) + (v - cv) * (v - cv)).squareRoot()
                    let w = max(0, 1 - d / 1.05)
                    c += color * (w * w.squareRoot())
                }
                let i = (y * width + x) * 4
                pixels[i] = UInt8(max(0, min(255, (c.x * 255).rounded())))
                pixels[i + 1] = UInt8(max(0, min(255, (c.y * 255).rounded())))
                pixels[i + 2] = UInt8(max(0, min(255, (c.z * 255).rounded())))
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
