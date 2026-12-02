import SwiftUI

// «Neste episode» i spilleren på iPhone, iPad og Mac: bilde, «S1 · E4 · Tittel», «Spill av om 10» med fyll som går
// og «Lukk». Etter tre episoder på rad av seg selv: bare «Spill av neste» og «Spill av neste når du er klar».
// iPhone/iPad (som Plex): kortet kommer når rulleteksten starter, uten nedtelling – bare «Spill av» og «Lukk». Nedtellingen
// står på helsiden etter avspilling de siste ~10 sekundene (PostPlayView.swift).
// Apple TV har sitt eget kort (TVPlayerInfoCard) og systemknappene nederst til høyre.
// Små, egne View-typer: hold de generiske typene grunne (se CLAUDE.md om demangleren).

/// «S1 · 4. Tittel» (bare «S1 · Episode 4» når navnet er generisk)
enum NextEpisodeText {
    static func line(_ item: ItemSummary) -> String {
        let season = item.seasonNumber.map { ["S\($0)"] } ?? []
        let title = item.episodeNumber == nil && item.title.isEmpty ? (item.showTitle ?? "") : Format.episodeTitle(item)
        return (season + (title.isEmpty ? [] : [title])).joined(separator: " · ")
    }
}

#if !os(tvOS)
struct NextEpisodeCard: View {
    let controller: PlayerController
    /// iPhone: litt mindre kort.
    var compact = false

    var body: some View {
        if let next = controller.nextEpisode {
            NextEpisodeCardBody(
                next: next,
                imageURL: controller.model.api.imageURL(next.landscapeImagePath, width: ImageWidth.thumb),
                title: controller.nextEpisodeTitle,
                progress: controller.nextCountdownProgress,
                waits: controller.nextWaitsForUser,
                compact: compact,
                onPlay: { controller.playNextFromCard() },
                onClose: { controller.dismissNextOffer() }
            )
        }
    }
}

private struct NextEpisodeCardBody: View {
    let next: ItemSummary
    let imageURL: URL?
    let title: String
    let progress: Double?
    let waits: Bool
    let compact: Bool
    let onPlay: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: compact ? 12 : 14) {
            RemoteImage(url: imageURL, placeholderSymbol: "play.rectangle")
                .frame(width: compact ? 108 : 150, height: compact ? 61 : 84)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text("NESTE EPISODE")
                    .font(.plexMono(11, medium: true))
                    .tracking(1.2)
                    .foregroundStyle(Brand.goldLight)
                Text(NextEpisodeText.line(next))
                    .font(.system(size: compact ? 15 : 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if waits {
                    Text("Spill av neste når du er klar")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                }
                HStack(spacing: 8) {
                    NextEpisodePlayButton(title: title, progress: progress, action: onPlay)
                    NextEpisodeCloseButton(action: onClose)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(width: compact ? 340 : 440)
        .skjoldGlass(cornerRadius: 20)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Neste episode")
    }
}

/// Hvit kapsel; under nedtellingen fylles den med gull fra venstre.
private struct NextEpisodePlayButton: View {
    let title: String
    let progress: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "play.fill")
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background { NextEpisodeFill(progress: progress) }
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

private struct NextEpisodeFill: View {
    let progress: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.white
                if let progress {
                    Brand.gold.opacity(0.55)
                        .frame(width: geo.size.width * progress)
                        .animation(.linear(duration: 1), value: progress)
                }
            }
        }
    }
}

private struct NextEpisodeCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Lukk")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.08), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}
#endif
