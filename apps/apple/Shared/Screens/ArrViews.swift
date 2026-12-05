import SwiftUI

// «Søk og last ned» (docs/ARR.md): statuspiller, «Ikke i biblioteket»-treff i søket, forespørselsark for filmer,
// serier (sesonger «Alle / Kun nye») og kalenderoppføringer, og «Manglende episoder» på seriesider.
// Alt her vises bare når `/api/system/info` melder `arr` (se `AppModel.arrEnabled` / `canRequestDownloads`).

// MARK: - Status pill

struct ArrStatusBadge: View {
    let status: ArrStatus
    var progress: Double?
    var large = false

    var body: some View {
        HStack(spacing: large ? 8 : 5) {
            Circle()
                .fill(Self.color(for: status))
                .frame(width: large ? 10 : 7, height: large ? 10 : 7)
            Text(text)
                .font(.plexMono(large ? 20 : 11, medium: true))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, large ? 14 : 8)
        .padding(.vertical, large ? 6 : 3)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var text: String {
        if status == .downloading, let progress, progress > 0 {
            return "\(status.label) \(Int((progress * 100).rounded())) %"
        }
        return status.label
    }

    static func color(for status: ArrStatus) -> Color {
        switch status {
        case .available: Theme.played
        case .downloading, .queued: Brand.goldLight
        case .requested, .pending: Color(red: 0.45, green: 0.55, blue: 1.0)
        case .missing: OnboardingPalette.errorRed
        case .upcoming, .notRequested, .unmonitored, .unknown: Brand.muted
        }
    }
}

/// «PREMIERE» / «21:00» / «KINO» pill used on calendar artwork.
struct CalendarPill: View {
    let text: String
    var prominent = false
    var size: CGFloat = 10

    var body: some View {
        Text(text.uppercased())
            .font(.plexMono(size, medium: true))
            .tracking(0.6)
            .lineLimit(1)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.25)
            .background(prominent ? AnyShapeStyle(Brand.goldLight) : AnyShapeStyle(Color.black.opacity(0.65)), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(prominent ? 0 : 0.14), lineWidth: 0.5))
    }
}

// MARK: - Actions

enum ArrActions {
    /// Calendar entries don't always carry the Sonarr/Radarr id – look it up by title.
    static func resolveTvdbId(_ entry: CalendarEntry, api: APIClient) async -> Int? {
        if let id = entry.tvdbId { return id }
        let title = entry.showTitle ?? entry.title
        guard let results = try? await api.arrSearch(title, type: "show") else { return nil }
        return (results.shows.first { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame } ?? results.shows.first)?.tvdbId
    }

    static func resolveTmdbId(_ entry: CalendarEntry, api: APIClient) async -> Int? {
        if let id = entry.tmdbId { return id }
        guard let results = try? await api.arrSearch(entry.title, type: "movie") else { return nil }
        let match = results.movies.first { $0.title.localizedCaseInsensitiveCompare(entry.title) == .orderedSame && $0.year == entry.year }
            ?? results.movies.first { $0.title.localizedCaseInsensitiveCompare(entry.title) == .orderedSame }
            ?? results.movies.first
        return match?.tmdbId
    }

    static func status(after result: ArrRequestResult) -> ArrStatus {
        switch result.status {
        case .pending: .pending
        case .declined, .failed: .missing
        default: .requested
        }
    }
}

// MARK: - Request sheet (movie / show)

enum ArrRequestTarget: Identifiable, Hashable {
    case movie(ArrMovie)
    case show(ArrShow)

    var id: String {
        switch self {
        case .movie(let movie): movie.id
        case .show(let show): show.id
        }
    }
}

