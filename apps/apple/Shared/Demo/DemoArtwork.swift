import Foundation
import CoreGraphics
import CoreText
import ImageIO

// Bildene i demoen tegnes i koden – ingen offisielle plakater lastes ned eller kopieres. Mørk gradient i Skjold-farger,
// en farge per tittel, tittelen i Sora og en liten «DEMO»-merkelapp. Samme kode på iPhone, iPad, Apple TV og Mac
// (CoreGraphics, CoreText og ImageIO). Ferdige bilder holdes i minnet; bildelasteren legger dem også på disk.

enum DemoArtwork {
    enum Kind: String {
        case poster, backdrop, thumb, logo, person
    }

    struct Spec {
        var kind: Kind
        /// Stor tekst (tittel, eller initialer for personer).
        var title: String
        /// Liten linje over tittelen («2010 · ANIMASJON», «SESONG 1», «S1 · E2»).
        var caption: String?
        /// Fargen til tittelen (indeks i `palettes`).
        var hue: Int
    }

    private static let cache = NSCache<NSString, NSData>()

    /// JPEG (logo: PNG med gjennomsiktig bakgrunn).
    static func data(for spec: Spec, key: String) -> Data? {
        if let hit = cache.object(forKey: key as NSString) { return hit as Data }
        guard let data = render(spec) else { return nil }
        cache.setObject(data as NSData, forKey: key as NSString)
        return data
    }

    // MARK: Farger

    private struct RGB {
        let r: CGFloat, g: CGFloat, b: CGFloat
        func color(_ alpha: CGFloat = 1, scale: CGFloat = 1) -> CGColor {
            CGColor(red: min(1, r * scale), green: min(1, g * scale), blue: min(1, b * scale), alpha: alpha)
        }
    }

    private static let palettes: [RGB] = [
        RGB(r: 0.12, g: 0.47, b: 0.52), // blågrønn
        RGB(r: 0.33, g: 0.56, b: 0.20), // gressgrønn
        RGB(r: 0.62, g: 0.16, b: 0.20), // dyp rød
        RGB(r: 0.20, g: 0.34, b: 0.58), // stålblå
        RGB(r: 0.44, g: 0.27, b: 0.62), // fiolett
        RGB(r: 0.78, g: 0.42, b: 0.10), // oransje
        RGB(r: 0.62, g: 0.30, b: 0.48), // lyng
        RGB(r: 0.85, g: 0.64, b: 0.25), // Skjold-gull
        RGB(r: 0.27, g: 0.28, b: 0.68), // indigo
    ]

    private static let background = RGB(r: 0x0B / 255, g: 0x0B / 255, b: 0x0C / 255)
    private static let gold = RGB(r: 0xF0 / 255, g: 0xC4 / 255, b: 0x6A / 255)

    private static func palette(_ index: Int) -> RGB {
        palettes[abs(index) % palettes.count]
    }

    // MARK: Tegning

    private static func render(_ spec: Spec) -> Data? {
        if spec.kind == .logo { return renderLogo(spec) }
        let size: CGSize
        switch spec.kind {
        case .poster: size = CGSize(width: 600, height: 900)
        case .person: size = CGSize(width: 400, height: 600)
        case .backdrop: size = CGSize(width: 1920, height: 1080)
        case .thumb, .logo: size = CGSize(width: 960, height: 540)
        }
        guard let ctx = makeContext(size) else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        drawBackground(ctx, rect, hue: spec.hue, seed: spec.title)
        switch spec.kind {
        case .poster:
            drawTitleBlock(ctx, rect, title: spec.title, caption: spec.caption, fontSize: 70, maxLines: 4, margin: 44)
            drawDemoBadge(ctx, rect, scale: 1, margin: 30)
        case .thumb:
            drawTitleBlock(ctx, rect, title: spec.title, caption: spec.caption, fontSize: 64, maxLines: 2, margin: 48)
            drawDemoBadge(ctx, rect, scale: 1.2, margin: 34)
        case .backdrop:
            // Bakgrunnen står bak logoen på forsiden og detaljsiden – derfor uten tittel.
            drawDemoBadge(ctx, rect, scale: 1.6, margin: 56)
        case .person:
            drawInitials(ctx, rect, spec.title)
            drawDemoBadge(ctx, rect, scale: 0.8, margin: 22)
        case .logo:
            break
        }
        guard let image = ctx.makeImage() else { return nil }
        return encode(image, png: false)
    }

