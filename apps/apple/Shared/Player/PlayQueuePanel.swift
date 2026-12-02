#if !os(tvOS)
import SwiftUI

// «Spillekø»: en vannrett rad med episodekort (16:9) som starter på episoden som spilles og fortsetter gjennom resten av
// sesongen og inn i neste. Trykk på et kort spiller den episoden (samme vei som «Neste episode»).
// iPhone / iPad: sveip opp i spilleren eller trykk «Spillekø»; sveip ned, trykk utenfor eller pila skjuler den.
// Mac: knappen «Spillekø» i verktøylinja (eller Q). Bare for episoder – køen er tom for filmer.

struct PlayQueuePanel: View {
    let controller: PlayerController
    /// Bredden på hvert kort (bildet er 16:9).
    var cardWidth: CGFloat
    /// Luft til venstre og høyre, lik resten av spilleren.
    var gutter: CGFloat
    /// iPhone / iPad (som Plex, eierens ønske 1.12.2026): bare «Spillekø» i systemskrift over raden, ingen teller
    /// eller lukkeknapp, kort med små hjørner og spill-symbol bare på den neste. Spilleren legger svart bak.
    var plexStyle = false
    let onSelect: (ItemSummary) -> Void
    let onClose: () -> Void

    var body: some View {
        if plexStyle { plexBody } else { standardBody }
    }

    /// Plex på iPad (målt i eierens skjermbilde, 1,653 px per pt): «Spillekø» 20 pt fet hvit 24 fra kanten, 12 ned til
    /// kortene (157 × 88, 16 mellom, hjørner 5), tittel 15 og grå «S3 • E1 • Serie» 13 under, 48 fra bunnen.
    private var plexBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spillekø")
                .font(.system(size: 20, weight: .bold))
                .padding(.horizontal, gutter)
                .accessibilityAddTraits(.isHeader)
            row(spacing: 16, plex: true)
        }
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spillekø")
    }

    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("Spillekø")
                    .font(.sora(20, .semibold, relativeTo: .title3))
                    .accessibilityAddTraits(.isHeader)
                Text(countText)
                    .font(.plexMono(12))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 12)
                // Uten farge (tint) er symbolet primærfargen – hvit, siden spilleren alltid er mørk.
                GlassIconButton(systemImage: "chevron.down", label: "Skjul spillekø", size: 36, kind: .clear, action: onClose)
            }
            .padding(.horizontal, gutter)

            row(spacing: 14, plex: false)
        }
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background {
            // Mørk overgang bak panelet så kortene er lesbare på lys video.
            LinearGradient(stops: [
                .init(color: .black.opacity(0), location: 0),
                .init(color: .black.opacity(0.72), location: 0.28),
                .init(color: Brand.background.opacity(0.96), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .padding(.top, -70)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spillekø")
    }

    /// Raden med kort. En vannrett ScrollView tar all høyden den får; uten fixedSize fylte køen hele skjermen, så
    /// overskriften havnet oppå tittelen øverst i spilleren (eierens skjermbilde 1.12.2026).
    private func row(spacing: CGFloat, plex: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    ForEach(Array(controller.queue.enumerated()), id: \.element.id) { index, item in
                        let isCurrent = item.id == controller.itemId
                        PlayQueueCard(controller: controller, item: item, isCurrent: isCurrent,
                                      isNext: !isCurrent && index == 1 && controller.queue.first?.id == controller.itemId,
                                      width: cardWidth, plex: plex) {
                            onSelect(item)
                        }
                        .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .fixedSize(horizontal: false, vertical: true)
            .contentMargins(.horizontal, gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            // Ny episode i gang: køen starter på den igjen – rull tilbake til starten.
            .onChange(of: controller.queue.first?.id) { _, id in
                guard let id else { return }
                withAnimation(Motion.standard) { proxy.scrollTo(id, anchor: .leading) }
            }
        }
    }

    private var countText: String {
        let count = controller.queue.count
        return count == 1 ? "1 episode" : "\(count) episoder"
    }
}

/// Ett episodekort: stillbilde 16:9 med avrundede hjørner, spill-symbol på den som spilles (gull) og den neste (hvit),
/// fremdriftslinje på påbegynte episoder, tittel og «S3 • E1 • Serie» under.
private struct PlayQueueCard: View {
    @Environment(AppModel.self) private var model
    let controller: PlayerController
    let item: ItemSummary
    let isCurrent: Bool
    let isNext: Bool
    let width: CGFloat
    var plex = false
    let action: () -> Void

    private var radius: CGFloat { plex ? 5 : 11 }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: plex ? 4 : 7) {
                ArtworkView(url: model.api.imageURL(item.thumbUrl ?? item.backdropUrl ?? item.posterUrl, width: ImageWidth.thumb),
                            aspectRatio: 16 / 9, cornerRadius: radius, placeholderSymbol: "tv")
                    .overlay { if plex ? isNext : (isCurrent || isNext) { playGlyph } }
                    .overlay(alignment: .topLeading) { if isCurrent && !plex { nowPlayingTag } }
                    .overlay(alignment: .topTrailing) { if item.userData.played && !isCurrent { playedMark } }
                    .overlay(alignment: .bottom) { progressBar }
                    .overlay {
                        if isCurrent && !plex {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(Brand.goldLight.opacity(0.85), lineWidth: 2)
                        }
                    }
                Text(item.episodeListTitle)
                    .font(plex ? .system(size: 15) : .sora(15, .semibold, relativeTo: .subheadline))
                    .lineLimit(1)
                    .padding(.top, plex ? 6 : 0)
                Text(subtitle)
                    .font(plex ? .system(size: 13, weight: .medium) : .sora(13, relativeTo: .footnote))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.episodeListTitle, subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(isCurrent ? "Spilles nå" : (item.userData.played ? "Sett" : ""))
        .accessibilityHint(isCurrent ? "Lukker spillekøen" : "Spiller av episoden")
    }

    /// «S3 • E1 • Serienavn»
    private var subtitle: String {
        [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }, item.showTitle]
            .compactMap { $0 }
            .joined(separator: " • ")
    }

    private var playGlyph: some View {
        Image(systemName: "play.fill")
            .font(.system(size: plex ? 22 : 17, weight: .bold))
            .foregroundStyle(isCurrent ? Brand.goldLight : .white)
            .frame(width: plex ? 46 : 44, height: plex ? 46 : 44)
            .skjoldGlass(.clear, in: Circle(), tint: Color.black.opacity(plex ? 0.55 : 0.4))
            .shadow(color: .black.opacity(0.35), radius: 8)
    }

    private var nowPlayingTag: some View {
        Text("SPILLES NÅ")
            .font(.plexMono(10, medium: true))
            .foregroundStyle(.black)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Brand.goldLight))
            .padding(8)
    }

    private var playedMark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(Theme.played))
            .padding(8)
    }

    /// Den som spilles følger avspillingen; de andre viser hvor langt brukeren har sett.
    @ViewBuilder
    private var progressBar: some View {
        if isCurrent {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let duration = controller.totalDuration
                bar(duration > 0 ? controller.currentTime / duration : 0)
            }
        } else if item.userData.progress > 0, !item.userData.played {
            bar(item.userData.progress)
        }
    }

    private func bar(_ fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28))
                Capsule().fill(Theme.accent).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 3)
        .padding(.horizontal, 9)
        .padding(.bottom, 8)
    }
}
#endif
