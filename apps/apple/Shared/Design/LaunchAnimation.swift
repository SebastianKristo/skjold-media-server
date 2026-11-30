import SwiftUI

// Oppstartsanimasjonen («Vifte»), lik på alle klienter (web: web/src/components/LaunchSplash.tsx,
// Android: LaunchSplash.kt). Vises én gang per kaldstart, aldri ved navigasjon:
//  1. Nesten svart bakgrunn med en svak, pustende lilla glød bak logoen.
//  2. De fem trekantene kommer én etter én (80 ms mellom), bakerst først: hver starter stablet på den gule,
//     litt mindre (0,92) og gjennomsiktig, og glir på plass i vifta (420 ms, myk fjær). Når den lander,
//     blomstrer en glød i dens egen farge bak den og sloknes til en svak glorie.
//  3. Når den hvite lander: ett mykt, diagonalt lysstreif over hele logoen (450 ms).
//  4. Holder til 1,44 s, så vokser logoen litt (1 → 1,05) og tones ut mens appen tones inn (350 ms).
// Er appen ikke klar, puster glorien videre til den er det (maks 4 s). Redusert bevegelse: statisk logo og en rask toning.

/// Timing for the launch animation, in seconds (same values on web and Android).
enum LaunchTiming {
    static let stagger = 0.08
    static let glide = 0.42
    static let bloomDelay = 0.18
    static let bloom = 0.8
    /// Navnet SKJOLD under logoen: start og varighet
    static let nameStart = 0.56
    static let name = 0.52
    static let sweepStart = 0.74
    static let sweep = 0.45
    static let holdEnd = 1.44
    static let exit = 0.35
    static let cap = 4.0
    static let breathPeriod = 1.8
    // Reduced motion
    static let reducedFadeIn = 0.2
    static let reducedHold = 0.5
    static let reducedExit = 0.2
}

private enum LaunchSplashMemory {
    /// Once per process: a second window on the Mac does not play it again.
    nonisolated(unsafe) static var hasShown = false
}

extension View {
    /// Covers the app with the launch animation on a cold start. `isReady` = the app's first screen is known.
    func launchSplash(isReady: Bool) -> some View {
        modifier(LaunchSplashModifier(isReady: isReady))
    }
}

private struct LaunchSplashModifier: ViewModifier {
    let isReady: Bool
    @State private var showing = !LaunchSplashMemory.hasShown

    func body(content: Content) -> some View {
        content
            .overlay {
                if showing {
                    LaunchSplash(isReady: isReady) { showing = false }
                }
            }
            .onAppear { LaunchSplashMemory.hasShown = true }
    }
}

/// The «Vifte» launch animation. Calls `onFinished` once it has faded out.
struct LaunchSplash: View {
    let isReady: Bool
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var exitStart: Date?
    @State private var ready = false

    private static let background = Color(red: 0x0B / 255, green: 0x0B / 255, blue: 0x0C / 255)
    private static let glow = Color(red: 0x3A / 255, green: 0x0C / 255, blue: 0xA3 / 255)

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = max(timeline.date.timeIntervalSince(start), 0)
            let exitDuration = reduceMotion ? LaunchTiming.reducedExit : LaunchTiming.exit
            let e = exitStart.map { min(max(timeline.date.timeIntervalSince($0) / exitDuration, 0), 1) } ?? 0
            let fade = 1 - LaunchEasing.inOut(e)