    private static func makeContext(_ size: CGSize) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.textMatrix = .identity
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high
        return ctx
    }

    /// Mørk flate med tittelens farge øverst, myke lys og ringer, og mørkere bunn der teksten står.
    private static func drawBackground(_ ctx: CGContext, _ rect: CGRect, hue: Int, seed: String) {
        let tint = palette(hue)
        let w = rect.width, h = rect.height
        ctx.setFillColor(background.color())
        ctx.fill(rect)

        if let space = CGColorSpace(name: CGColorSpace.sRGB) {
            // Lineær: farge øverst → nesten svart nederst (CoreGraphics har y oppover).
            let colors = [tint.color(1, scale: 0.55), background.color()] as CFArray
            let locations: [CGFloat] = [0, 1]
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w * 0.2, y: 0), options: [])
            }
            // Lys i tittelens farge oppe til høyre og et svakt gyllent lys oppe til venstre.
            let glow = [tint.color(0.75, scale: 1.15), tint.color(0)] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: glow, locations: locations) {
                ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: w * 0.82, y: h * 0.86), startRadius: 0,
                                       endCenter: CGPoint(x: w * 0.82, y: h * 0.86), endRadius: max(w, h) * 0.62, options: [])
            }
            let warm = [gold.color(0.22), gold.color(0)] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: warm, locations: locations) {
                ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: w * 0.08, y: h * 0.98), startRadius: 0,
                                       endCenter: CGPoint(x: w * 0.08, y: h * 0.98), endRadius: max(w, h) * 0.45, options: [])
            }
        }

        // Ringer – plassering og størrelse fra tittelen, så hver tittel får sitt eget motiv.
        var hash: UInt64 = 1469598103934665603
        for byte in seed.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        let unit = min(w, h)
        for index in 0..<4 {
            let a = CGFloat((hash >> (UInt64(index) * 11)) & 0x3FF) / 1023
            let b = CGFloat((hash >> (UInt64(index) * 11 + 5)) & 0x3FF) / 1023
            let center = CGPoint(x: w * (0.25 + 0.7 * a), y: h * (0.45 + 0.5 * b))
            let radius = unit * (0.22 + 0.16 * CGFloat(index))
            ctx.setStrokeColor(index == 1 ? gold.color(0.16) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
            ctx.setLineWidth(max(1.5, unit * 0.006))
            ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }

        // Fem stolper (Skjold-merket), svakt, midterste i gull.
        let barWidth = unit * 0.035
        let gap = barWidth * 0.8
        let heights: [CGFloat] = [0.10, 0.16, 0.22, 0.16, 0.10]
        let startX = w - unit * 0.08 - CGFloat(heights.count) * (barWidth + gap)
        for (index, fraction) in heights.enumerated() {
            let barHeight = unit * fraction
            let bar = CGRect(x: startX + CGFloat(index) * (barWidth + gap), y: h * 0.52 - barHeight / 2,
                             width: barWidth, height: barHeight)
            let path = CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(index == 2 ? gold.color(0.35) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
            ctx.fillPath()
        }

        // Mørkere nederst, så teksten alltid kan leses.
        if let space = CGColorSpace(name: CGColorSpace.sRGB) {
            let shade = [CGColor(red: 0, green: 0, blue: 0, alpha: 0.85), CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray
            let locations: [CGFloat] = [0, 1]
            if let gradient = CGGradient(colorsSpace: space, colors: shade, locations: locations) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: h * 0.55), options: [])
            }
        }
    }

    /// Tittel i Sora SemiBold nederst til venstre, med en liten linje i IBM Plex Mono over.
    private static func drawTitleBlock(_ ctx: CGContext, _ rect: CGRect, title: String, caption: String?,
                                       fontSize: CGFloat, maxLines: Int, margin: CGFloat) {
        let maxWidth = rect.width - margin * 2
        let (lines, size) = fit(title, fontName: "Sora-SemiBold", size: fontSize, maxWidth: maxWidth, maxLines: maxLines)
        let font = makeFont("Sora-SemiBold", size)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        var y = margin
        let lineHeight = size * 1.08
        for text in lines.reversed() {
            let line = makeLine(text, font: font, color: white)
            ctx.textPosition = CGPoint(x: margin, y: y + size * 0.22)
            CTLineDraw(line, ctx)
            y += lineHeight
        }
        if let caption, !caption.isEmpty {
            let captionSize = max(16, fontSize * 0.3)
            let line = makeLine(caption.uppercased(), font: makeFont("IBMPlexMono-Medium", captionSize),
                                color: gold.color(0.95), kern: captionSize * 0.12)
            ctx.textPosition = CGPoint(x: margin, y: y + captionSize * 0.45)
            CTLineDraw(line, ctx)
        }
    }

    private static func drawInitials(_ ctx: CGContext, _ rect: CGRect, _ name: String) {
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0) }.joined()
        let size = rect.width * 0.36
        let line = makeLine(initials, font: makeFont("Sora-SemiBold", size), color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
        let (width, ascent, descent) = metrics(line)
        ctx.textPosition = CGPoint(x: rect.midX - width / 2, y: rect.midY - (ascent - descent) / 2)
        CTLineDraw(line, ctx)
    }

    /// «DEMO» i en gyllen kapsel øverst til høyre.
    private static func drawDemoBadge(_ ctx: CGContext, _ rect: CGRect, scale: CGFloat, margin: CGFloat) {
        let fontSize = 20 * scale
        let line = makeLine("DEMO", font: makeFont("IBMPlexMono-Medium", fontSize), color: gold.color(), kern: fontSize * 0.14)
        let (width, ascent, descent) = metrics(line)
        let padX = 14 * scale, padY = 8 * scale
        let badgeWidth = width + padX * 2
        let badgeHeight = ascent + descent + padY * 2
        let badge = CGRect(x: rect.maxX - margin - badgeWidth, y: rect.maxY - margin - badgeHeight,
                           width: badgeWidth, height: badgeHeight)
        let radius = min(badge.width, badge.height) / 2
        let path = CGPath(roundedRect: badge, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(gold.color(0.8))
        ctx.setLineWidth(2 * scale)
        ctx.strokePath()
        ctx.textPosition = CGPoint(x: badge.minX + padX, y: badge.minY + padY + descent)
        CTLineDraw(line, ctx)
    }

    /// Tittelen som «logo» (gjennomsiktig PNG), like stor som teksten, så den står riktig der appen viser logoer.
    private static func renderLogo(_ spec: Spec) -> Data? {
        let pad: CGFloat = 24
        let (lines, size) = fit(spec.title, fontName: "Sora-SemiBold", size: 132, maxWidth: 1300, maxLines: 2)
        let font = makeFont("Sora-SemiBold", size)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let built = lines.map { makeLine($0, font: font, color: white) }
        let widest = built.map { metrics($0).width }.max() ?? 100
        let lineHeight = size * 1.12
        let canvas = CGSize(width: ceil(widest + pad * 2), height: ceil(lineHeight * CGFloat(built.count) + pad * 2))
        guard let ctx = makeContext(canvas) else { return nil }
        ctx.clear(CGRect(origin: .zero, size: canvas))
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 12, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
        var y = pad
        for line in built.reversed() {
            ctx.textPosition = CGPoint(x: pad, y: y + size * 0.26)
            CTLineDraw(line, ctx)
            y += lineHeight
        }
        guard let image = ctx.makeImage() else { return nil }
        return encode(image, png: true)
    }

    // MARK: Tekst

    private static func makeFont(_ name: String, _ size: CGFloat) -> CTFont {
        CTFontCreateWithName(name as CFString, size, nil)
    }

    private static func makeLine(_ text: String, font: CTFont, color: CGColor, kern: CGFloat = 0) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): NSNumber(value: Double(kern)),
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        return CTLineCreateWithAttributedString(string as CFAttributedString)
    }

    private static func metrics(_ line: CTLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return (CGFloat(width), ascent, descent)
    }

    private static func width(_ text: String, _ font: CTFont) -> CGFloat {
        metrics(makeLine(text, font: font, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))).width
    }

    /// Bryter teksten i linjer og krymper skriften til den får plass.
    private static func fit(_ text: String, fontName: String, size: CGFloat, maxWidth: CGFloat,
                            maxLines: Int) -> (lines: [String], size: CGFloat) {
        var current = size
        var lines = wrap(text, font: makeFont(fontName, current), maxWidth: maxWidth)
        while current > 14 {
            let font = makeFont(fontName, current)
            lines = wrap(text, font: font, maxWidth: maxWidth)
            let fits = lines.count <= maxLines && lines.allSatisfy { width($0, font) <= maxWidth }
            if fits { break }
            current *= 0.9
        }
        return (lines, current)
    }

    private static func wrap(_ text: String, font: CTFont, maxWidth: CGFloat) -> [String] {
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ").map(String.init) {
            let candidate = current.isEmpty ? word : current + " " + word
            if current.isEmpty || width(candidate, font) <= maxWidth {
                current = candidate
            } else {
                lines.append(current)
                current = word
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    // MARK: Koding

    private static func encode(_ image: CGImage, png: Bool) -> Data? {
        let data = NSMutableData()
        let type = (png ? "public.png" : "public.jpeg") as CFString
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil) else { return nil }
        let options: CFDictionary? = png ? nil : ([kCGImageDestinationLossyCompressionQuality as String: 0.9] as CFDictionary)
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
