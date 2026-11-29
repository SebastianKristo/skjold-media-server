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