            GeometryReader { geo in
                let logoHeight = Self.logoHeight(for: geo.size)
                let breath = reduceMotion ? 0 : sin(2 * .pi * t / 3.2)
                ZStack {
                    Self.background
                    RadialGradient(colors: [Self.glow.opacity(0.25 + 0.04 * breath), Self.glow.opacity(0)],
                                   center: .center, startRadius: 0,
                                   endRadius: logoHeight * (2.3 + 0.12 * breath))
                    Canvas { context, size in
                        LaunchRenderer.draw(in: context, size: size, t: t, logoHeight: logoHeight, reduceMotion: reduceMotion)
                    }
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.05 * LaunchEasing.out(e))
                    // Navnet under logoen (eierens valg 30.11.2026, som på web og Android): SKJOLD i Sora SemiBold,
                    // glir opp og tones inn når viften er på plass. Logoen står fortsatt midt i bildet.
                    let fontSize = logoHeight * 0.24
                    let n = reduceMotion ? 1 : LaunchEasing.out((t - LaunchTiming.nameStart) / LaunchTiming.name)
                    Text(verbatim: "SKJOLD")
                        .font(.custom("Sora-SemiBold", size: fontSize))
                        .tracking(fontSize * 0.22)
                        .padding(.leading, fontSize * 0.22) // tracking legger luft etter siste bokstav: hold ordet midtstilt
                        .foregroundStyle(Color(red: 0xF2 / 255, green: 0xF2 / 255, blue: 0xEE / 255))
                        .opacity(n)
                        .offset(y: logoHeight * 0.4167 + logoHeight * 0.2 + fontSize / 2 + (1 - n) * 10)
                        .scaleEffect(reduceMotion ? 1 : 1 + 0.03 * LaunchEasing.out(e))
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .opacity(fade)
        }
        .ignoresSafeArea()
        .allowsHitTesting(exitStart == nil)
        .accessibilityHidden(true)
        .onChange(of: isReady, initial: true) { _, value in ready = value }
        .task { await run() }
    }

    private func run() async {
        start = Date()
        let hold = reduceMotion ? LaunchTiming.reducedHold : LaunchTiming.holdEnd
        try? await Task.sleep(for: .seconds(hold))
        // Not ready yet: the halo keeps breathing until it is (at most `cap` seconds after start).
        while !ready && Date().timeIntervalSince(start) < LaunchTiming.cap {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if Task.isCancelled { return }
        exitStart = Date()
        try? await Task.sleep(for: .seconds(reduceMotion ? LaunchTiming.reducedExit : LaunchTiming.exit))
        onFinished()
    }

    private static func logoHeight(for size: CGSize) -> CGFloat {
        #if os(tvOS)
        return 210
        #elseif os(macOS)
        return 116
        #else
        return min(max(min(size.width, size.height) * 0.24, 88), 132)
        #endif
    }
}

enum LaunchEasing {
    static func clamp(_ p: Double) -> Double { min(max(p, 0), 1) }
    static func out(_ p: Double) -> Double { let q = 1 - clamp(p); return 1 - q * q * q }
    static func inOut(_ p: Double) -> Double {
        let p = clamp(p)
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }
    /// A soft spring: ease-out with about 3 % overshoot.
    static func spring(_ p: Double) -> Double {
        let q = clamp(p) - 1
        return 1 + 1.9 * q * q * q + 0.9 * q * q
    }
}