/// Movie: overview + «Last ned». Show: season toggles with «Alle / Kun nye».
struct ArrRequestSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case all, future
        var id: String { rawValue }
        var title: String { self == .all ? "Alle" : "Kun nye" }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: ArrRequestTarget
    var onDone: ((ArrStatus) -> Void)?

    @State private var seasons: [ArrSeason] = []
    @State private var selected: Set<Int> = []
    @State private var mode: Mode = .all
    @State private var loadingSeasons = false
    @State private var isSending = false
    @State private var result: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { header }
                if case .show = target {
                    Section {
                        Picker("Hva skal lastes ned", selection: $mode) {
                            ForEach(Mode.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } footer: {
                        Text(mode == .all ? "Velg sesongene som skal lastes ned." : "Bare nye episoder lastes ned når de sendes.")
                    }
                    if mode == .all {
                        Section("Sesonger") {
                            if loadingSeasons && seasons.isEmpty {
                                ProgressView()
                            }
                            ForEach(seasons) { season in
                                Toggle(isOn: binding(for: season.seasonNumber)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(season.title)
                                        if !season.episodes.isEmpty {
                                            let have = season.episodes.filter { $0.status == .available }.count
                                            Text("\(have) av \(season.episodes.count) episoder i biblioteket")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    Button {
                        Task { await send() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSending { ProgressView() } else { Label(model.requestVerb, systemImage: "arrow.down.circle.fill") }
                            Spacer()
                        }
                        .font(.headline)
                    }
                    .disabled(isSending || !canSend)
                } footer: {
                    if let result {
                        Label(result, systemImage: "checkmark.circle").foregroundStyle(Theme.played)
                    } else if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle").foregroundStyle(OnboardingPalette.errorRed)
                    } else if !model.isAdmin {
                        Text("En administrator må kanskje godkjenne forespørselen før nedlastingen starter.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Avbryt" : "Ferdig") { dismiss() }
                }
            }
            .task { await loadSeasons() }
        }
        .tint(Theme.accent)
        #if !os(tvOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private var title: String {
        switch target {
        case .movie(let movie): movie.title
        case .show(let show): show.title
        }
    }

    private struct HeaderInfo {
        var poster: String?
        var line: String
        var status: ArrStatus
        var overview: String?
    }

    private var headerInfo: HeaderInfo {
        switch target {
        case .movie(let m):
            return HeaderInfo(poster: m.posterUrl, line: [m.year.map(String.init), "Film"].compactMap { $0 }.joined(separator: " · "),
                              status: m.status, overview: m.overview)
        case .show(let s):
            let count = s.seasonCount.map { $0 == 1 ? "1 sesong" : "\($0) sesonger" }
            return HeaderInfo(poster: s.posterUrl, line: [s.year.map(String.init), s.network, count].compactMap { $0 }.joined(separator: " · "),
                              status: s.status, overview: s.overview)
        }
    }

    private var header: some View {
        let info = headerInfo
        return HStack(alignment: .top, spacing: 16) {
            ArtworkView(url: model.api.imageURL(info.poster, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0, cornerRadius: 10,
                        placeholderSymbol: "film")
                .frame(width: 92)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.sora(20, .semibold, relativeTo: .title3))
                if !info.line.isEmpty {
                    Text(info.line).font(.subheadline).foregroundStyle(.secondary)
                }
                ArrStatusBadge(status: info.status)
                if let overview = info.overview, !overview.isEmpty {
                    Text(overview).font(.footnote).foregroundStyle(.secondary).lineLimit(5)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var canSend: Bool {
        if result != nil { return false }
        if case .show = target, mode == .all { return !selected.isEmpty || seasons.isEmpty }
        return true
    }

    private func binding(for season: Int) -> Binding<Bool> {
        Binding(get: { selected.contains(season) }, set: { on in
            if on { selected.insert(season) } else { selected.remove(season) }
        })
    }

    private func loadSeasons() async {
        guard case .show(let show) = target, seasons.isEmpty else { return }
        loadingSeasons = true
        defer { loadingSeasons = false }
        if let detail = try? await model.api.arrShow(tvdbId: show.tvdbId), !detail.seasons.isEmpty {
            seasons = detail.seasons.filter { $0.seasonNumber > 0 }
        } else if let count = show.seasonCount, count > 0 {
            seasons = (1...count).map { ArrSeason(seasonNumber: $0, monitored: nil, episodes: []) }
        }
        selected = Set(seasons.map(\.seasonNumber))
    }

    private func send() async {
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        let body: ArrRequestBody
        switch target {
        case .movie(let movie):
            body = .movie(tmdbId: movie.tmdbId)
        case .show(let show):
            if mode == .future {
                body = .show(tvdbId: show.tvdbId, seasons: .future)
            } else if seasons.isEmpty || selected.count == seasons.count {
                body = .show(tvdbId: show.tvdbId, seasons: .all)
            } else {
                body = .show(tvdbId: show.tvdbId, seasons: .list(selected.sorted()))
            }
        }
        do {
            let response = try await model.api.arrRequest(body)
            result = response.confirmation
            onDone?(ArrActions.status(after: response))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - «Ikke i biblioteket» (search)

/// Sonarr/Radarr results for the search text, with «Last ned».
struct NotInLibrarySection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    let query: String
    /// Reports whether anything was found (SearchView hides its «no results» state then).
    var onResults: ((Bool) -> Void)?

    @State private var movies: [ArrMovie] = []
    @State private var shows: [ArrShow] = []
    @State private var statusOverride: [String: ArrStatus] = [:]
    @State private var busy: Set<String> = []
    @State private var target: ArrRequestTarget?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if !movies.isEmpty || !shows.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Text("Ikke i biblioteket")
                            .font(.title2.weight(.bold))
                        if isLoading { ProgressView().smallControlSize() }
                    }
                    .padding(.horizontal, layout.gutter)
                    .accessibilityAddTraits(.isHeader)
                    content
                }
            } else if isLoading {
                HStack(spacing: 10) {
                    ProgressView().smallControlSize()
                    Text("Søker i Sonarr og Radarr …").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, layout.gutter)
            }
        }
        .task(id: query) { await search() }
        .sheet(item: $target) { target in
            ArrRequestSheet(target: target) { status in
                statusOverride[target.id] = status
            }
            .environment(model)
        }
    }

    private func status(_ id: String, _ fallback: ArrStatus) -> ArrStatus {
        statusOverride[id] ?? fallback
    }

    @ViewBuilder
    private var content: some View {
        #if os(tvOS)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: layout.cardSpacing) {
                ForEach(movies) { movie in
                    tvCard(title: movie.title, line: movie.year.map(String.init) ?? "Film", poster: movie.posterUrl,
                           status: status(movie.id, movie.status)) { target = .movie(movie) }
                }
                ForEach(shows) { show in
                    tvCard(title: show.title, line: [show.year.map(String.init), show.network].compactMap { $0 }.joined(separator: " · "),
                           poster: show.posterUrl, status: status(show.id, show.status)) { target = .show(show) }
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.vertical, 24)
        }
        .scrollClipDisabled()
        .focusSection()
        #else
        VStack(spacing: 0) {
            ForEach(movies) { movie in
                row(title: movie.title, line: [movie.year.map(String.init), "Film"].compactMap { $0 }.joined(separator: " · "),
                    poster: movie.posterUrl, status: status(movie.id, movie.status), busy: busy.contains(movie.id),
                    open: { target = .movie(movie) },
                    request: { Task { await requestMovie(movie) } })
            }
            ForEach(shows) { show in
                let count = show.seasonCount.map { $0 == 1 ? "1 sesong" : "\($0) sesonger" }
                row(title: show.title, line: [show.year.map(String.init), show.network, count].compactMap { $0 }.joined(separator: " · "),
                    poster: show.posterUrl, status: status(show.id, show.status), busy: false,
                    open: { target = .show(show) },
                    request: { target = .show(show) })
            }
        }
        .padding(.horizontal, layout.gutter)
        #endif
    }

    #if os(tvOS)
    private func tvCard(title: String, line: String, poster: String?, status: ArrStatus, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: action) {
                ArtworkView(url: model.api.imageURL(poster, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0, placeholderSymbol: "film")
                    .overlay(alignment: .bottomLeading) { ArrStatusBadge(status: status, large: true).padding(12) }
            }
            .buttonStyle(.card)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .frame(width: layout.posterWidth)
    }
    #else
    private func row(title: String, line: String, poster: String?, status: ArrStatus, busy: Bool,
                     open: @escaping () -> Void, request: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Button(action: open) {
                HStack(spacing: 14) {
                    ArtworkView(url: model.api.imageURL(poster, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0, cornerRadius: 8,
                                placeholderSymbol: "film")
                        .frame(width: 58)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                        if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        ArrStatusBadge(status: status)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            if model.canRequestDownloads && status.canRequest {
                Button(action: request) {
                    Group {
                        if busy { ProgressView().smallControlSize() } else { Text(model.requestVerb) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .skjoldGlass(in: Capsule(), tint: Theme.accent, interactive: true)
                }
                .skjoldPlainButton()
                .disabled(busy)
            }
        }
        .padding(.vertical, 8)
    }
    #endif

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard model.arrEnabled, text.count >= 2 else {
            movies = []
            shows = []
            onResults?(false)
            return
        }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let results = try await model.api.arrSearch(text)
            guard !Task.isCancelled else { return }
            movies = model.serverInfo?.arr?.radarr == false ? [] : results.movies.filter { $0.status != .available && $0.libraryItemId == nil }
            shows = model.serverInfo?.arr?.sonarr == false ? [] : results.shows.filter { $0.status != .available }
            errorMessage = nil
            onResults?(!movies.isEmpty || !shows.isEmpty)
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
            movies = []
            shows = []
            onResults?(false)
        }
    }

    private func requestMovie(_ movie: ArrMovie) async {
        busy.insert(movie.id)
        defer { busy.remove(movie.id) }
        if let result = try? await model.api.arrRequest(.movie(tmdbId: movie.tmdbId)) {
            statusOverride[movie.id] = ArrActions.status(after: result)
        }
    }
}

// MARK: - Calendar entry sheet

/// Opened from a calendar entry that is not in the library: «Last ned» / «Be om» the episode, the show or the movie.
struct ArrCalendarRequestSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: CalendarEntry

    @State private var isSending = false
    @State private var result: String?
    @State private var errorMessage: String?
    @State private var showTarget: ArrRequestTarget?

    var body: some View {
        NavigationStack {
            Form {
                Section { header }
                if entry.monitored == true && entry.status == .upcoming {
                    Section {
                        Label("Følges allerede – lastes ned automatisk når den kommer ut.", systemImage: "clock.badge.checkmark")
                            .foregroundStyle(.secondary)
                    }
                }
                if model.canRequestDownloads {
                    Section {
                        if entry.type == .movie {
                            actionButton("\(model.requestVerb) filmen", systemImage: "film") { await requestMovie() }
                        } else {
                            actionButton("\(model.requestVerb) episoden", systemImage: "arrow.down.circle") { await requestEpisode() }
                            actionButton("Hele serien …", systemImage: "square.stack") { await openShow() }
                        }
                    } footer: {
                        if let result {
                            Label(result, systemImage: "checkmark.circle").foregroundStyle(Theme.played)
                        } else if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.circle").foregroundStyle(OnboardingPalette.errorRed)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(entry.showTitle ?? entry.title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Lukk") { dismiss() }
                }
            }
        }
        .tint(Theme.accent)
        #if !os(tvOS)
        .presentationDetents([.medium, .large])
        #endif
        .sheet(item: $showTarget) { target in
            ArrRequestSheet(target: target)
                .environment(model)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            ArtworkView(url: model.api.imageURL(entry.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0, cornerRadius: 10,
                        placeholderSymbol: entry.type == .movie ? "film" : "tv")
                .frame(width: 92)
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.showTitle ?? entry.title).font(.sora(20, .semibold, relativeTo: .title3))
                if entry.type == .episode {
                    Text(episodeLine).font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if let date = entry.airDate {
                        CalendarPill(text: ArrDate.shortDay(date) + (entry.timeText.map { " · " + $0 } ?? ""), size: 11)
                    }
                    if entry.isPremiere { CalendarPill(text: "Premiere", prominent: true, size: 11) }
                    if let release = entry.releaseLabel { CalendarPill(text: release, size: 11) }
                }
                ArrStatusBadge(status: entry.status, progress: entry.progress)
                if let overview = entry.overview, !overview.isEmpty {
                    Text(overview).font(.footnote).foregroundStyle(.secondary).lineLimit(5)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var episodeLine: String {
        let code = Format.episodeCode(season: entry.seasonNumber, episode: entry.episodeNumber)
        return [code, entry.title.isEmpty ? nil : entry.title].compactMap { $0 }.joined(separator: " · ")
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task {
                isSending = true
                errorMessage = nil
                await action()
                isSending = false
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .disabled(isSending || result != nil)
    }

    private func requestEpisode() async {
        guard let season = entry.seasonNumber, let episode = entry.episodeNumber else {
            errorMessage = "Mangler sesong- og episodenummer."
            return
        }
        guard let tvdbId = await ArrActions.resolveTvdbId(entry, api: model.api) else {
            errorMessage = "Fant ikke serien i Sonarr."
            return
        }
        do {
            result = try await model.api.arrRequest(.episodes(tvdbId: tvdbId, [ArrEpisodeRef(season: season, episode: episode)])).confirmation
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func requestMovie() async {
        guard let tmdbId = await ArrActions.resolveTmdbId(entry, api: model.api) else {
            errorMessage = "Fant ikke filmen i Radarr."
            return
        }
        do {
            result = try await model.api.arrRequest(.movie(tmdbId: tmdbId)).confirmation
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openShow() async {
        let title = entry.showTitle ?? entry.title
        guard let results = try? await model.api.arrSearch(title, type: "show") else {
            errorMessage = "Fant ikke serien i Sonarr."
            return
        }
        let match = results.shows.first { $0.tvdbId == entry.tvdbId }
            ?? results.shows.first { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }
            ?? results.shows.first
        if let match { showTarget = .show(match) } else { errorMessage = "Fant ikke serien i Sonarr." }
    }
}

// MARK: - Missing episodes (show detail)

/// Loads `/api/arr/show/:tvdbId` and keeps the missing episodes per season plus what was requested here.
@MainActor
@Observable
final class MissingEpisodesModel {
    private(set) var detail: ArrShowDetail?
    private(set) var requested: Set<String> = []
    private(set) var busy: Set<String> = []
    var message: String?
    private var loadedId: Int?

    func load(tvdbId: Int, api: APIClient) async {
        guard loadedId != tvdbId else { return }
        loadedId = tvdbId
        detail = try? await api.arrShow(tvdbId: tvdbId)
    }

    func missing(season: Int?) -> [ArrEpisode] {
        let all = detail?.missingEpisodes ?? []
        guard let season else { return all }
        return all.filter { $0.seasonNumber == season }
    }

    func isRequested(_ episode: ArrEpisode) -> Bool { requested.contains(episode.id) }
    func isBusy(_ episode: ArrEpisode) -> Bool { busy.contains(episode.id) }

    func request(_ episodes: [ArrEpisode], tvdbId: Int, api: APIClient) async {
        let wanted = episodes.filter { !requested.contains($0.id) }
        guard !wanted.isEmpty else { return }
        for episode in wanted { busy.insert(episode.id) }
        defer { for episode in wanted { busy.remove(episode.id) } }
        do {
            let result = try await api.arrRequest(.episodes(tvdbId: tvdbId, wanted.map { ArrEpisodeRef(season: $0.seasonNumber, episode: $0.episodeNumber) }))
            for episode in wanted { requested.insert(episode.id) }
            message = result.confirmation
        } catch {
            message = error.localizedDescription
        }
    }
}

#if !os(tvOS)
/// «Manglende episoder» with «Last ned» per episode (iPhone / iPad / Mac show pages).
struct MissingEpisodesSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    let tvdbId: Int
    let seasonNumber: Int?
    @State private var store = MissingEpisodesModel()

    var body: some View {
        let missing = store.missing(season: seasonNumber)
        Group {
            if !missing.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Manglende episoder")
                            .font(.title2.weight(.bold))
                        Spacer()
                        if missing.count > 1 {
                            Button {
                                Task { await store.request(missing, tvdbId: tvdbId, api: model.api) }
                            } label: {
                                Label("\(model.requestVerb) alle", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    ForEach(missing) { episode in
                        HStack(spacing: 14) {
                            Text(episode.code)
                                .font(.plexMono(13, medium: true))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 74, height: 42)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(episode.title.isEmpty ? "Episode \(episode.episodeNumber)" : episode.title)
                                    .font(.headline)
                                    .lineLimit(1)
                                if let date = episode.airDate {
                                    Text("Sendt \(ArrDate.shortDay(date))")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                            }
                            Spacer(minLength: 0)
                            requestButton(episode)
                        }
                        .padding(.vertical, 4)
                    }
                    if let message = store.message {
                        Text(message).font(.footnote).foregroundStyle(.white.opacity(0.6))
                    }
                }
                .padding(.horizontal, layout.gutter)
            }
        }
        .task(id: tvdbId) { await store.load(tvdbId: tvdbId, api: model.api) }
    }

    @ViewBuilder
    private func requestButton(_ episode: ArrEpisode) -> some View {
        if store.isRequested(episode) {
            Label("Bestilt", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.played)
        } else {
            Button {
                Task { await store.request([episode], tvdbId: tvdbId, api: model.api) }
            } label: {
                Group {
                    if store.isBusy(episode) { ProgressView().smallControlSize() } else { Text(model.requestVerb) }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .skjoldGlass(in: Capsule(), tint: Theme.accent, interactive: true)
            }
            .skjoldPlainButton()
            .disabled(store.isBusy(episode))
        }
    }
}
#endif
