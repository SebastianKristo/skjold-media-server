import SwiftUI

/// Determinate progress ring (download progress).
struct ProgressRing: View {
    let value: Double
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(value, 0.02), 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityLabel("Lastes ned")
        .accessibilityValue("\(Int(value * 100)) prosent")
    }
}

/// Row in the episode list (iPhone / iPad / Mac).
struct EpisodeRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    let item: ItemSummary
    var onDownload: (() -> Void)?
    /// iPad: Plex-raden (bildet 125 × 70, tittel 13,5, dato og omtale 11,5 grått).
    var pad = false

    var body: some View {
        if pad {
            AnyView(padBody)
        } else {
            AnyView(standardBody)
        }
    }

    /// Plex-målene (PIL, sesongsiden): bildet 125 × 70 med 6 inn fra margen og hjørner 5, teksten 12,5 til høyre:
    /// tittelen 13,5 pt hvit, datoen 11,5 pt halvfet og omtalen 11,5 pt (én linje), begge grå. «✓ E1» i en mørk
    /// boks oppe til høyre i bildet.
    private var padBody: some View {
        Button {
            model.play(item.id)
        } label: {
            HStack(alignment: .center, spacing: 12.5) {
                ArtworkView(url: model.api.imageURL(item.thumbUrl ?? item.backdropUrl, width: ImageWidth.smallThumb),
                            aspectRatio: 16.0 / 9.0, cornerRadius: 5, placeholderSymbol: "play.rectangle")
                    .frame(width: 125, height: 70)
                    .overlay(alignment: .topTrailing) { padCode }
                    .overlay(alignment: .bottom) {
                        if item.userData.isResumable {
                            #if os(tvOS)
                            ProgressBar(value: item.userData.progress).padding(5)
                            #else
                            PadProgress(value: item.userData.progress)
                                .padding(.horizontal, 5)
                                .padding(.bottom, 5)
                            #endif
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .padding(.leading, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.episodeTitle(item))
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        if let date = Format.shortDate(item.premiereDate) { Text(date) }
                        if item.userData.isResumable, let left = Format.remaining(position: item.userData.position, runtime: item.runtime) {
                            Text(left).foregroundStyle(Theme.accent)
                        }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .skjoldCardPress()
        .itemContextMenu(item)
    }

    @ViewBuilder
    private var padCode: some View {
        if let code = episodeCode {
            HStack(spacing: 6) {
                if item.userData.played {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                }
                Text(code).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 5), style: .continuous)
                    .fill(Color.black.opacity(0.72))
            )
            .accessibilityLabel(item.userData.played ? "\(code), sett" : code)
        }
    }

    private var standardBody: some View {
        HStack(alignment: .center, spacing: 18) {
            Button {
                model.play(item.id)
            } label: {
                HStack(alignment: .center, spacing: 18) {
                    thumbnail
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Format.episodeTitle(item))
                            .font(layout.gutter <= 16 ? .headline : .title3)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            if let date = Format.shortDate(item.premiereDate) { Text(date) }
                            if let runtime = Format.compactRuntime(item.runtime) { Text(runtime) }
                            if let rating = Format.rating(item.rating) {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.accent)
                                    Text(rating).monospacedDigit()
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("Vurdering \(rating) av 10")
                            }
                            if item.userData.isResumable, let left = Format.remaining(position: item.userData.position, runtime: item.runtime) {
                                Text(left).foregroundStyle(Theme.accent)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        if let overview = item.overview, !overview.isEmpty {
                            Text(overview)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .skjoldCardPress()

            #if !os(tvOS)
            if let onDownload {
                DownloadStatusButton(itemId: item.id, action: onDownload)
            }
            #endif
        }
        .itemContextMenu(item)
    }

    /// 16:9 still with an "E1" tab in the top-right corner, progress bar and watched check.
    private var thumbnail: some View {
        // Smale bilder (opptil 200 pt) trenger ikke den store miniatyren.
        ArtworkView(url: model.api.imageURL(item.thumbUrl ?? item.backdropUrl,
                                            width: layout.episodeThumbWidth <= 200 ? ImageWidth.smallThumb : ImageWidth.thumb),
                    aspectRatio: 16.0 / 9.0, cornerRadius: 10, placeholderSymbol: "play.rectangle")
            .frame(width: layout.episodeThumbWidth)
            .overlay(alignment: .topTrailing) {
                if let code = episodeCode {
                    Text(code)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 8,
                                                   bottomTrailingRadius: 0, topTrailingRadius: 10, style: .continuous)
                                .fill(Color.black.opacity(0.78))
                        )
                }
            }
            .overlay(alignment: .bottom) {
                if item.userData.isResumable {
                    ProgressBar(value: item.userData.progress, height: 3).padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if item.userData.played {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Theme.played)
                        .font(.title3)
                        .padding(6)
                        .accessibilityLabel("Sett")
                }
            }
    }

    private var episodeCode: String? {
        guard let n = item.episodeNumber else { return nil }
        if let end = item.episodeEnd, end > n { return "E\(n)–\(end)" }
        return "E\(n)"
    }
}

/// Sheet listing the seasons of a show (poster, "8 episoder", watched check) + "Gå til serie".
struct SeasonPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let showTitle: String
    let seasons: [ItemSummary]
    let selectedId: String?
    var showGoToShow: Bool
    let onSelect: (ItemSummary) -> Void
    let onGoToShow: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(showTitle)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(seasons) { season in
                        Button {
                            onSelect(season)
                            dismiss()
                        } label: {
                            HStack(spacing: 18) {
                                ArtworkView(url: model.api.imageURL(season.posterUrl, width: ImageWidth.poster),
                                            aspectRatio: 2.0 / 3.0, cornerRadius: 8, placeholderSymbol: "tv")
                                    .frame(width: 58)
                                    .overlay(alignment: .top) {
                                        if season.userData.played {
                                            Image(systemName: "checkmark")
                                                .font(.headline.weight(.bold))
                                                .foregroundStyle(.white)
                                                .shadow(radius: 3)
                                                .padding(.top, 8)
                                        }
                                    }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(season.title).font(.title3)
                                    if let count = season.childCount {
                                        Text(count == 1 ? "1 episode" : "\(count) episoder")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if season.id == selectedId {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.title3)
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .skjoldPlainButton()
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5).padding(.horizontal, 16)
                    }
                }
            }
            if showGoToShow {
                Button {
                    onGoToShow()
                    dismiss()
                } label: {
                    Text("Gå til serie")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .skjoldPlainButton()
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
        }
        .foregroundStyle(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .dark)
    }
}

