#if !os(tvOS)
import SwiftUI

/// «På denne enheten» (offline downloads grouped by show, with storage usage) and, when Sonarr/Radarr is set up,
/// «På serveren» (the server's download queue and the user's requests).
struct DownloadsView: View {
    enum Place: String, CaseIterable, Identifiable {
        case device, server
        var id: String { rawValue }
        var title: String { self == .device ? "På denne enheten" : "På serveren" }
    }

    @Environment(AppModel.self) private var model
    @State private var pendingDelete: OfflineEntry?
    @State private var place: Place = .device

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
        Group {
            if showsServer && place == .server {
                ServerQueueView()
            } else {
                deviceList
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsServer {
                Picker("Nedlastinger", selection: $place) {
                    ForEach(Place.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("Nedlastinger")
    }

    /// «På serveren» needs Sonarr/Radarr and is hidden for kids profiles.
    private var showsServer: Bool { model.arrEnabled && model.user?.isKid != true }

    private var deviceList: some View {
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
        .skjoldPlainButton()
    }

    private var title: String {
        if entry.item.type == .episode {
            let code = Format.episodeCode(season: entry.item.seasonNumber, episode: entry.item.episodeNumber)
            return [code, entry.item.episodeName].compactMap { $0 }.joined(separator: " · ")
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
// MARK: - På serveren (Sonarr / Radarr)

/// The server's download queue (polled every 5 s) and «Mine forespørsler».
private struct ServerQueueView: View {
    @Environment(AppModel.self) private var model
    @State private var queue: [ArrQueueItem] = []
    @State private var requests: [ArrRequestEntry] = []
    @State private var loaded = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                if loaded && queue.isEmpty {
                    Label(errorMessage ?? "Ingenting lastes ned på serveren akkurat nå.", systemImage: "tray")
                        .foregroundStyle(.secondary)
                }
                ForEach(queue) { item in
                    QueueRow(item: item)
                        .contextMenu {
                            if model.isAdmin {
                                Button(role: .destructive) { Task { await remove(item) } } label: {
                                    Label("Fjern fra køen", systemImage: "xmark.circle")
                                }
                            }
                        }
                }
            } header: {
                Text("Lastes ned på serveren")
            } footer: {
                Text("Når en nedlasting er ferdig, dukker den opp i biblioteket etter neste skanning.")
            }
            if !requests.isEmpty {
                Section("Mine forespørsler") {
                    ForEach(requests) { request in
                        RequestRow(request: request)
                            .swipeActions(edge: .trailing) {
                                if request.status == .pending {
                                    Button(role: .destructive) { Task { await cancel(request) } } label: {
                                        Label("Trekk tilbake", systemImage: "trash")
                                    }
                                }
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
            if !loaded { ProgressView() }
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .refreshable { await load() }
    }

    private func load() async {
        let api = model.api
        do {
            queue = try await api.arrQueue()
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        if let list = try? await api.arrRequests(mine: true) {
            requests = list.sorted { ($0.created ?? "") > ($1.created ?? "") }
        }
        loaded = true
    }

    private func remove(_ item: ArrQueueItem) async {
        try? await model.api.deleteArrQueueItem(kind: item.kind, id: item.queueId)
        await load()
    }

    private func cancel(_ request: ArrRequestEntry) async {
        try? await model.api.deleteArrRequest(request.id)
        await load()
    }
}

private struct QueueRow: View {
    @Environment(AppModel.self) private var model
    let item: ArrQueueItem

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: model.api.imageURL(item.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                        cornerRadius: 6, placeholderSymbol: item.kind == "radarr" || item.kind == "movie" ? "film" : "tv")
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                ProgressView(value: min(max(item.progress, 0), 1))
                    .tint(Theme.accent)
                HStack(spacing: 6) {
                    Text(item.detailLine)
                    if let quality = item.quality, !quality.isEmpty {
                        Text(quality.uppercased())
                            .font(.plexMono(10, medium: true))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if let by = item.requestedBy, !by.isEmpty {
                    Text("Bestilt av \(by)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
            Text("\(Int((item.progress * 100).rounded())) %")
                .font(.plexMono(13, medium: true))
                .foregroundStyle(Theme.accent)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct RequestRow: View {
    @Environment(AppModel.self) private var model
    let request: ArrRequestEntry

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: model.api.imageURL(request.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                        cornerRadius: 6, placeholderSymbol: request.kind == "movie" ? "film" : "tv")
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(request.title)
                    .font(.headline)
                    .lineLimit(1)
                Text([kindLabel, request.subtitle, Format.shortDate(request.created)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let message = request.message, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Text(request.status.label)
                .font(.plexMono(11, medium: true))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(statusColor.opacity(0.16)))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var kindLabel: String? {
        switch request.kind {
        case "movie": "Film"
        case "show": "Serie"
        case "episodes": "Episoder"
        default: nil
        }
    }

    private var statusColor: Color {
        switch request.status {
        case .pending: Brand.goldLight
        case .approved, .done: Theme.played
        case .declined, .failed: OnboardingPalette.errorRed
        case .unknown: Brand.muted
        }
    }
}
#endif
