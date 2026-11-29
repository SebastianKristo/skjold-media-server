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

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Button {
                model.play(item.id)
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    ArtworkView(url: model.api.imageURL(item.thumbUrl ?? item.backdropUrl, width: ImageWidth.thumb),
                                aspectRatio: 16.0 / 9.0, cornerRadius: 8, placeholderSymbol: "play.rectangle")
                        .frame(width: layout.episodeThumbWidth)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                                .padding(10)
                                .background(.black.opacity(0.35), in: Circle())
                        }
                        .overlay(alignment: .bottom) {
                            if item.userData.isResumable {
                                ProgressBar(value: item.userData.progress, height: 3).padding(6)
                            }
                        }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            if let runtime = Format.runtime(item.runtime) { Text(runtime) }
                            if item.userData.isResumable, let left = Format.remaining(position: item.userData.position, runtime: item.runtime) {
                                Text("· \(left)")
                            }
                            if item.userData.played {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.played)
                                    .accessibilityLabel("Sett")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if let overview = item.overview, !overview.isEmpty {
                            Text(overview)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            #if !os(tvOS)
            if let onDownload {
                DownloadStatusButton(itemId: item.id, action: onDownload)
            }
            #endif
        }
        .itemContextMenu(item)
    }

    private var title: String {
        guard let n = item.episodeNumber else { return item.title }
        if let end = item.episodeEnd, end > n { return "\(n)–\(end). \(item.title)" }
        return "\(n). \(item.title)"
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
        }
        .buttonStyle(.borderless)
        .disabled(entry != nil)
        .accessibilityLabel(entry == nil ? "Last ned" : "Lastet ned")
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
