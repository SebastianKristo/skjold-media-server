#if !os(tvOS)
import SwiftUI

/// Offline downloads grouped by show, with storage usage.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var pendingDelete: OfflineEntry?

    private struct ShowGroup: Identifiable {
        let id: String
        let title: String
        let entries: [OfflineEntry]
    }

    private var groups: [ShowGroup] {
        let entries = model.downloads.entries
        var result: [ShowGroup] = []
        let movies = entries.filter { $0.item.type != .episode }
            .sorted { $0.item.title.localizedCompare($1.item.title) == .orderedAscending }
        if !movies.isEmpty { result.append(ShowGroup(id: "movies", title: "Filmer", entries: movies)) }
        let episodes = entries.filter { $0.item.type == .episode }
        let byShow = Dictionary(grouping: episodes) { $0.item.showId ?? $0.item.showTitle ?? "?" }
        for (showId, list) in byShow {
            let sorted = list.sorted {
                ($0.item.seasonNumber ?? 0, $0.item.episodeNumber ?? 0) < ($1.item.seasonNumber ?? 0, $1.item.episodeNumber ?? 0)
            }
            result.append(ShowGroup(id: showId, title: sorted.first?.item.showTitle ?? "Serie", entries: sorted))
        }
        return result.sorted { lhs, rhs in
            if lhs.id == "movies" { return true }
            if rhs.id == "movies" { return false }
            return lhs.title.localizedCompare(rhs.title) == .orderedAscending
        }
    }

    var body: some View {
        List {
            Section {
                storageSummary
            }
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.entries) { entry in
                        DownloadRow(entry: entry)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    pendingDelete = entry
                                } label: {
                                    Label("Slett", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                if entry.state == .completed {
                                    Button { model.play(entry.itemId) } label: { Label("Spill av", systemImage: "play.fill") }
                                }
                                if entry.state == .failed {
                                    Button { model.downloads.retry(entry) } label: { Label("Prøv igjen", systemImage: "arrow.clockwise") }
                                }
                                Button(role: .destructive) { pendingDelete = entry } label: { Label("Slett", systemImage: "trash") }
                            }
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .overlay {
            if model.downloads.entries.isEmpty {
                ContentUnavailableView("Ingen nedlastinger",
                                       systemImage: "arrow.down.circle",
                                       description: Text("Trykk på nedlastingsknappen på en film eller episode for å se den uten nett."))
            }
        }
        .navigationTitle("Nedlastinger")
        .confirmationDialog("Slette nedlastingen?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingDelete) { entry in
            Button("Slett «\(entry.item.title)»", role: .destructive) {
                model.downloads.delete(entry)
            }
            Button("Avbryt", role: .cancel) {}
        }
        .refreshable { await refreshDownloads() }
    }

    private func refreshDownloads() async {
        model.downloads.resumePending()
    }

    private var storageSummary: some View {
        HStack {
            Image(systemName: "internaldrive")
                .font(.title2)
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Brukt: \(Format.bytes(model.downloads.totalBytesOnDisk))")
                    .font(.headline)
                if let free = DownloadManager.availableCapacity {
                    Text("Ledig på enheten: \(Format.bytes(free))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !model.network.isConnected {
                Label("Frakoblet", systemImage: "wifi.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DownloadRow: View {
    @Environment(AppModel.self) private var model
    let entry: OfflineEntry

    var body: some View {
        Button {
            switch entry.state {
            case .completed: model.play(entry.itemId)
            case .failed: model.downloads.retry(entry)
            default: break
            }
        } label: {
            HStack(spacing: 12) {
                ArtworkView(url: artworkURL, aspectRatio: entry.item.type == .episode ? 16.0 / 9.0 : 2.0 / 3.0,
                            cornerRadius: 8, placeholderSymbol: entry.item.type == .episode ? "play.rectangle" : "film")
                    .frame(width: entry.item.type == .episode ? 110 : 52)
                    .overlay(alignment: .bottom) {
                        if entry.item.userData.isResumable {
                            ProgressBar(value: entry.item.userData.progress, height: 3).padding(4)
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(2)
                    Text(entry.statusText)
                        .font(.caption)
                        .foregroundStyle(entry.state == .failed ? Color.red : Color.secondary)
                        .lineLimit(2)
                    if entry.state == .downloading || entry.state == .preparing {
                        ProgressView(value: entry.overallProgress)
                            .tint(Theme.accent)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: trailingSymbol)
                    .foregroundStyle(entry.state == .completed ? Theme.accent : Color.secondary)
                    .font(.title3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var title: String {
        if entry.item.type == .episode {
            let code = Format.episodeCode(season: entry.item.seasonNumber, episode: entry.item.episodeNumber)
            return [code, entry.item.title].compactMap { $0 }.joined(separator: " · ")
        }
        return entry.item.title
    }

    private var trailingSymbol: String {
        switch entry.state {
        case .completed: "play.circle.fill"
        case .failed: "arrow.clockwise.circle"
        case .downloading: "arrow.down.circle"
        case .preparing: "hourglass"
        }
    }

    private var artworkURL: URL? {
        let kind = entry.item.type == .episode ? "thumb" : "poster"
        if let local = entry.localImageURL(kind) { return local }
        let path = entry.item.type == .episode ? entry.item.landscapeImagePath : entry.item.posterUrl
        return model.api.imageURL(path, width: entry.item.type == .episode ? ImageWidth.thumb : ImageWidth.poster)
    }
}
#endif