#if !os(tvOS)
/// Small download icon that reflects the local download state.
struct DownloadStatusButton: View {
    @Environment(AppModel.self) private var model
    let itemId: String
    let action: () -> Void

    var body: some View {
        let entry = model.downloads.entry(forItem: itemId)
        Button(action: action) {
            Group {
                switch entry?.state {
                case .completed?:
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
                case .downloading?, .preparing?:
                    ProgressRing(value: entry?.overallProgress ?? 0).frame(width: 20, height: 20)
                case .failed?:
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                case nil:
                    Image(systemName: "arrow.down.circle")
                }
            }
            .font(.title3)
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
            // Last ned → laster ned → lastet ned: a quick cross-fade between the states.
            .animation(Motion.quick, value: entry?.state)
        }
        .buttonStyle(.borderless)
        .disabled(entry != nil)
        .accessibilityLabel(entry == nil ? "Last ned" : "Lastet ned")
    }
}
#endif

#if os(iOS)
/// iPad: hele rollelisten («Rolleliste og stab ›») – regi, skapt av og manus først, så skuespillerne.
/// Trykk på en person lukker arket og åpner personsiden.
struct CreditsListSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    let crew: [Credit]
    let cast: [Credit]
    let onSelect: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                if !crew.isEmpty {
                    Section("Bak kamera") { ForEach(crew) { row($0) } }
                }
                if !cast.isEmpty {
                    Section("Skuespillere") { ForEach(cast) { row($0) } }
                }
            }
            .navigationTitle("Rolleliste og stab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig") { dismiss() }
                }
            }
        }
        .tint(Theme.accent)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ credit: Credit) -> some View {
        Button { onSelect(credit.personId) } label: {
            HStack(spacing: 14) {
                RemoteImage(url: model.api.imageURL(credit.profileUrl, width: ImageWidth.profile), placeholderSymbol: "person.fill")
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(credit.name).font(.body).foregroundStyle(.primary)
                    if !credit.displayRole.isEmpty {
                        Text(credit.displayRole).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
    }
}
#endif

struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .textSelectionIfAvailable()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    @ViewBuilder
    func textSelectionIfAvailable() -> some View {
        #if os(tvOS)
        self
        #else
        self.textSelection(.enabled)
        #endif
    }
}
