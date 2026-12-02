import SwiftUI

/// Episodelisten som åpnes fra «Episode 8 ⌄» på en episodeside (som Plex): episodene i sesongen med bilde, ✓,
/// E-nummer, tittel, dato og omtale, sesongvalg øverst og «Gå til sesong N» / «Gå til serie» nederst.
///
/// Arket henter dataene selv og viser lasting og feil. Før lastet episodesiden sesongene først og åpnet arket
/// etterpå, og når hentingen feilet ble arket tomt (eierens feilmelding 1.12.2026).
struct EpisodePickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let showTitle: String
    let showId: String?
    let currentEpisodeId: String
    let initialSeasonId: String?
    let onSelectEpisode: (ItemSummary) -> Void
    let onGoToSeason: (String) -> Void
    let onGoToShow: () -> Void

    @State private var seasons: [ItemSummary] = []
    @State private var seasonId: String?
    @State private var episodes: [ItemSummary] = []
    @State private var loading = true
    @State private var failed = false

    /// iPhone: målene fra eierens skjermbilde av Plex-listen (iphone-04): svart ark, raden 79,5 høy med strek mellom,
    /// «✓ E1» i en mørk boks i hjørnet, tittelen 15 pt, datoen og omtalen 13 pt grått, og to knapper på 36 pt nederst.
    private var phone: Bool { EpisodePickerStyle.phone }

    var body: some View {
        VStack(spacing: 0) {
            Text(showTitle)
                .font(.system(size: phone ? 18.5 : 17, weight: phone ? .semibold : .bold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, seasons.count > 1 ? 10 : 14)
            if seasons.count > 1 { seasonChips }
            content
            footer
        }
        .foregroundStyle(.white)
        .background { if phone { Color.black.ignoresSafeArea() } }
        // iPhone (Plex): arket åpnes høyt, toppen 169 pt ned på en 874 pt høy skjerm
        .presentationDetents(phone ? [.fraction(0.8), .large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .dark)
        .task { await loadSeasons() }
    }

    // MARK: Deler

    private var seasonChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(seasons) { season in
                    let on = season.id == seasonId
                    Button {
                        guard !on else { return }
                        seasonId = season.id
                        Task { await loadEpisodes() }
                    } label: {
                        Text(Format.seasonTitle(season.title))
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
                            .overlay { if on { Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 1) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var content: some View {
        if loading && episodes.isEmpty {
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if failed && episodes.isEmpty {
            VStack(spacing: 12) {
                Text("Fikk ikke hentet episodene.").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                Button("Prøv igjen") { Task { await loadSeasons() } }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18).frame(height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if episodes.isEmpty {
            Text("Ingen episoder i denne sesongen.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: phone ? 0 : 2) {
                        ForEach(episodes) { episode in
                            EpisodePickerRow(episode: episode, current: episode.id == currentEpisodeId) {
                                dismiss()
                                if episode.id != currentEpisodeId { onSelectEpisode(episode) }
                            }
                            .id(episode.id)
                            if phone, episode.id != episodes.last?.id {
                                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5).padding(.horizontal, 2)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
                .onAppear { proxy.scrollTo(currentEpisodeId, anchor: .center) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let seasonId, let season = seasons.first(where: { $0.id == seasonId }) {
                footerButton("Gå til \(Format.seasonTitle(season.title).lowercased())") {
                    dismiss()
                    onGoToSeason(seasonId)
                }
            }
            if showId != nil {
                footerButton("Gå til serien") {
                    dismiss()
                    onGoToShow()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: phone ? 17 : 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: phone ? 155 : .infinity, minHeight: phone ? 36 : 46)
                .background(Capsule().fill(Color.white.opacity(phone ? 0.1 : 0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Data

    private func loadSeasons() async {
        loading = true
        failed = false
        if seasonId == nil { seasonId = initialSeasonId }
        if let showId {
            do {
                seasons = try await model.api.children(showId)
            } catch {
                seasons = []
            }
        }
        if seasonId == nil { seasonId = seasons.first?.id }
        await loadEpisodes()
    }

    private func loadEpisodes() async {
        guard let seasonId else {
            loading = false
            failed = true
            return
        }
        loading = true
        failed = false
        do {
            let list = try await model.api.children(seasonId)
            guard seasonId == self.seasonId else { return }
            episodes = list
        } catch {
            guard seasonId == self.seasonId else { return }
            episodes = []
            failed = true
        }
        loading = false
    }
}

/// Én rad: bilde 16:9 (≈ 120 bredt) med ✓ for sett og E-nummer, tittel, dato og to linjer omtale.
private struct EpisodePickerRow: View {
    @Environment(AppModel.self) private var model
    let episode: ItemSummary
    let current: Bool
    let action: () -> Void

    var body: some View {
        if EpisodePickerStyle.phone {
            AnyView(phoneBody)
        } else {
            AnyView(standardBody)
        }
    }

    /// iPhone (Plex): bildet 119 × 67 med «✓ E1» i en mørk boks oppe til høyre (avrundet nede til venstre), teksten 11 til
    /// høyre: tittelen 15 pt, datoen 13 pt halvfet grå og omtalen 13 pt grå (to linjer). Raden er 79,5 høy.
    private var phoneBody: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                ArtworkView(url: model.api.imageURL(episode.thumbUrl ?? episode.backdropUrl, width: ImageWidth.thumb),
                            aspectRatio: 16.0 / 9.0, cornerRadius: 6, placeholderSymbol: "tv")
                    .frame(width: 119, height: 67)
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 6) {
                            if episode.userData.played {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                            }
                            if let n = episode.episodeNumber {
                                Text("E\(n)").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(
                            UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 6), style: .continuous)
                                .fill(Color.black.opacity(0.72))
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(Format.episodeTitle(episode))
                        .font(.system(size: 15, weight: .regular))
                        .lineLimit(1)
                    if let date = Format.shortDate(episode.premiereDate) {
                        Text(date).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    }
                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6.25)
            .padding(.horizontal, 9)
            .background {
                if current { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([episode.episodeNumber.map { "Episode \($0)" }, episode.episodeName].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var standardBody: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                ArtworkView(url: model.api.imageURL(episode.thumbUrl ?? episode.backdropUrl, width: ImageWidth.thumb),
                            aspectRatio: 16.0 / 9.0, cornerRadius: 6, placeholderSymbol: "tv")
                    .frame(width: 120)
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            if episode.userData.played {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            }
                            if let n = episode.episodeNumber {
                                Text("E\(n)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(Capsule().fill(Color.black.opacity(0.65)))
                        .padding(5)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.episodeTitle(episode))
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if let date = Format.date(episode.premiereDate) {
                        Text(date).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background {
                if current { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.1)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([episode.episodeNumber.map { "Episode \($0)" }, episode.episodeName].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// iPhone eller ikke (iPad, Mac og Apple TV beholder arket slik det var).
enum EpisodePickerStyle {
    static var phone: Bool {
        #if os(iOS)
        !PhoneMetrics.regular
        #else
        false
        #endif
    }
}
