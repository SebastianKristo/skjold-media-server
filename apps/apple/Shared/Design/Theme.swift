import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Colours (DESIGN.md tokens)

enum Theme {
    static let accent = Color.dynamic(light: 0xE08A00, dark: 0xFFB340)
    static let background = Color.dynamic(light: 0xF5F5F7, dark: 0x0B0B0F)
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
    static let tablet = LayoutMetrics(gutter: 24, posterWidth: 150, thumbWidth: 300, heroHeight: 620,
                                      cardSpacing: 16, shelfSpacing: 32, castSize: 90, episodeThumbWidth: 220)
    static let desktop = LayoutMetrics(gutter: 32, posterWidth: 160, thumbWidth: 300, heroHeight: 540,
                                       cardSpacing: 18, shelfSpacing: 32, castSize: 90, episodeThumbWidth: 220)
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

// MARK: - Glass / material

extension View {
    /// Liquid Glass on iOS/macOS/tvOS 26, system material elsewhere.
    @ViewBuilder
    func skjoldGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            self.glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
        #endif
    }

    /// Rounded-rect glass using the card radius.
    func skjoldGlass(cornerRadius: CGFloat = Theme.cardRadius, interactive: Bool = false) -> some View {
        skjoldGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), interactive: interactive)
    }

    /// Prominent (accent) button – glass prominent on 26, bordered prominent elsewhere.
    @ViewBuilder
    func skjoldPrimaryButton() -> some View {
        #if compiler(>=6.2)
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
        #if compiler(>=6.2)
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
        self.buttonStyle(.plain)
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

/// Groups glass elements so they blend/morph together on 26; plain container elsewhere.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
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