/// Draws one frame of the animation at time `t` (seconds since start).
private enum LaunchRenderer {
    static func draw(in context: GraphicsContext, size: CGSize, t: Double, logoHeight: CGFloat, reduceMotion: Bool) {
        let s = logoHeight / 600
        // Centre the visual centre of the fan (x 524, y 512 in logo units) in the canvas.
        let origin = CGPoint(x: size.width / 2 - (524 - 150) * s, y: size.height / 2 - (512 - 222) * s)
        let count = MediaLogo.colors.count

        var root = context
        if reduceMotion { root.opacity = LaunchEasing.out(t / LaunchTiming.reducedFadeIn) }

        // Glows below all triangles (so they only tint the edges of the fan, never the triangles themselves).
        let breath = (!reduceMotion && t > LaunchTiming.holdEnd)
            ? 1 + 0.45 * sin(2 * .pi * (t - LaunchTiming.holdEnd) / LaunchTiming.breathPeriod) : 1
        for i in 0..<count {
            let strength = (reduceMotion ? 0.22 : bloom(i, t)) * breath
            guard strength > 0.001 else { continue }
            let path = MediaLogo.trianglePath(index: i, scale: s, origin: origin)
            root.drawLayer { layer in
                layer.opacity = strength
                layer.addFilter(.blur(radius: 30 * s))
                layer.fill(path, with: .color(MediaLogo.colors[i].0))
            }
        }

        // The triangles, back to front.
        for i in 0..<count {
            let p = reduceMotion ? 1 : (t - Double(i) * LaunchTiming.stagger) / LaunchTiming.glide
            guard p > 0 else { continue }
            let eased = reduceMotion ? 1 : LaunchEasing.spring(p)
            let dx = -CGFloat(i) * MediaLogo.triangleSpacing * CGFloat(1 - eased) * s
            let scale = CGFloat(0.92 + 0.08 * eased)
            // Scale around the triangle's own centre (x + 210, 512).
            let cx = origin.x + (190 + CGFloat(i) * MediaLogo.triangleSpacing + 210 - 150) * s
            let cy = origin.y + (512 - 222) * s
            let transform = CGAffineTransform(translationX: cx + dx, y: cy)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -cx, y: -cy)
            let path = MediaLogo.trianglePath(index: i, scale: s, origin: origin).applying(transform)
            let span = MediaLogo.triangleSpan(index: i, scale: s, origin: origin)
            let top = span.top.applying(transform), bottom = span.bottom.applying(transform)
            let pair = MediaLogo.colors[i]
            root.drawLayer { layer in
                layer.opacity = reduceMotion ? 1 : LaunchEasing.out(p / 0.7)
                layer.drawLayer { shadowed in
                    shadowed.addFilter(.shadow(color: .black.opacity(0.4), radius: 20 * s, x: 0, y: 20 * s))
                    shadowed.fill(path, with: .linearGradient(Gradient(colors: [pair.0, pair.1]), startPoint: top, endPoint: bottom))
                }
                layer.fill(path, with: .linearGradient(MediaLogo.gloss, startPoint: top, endPoint: bottom))
            }
        }

        // One diagonal light sweep across the whole logo once the white triangle has landed.
        guard !reduceMotion else { return }
        let q = (t - LaunchTiming.sweepStart) / LaunchTiming.sweep
        guard q > 0, q < 1 else { return }
        var union = Path()
        for i in 0..<count { union.addPath(MediaLogo.trianglePath(index: i, scale: s, origin: origin)) }
        let left = origin.x + 20 * s, right = origin.x + 720 * s
        let band = 190 * s
        let x = left - band + CGFloat(LaunchEasing.inOut(q)) * (right - left + 2 * band)
        root.drawLayer { layer in
            layer.clip(to: union)
            layer.opacity = sin(.pi * q) * 0.9 + 0.1
            layer.translateBy(x: x, y: origin.y + 290 * s)
            layer.rotate(by: .degrees(20))
            let rect = CGRect(x: -band / 2, y: -500 * s, width: band, height: 1000 * s)
            layer.fill(Path(rect), with: .linearGradient(Gradient(stops: [
                .init(color: .white.opacity(0), location: 0),
                .init(color: .white.opacity(0.34), location: 0.5),
                .init(color: .white.opacity(0), location: 1),
            ]), startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
        }
    }

    /// Glow behind triangle `i`: blooms as it lands (peak 0.85), then settles to a faint halo (0.22).
    private static func bloom(_ i: Int, _ t: Double) -> Double {
        let u = (t - Double(i) * LaunchTiming.stagger - LaunchTiming.bloomDelay) / LaunchTiming.bloom
        if u <= 0 { return 0 }
        if u < 0.3 { return 0.85 * LaunchEasing.out(u / 0.3) }
        return 0.85 + (0.22 - 0.85) * LaunchEasing.inOut((u - 0.3) / 0.7)
    }
}
