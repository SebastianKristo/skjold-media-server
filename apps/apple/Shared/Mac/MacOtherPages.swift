#if os(macOS)
import SwiftUI
import AVKit

// Nedlastinger, Kalender, «Søk og last ned», «Se sammen», Direkte-TV og «Gratis filmer» som på web
// (DownloadsPage.tsx, CalendarPage.tsx, ArrSearchPage.tsx, PartyPage.tsx, LiveTvPage.tsx, FreeFilmsPages.tsx).

// MARK: - Nedlastinger

struct MacDownloadsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("skjold.downloadsPlace") private var place = "device"
    @State private var pendingDelete: OfflineEntry?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MacPageHeader(title: "Nedlastinger",
                              tabs: showsServer ? [("device", "På denne enheten"), ("server", "På serveren")] : [],
                              selected: place, onTab: { place = $0 })
                    .padding(.bottom, 16)
                Group {
                    if showsServer && place == "server" {
                        MacServerQueue()
                    } else {
                        device
                    }
                }
                .padding(.horizontal, WebUI.gutter)
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .confirmationDialog("Slette nedlastingen?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { entry in
            Button("Slett «\(entry.item.title)»", role: .destructive) { model.downloads.delete(entry) }
            Button("Avbryt", role: .cancel) {}
        }
    }

    private var showsServer: Bool { model.arrEnabled && model.user?.isKid != true }

    private struct Group2: Identifiable {
        let id: String
        let title: String
        let entries: [OfflineEntry]
    }

    private var groups: [Group2] {
        let entries = model.downloads.entries
        var out: [Group2] = []
        let movies = entries.filter { $0.item.type != .episode }.sorted { $0.item.title.localizedCompare($1.item.title) == .orderedAscending }
        if !movies.isEmpty { out.append(Group2(id: "movies", title: "Filmer", entries: movies)) }
        let byShow = Dictionary(grouping: entries.filter { $0.item.type == .episode }) { $0.item.showId ?? $0.item.showTitle ?? "?" }
        for (id, list) in byShow.sorted(by: { ($0.value.first?.item.showTitle ?? "") < ($1.value.first?.item.showTitle ?? "") }) {
            let sorted = list.sorted { ($0.item.seasonNumber ?? 0, $0.item.episodeNumber ?? 0) < ($1.item.seasonNumber ?? 0, $1.item.episodeNumber ?? 0) }
            out.append(Group2(id: id, title: sorted.first?.item.showTitle ?? "Serie", entries: sorted))
        }
        return out
    }

    @ViewBuilder
    private var device: some View {
        let entries = model.downloads.entries
        if entries.isEmpty {
            WebEmptyState(systemImage: "arrow.down.to.line", title: "Ingen nedlastinger",
                          message: "Trykk på nedlastingsknappen på en film eller episode for å se den uten nett.")
        } else {
            let ready = entries.filter { $0.state == .completed }
            VStack(alignment: .leading, spacing: 8) {
                Text("\(entries.count) \(entries.count == 1 ? "fil" : "filer") · \(Format.bytes(model.downloads.totalBytesOnDisk)) klar"
                     + (ready.count < entries.count ? " · \(entries.count - ready.count) på vei" : ""))
                    .font(.web(WebUI.fsBody))
                    .foregroundStyle(WebUI.text2)
                ForEach(groups) { group in
                    Text(group.title)
                        .font(.web(WebUI.fsHeading, .bold))
                        .padding(.top, 18)
                        .padding(.bottom, 4)
                    ForEach(group.entries) { entry in
                        MacDownloadRow(entry: entry) { pendingDelete = entry }
                    }
                }
            }
        }
    }
}

private struct MacDownloadRow: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let entry: OfflineEntry
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            MacArtwork(url: model.api.imageURL(entry.item.thumbUrl ?? entry.item.backdropUrl ?? entry.item.posterUrl, width: 320),
                       title: entry.item.title, cornerRadius: 6)
                .frame(width: 128, height: 72)
                .onTapGesture { router.go(.item(entry.itemId)) }
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.item.type == .episode ? "\(entry.item.cardSubtitle ?? entry.item.title)" : entry.item.title)
                    .font(.web(WebUI.fsBody, .semibold))
                    .lineLimit(1)
                HStack(spacing: 10) {
                    Text(stateLabel).foregroundStyle(stateColor).font(.web(WebUI.fsSmall, .semibold))
                    Text(QualityProfile.label(for: entry.quality, in: model.qualities))
                    if entry.state == .completed { Text(Format.bytes(entry.sizeOnDisk)) }
                }
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text2)
                if entry.state == .downloading || entry.state == .preparing {
                    ProgressView(value: min(max(entry.overallProgress, 0), 1))
                        .tint(WebUI.accent)
                        .frame(maxWidth: 320)
                }
                if let message = entry.errorMessage, entry.state == .failed {
                    Text(message).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.danger).lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            switch entry.state {
            case .completed:
                Button {
                    model.play(entry.itemId)
                } label: {
                    HStack(spacing: 6) { Image(systemName: "play.fill"); Text("Spill av") }
                }
                .buttonStyle(WebButtonStyle(kind: .play, height: 32))
            case .failed:
                Button("Prøv igjen") { model.downloads.retry(entry) }
                    .buttonStyle(WebButtonStyle(kind: .primary, height: 32))
            default:
                Text("\(Int(entry.overallProgress * 100)) %")
                    .font(.webMono(WebUI.fsBody))
                    .foregroundStyle(WebUI.text2)
            }
            WebIconButton(systemImage: "trash", label: "Slett", size: 34, iconSize: 14, action: onDelete)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
        .macWebContextMenu {
            MacMenuItem("Gå til tittelen", systemImage: "arrow.up.right") { router.go(.item(entry.itemId)) }
            MacMenuItem("Slett", systemImage: "trash", danger: true, action: onDelete)
        }
    }

    private var stateLabel: String {
        switch entry.state {
        case .completed: "Klar"
        case .failed: "Feilet"
        case .preparing: "Klargjør"
        default: "Laster ned"
        }
    }

    private var stateColor: Color {
        switch entry.state {
        case .completed: WebUI.success
        case .failed: WebUI.danger
        default: WebUI.warning
        }
    }
}

/// «På serveren»: Sonarr/Radarr-køen og forespørslene mine.
private struct MacServerQueue: View {
    @Environment(AppModel.self) private var model
    @State private var queue: [ArrQueueItem]?
    @State private var requests: [ArrRequestEntry] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Lastes ned på serveren").font(.web(WebUI.fsHeading, .bold))
            if let queue {
                if queue.isEmpty {
                    Text(error ?? "Ingenting lastes ned på serveren akkurat nå.").foregroundStyle(WebUI.text2)
                }
                ForEach(queue) { item in
                    row(poster: item.posterUrl, title: item.title, sub: item.subtitle ?? "", progress: item.progress) {
                        if model.isAdmin {
                            WebIconButton(systemImage: "xmark", label: "Fjern fra køen", size: 32, iconSize: 12) {
                                Task {
                                    try? await model.api.deleteArrQueueItem(kind: item.kind, id: item.queueId)
                                    await load()
                                }
                            }
                        }
                    }
                }
            } else {
                WebLoader()
            }
            Text("Når en nedlasting er ferdig, dukker den opp i biblioteket etter neste skanning.")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text3)
            if !requests.isEmpty {
                Text("Mine forespørsler").font(.web(WebUI.fsHeading, .bold)).padding(.top, 24)
                ForEach(requests) { request in
                    row(poster: request.posterUrl, title: request.title, sub: request.status.label, progress: nil) {
                        if request.status == .pending {
                            Button("Trekk tilbake") {
                                Task {
                                    try? await model.api.deleteArrRequest(request.id)
                                    await load()
                                }
                            }
                            .buttonStyle(WebButtonStyle(height: 32))
                        }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func row<Trailing: View>(poster: String?, title: String, sub: String, progress: Double?,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            MacArtwork(url: model.api.imageURL(poster, width: ImageWidth.poster), title: title, cornerRadius: 4, showsTitle: false)
                .frame(width: 44, height: 66)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.web(WebUI.fsBody, .semibold)).lineLimit(1)
                if !sub.isEmpty { Text(sub).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).lineLimit(1) }
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1)).tint(WebUI.accent).frame(maxWidth: 320)
                }
            }
            Spacer()
            trailing()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
    }

    private func load() async {
        do {
            queue = try await model.api.arrQueue()
            error = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            if queue == nil { queue = [] }
        }
        requests = ((try? await model.api.arrRequests(mine: true)) ?? []).sorted { ($0.created ?? "") > ($1.created ?? "") }
    }
}

// MARK: - Kalender

struct MacCalendarPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @AppStorage("skjold.calendarMine") private var mine = false
    @State private var weekStart = MacCalendarPage.monday(of: Date())
    @State private var days: [CalendarDay]?
    @State private var selected = MacCalendarPage.key(Date())
    @State private var requestTarget: ArrRequestTarget?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MacPageHeader(title: "Kalender", tabs: [("mine", "Følger"), ("all", "Alle")], selected: mine ? "mine" : "all",
                                  onTab: { mine = $0 == "mine" })
                        .padding(.bottom, 16)
                    VStack(alignment: .leading, spacing: 14) {
                        weekStrip { key in
                            selected = key
                            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(key, anchor: .top) }
                        }
                        legend
                        if let days {
                            list(days)
                        } else {
                            WebLoader()
                        }
                    }
                    .padding(.horizontal, WebUI.gutter)
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
        }
        .task(id: "\(Self.key(weekStart))-\(mine)-\(model.libraryVersion)") { await load() }
        .sheet(item: $requestTarget) { target in
            MacArrRequestSheet(target: target) { _ in Task { await load() } }
                .environment(model)
                .environment(router)
        }
    }

    // MARK: Ukestripen

    private func weekStrip(onPick: @escaping (String) -> Void) -> some View {
        let dates = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }
        let counts = Dictionary((days ?? []).map { ($0.date, $0.items.count) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 14) {
            Text(Self.monthTitle(weekStart)).font(.web(WebUI.fsHeading, .bold))
            HStack(spacing: 8) {
                WebIconButton(systemImage: "chevron.left", label: "Forrige uke", size: 32, iconSize: 14) { shift(-7) }
                ForEach(dates, id: \.self) { date in
                    let key = Self.key(date)
                    let isToday = Calendar.current.isDateInToday(date)
                    Button { onPick(key) } label: {
                        VStack(spacing: 4) {
                            Text(Self.weekday(date)).font(.web(WebUI.fsCaption, .medium))
                            Text("\(Calendar.current.component(.day, from: date))").font(.web(WebUI.fsSubtitle, .bold))
                            if let count = counts[key], count > 0 {
                                Text("\(count)")
                                    .font(.webMono(WebUI.fsMicro))
                                    .foregroundStyle(WebUI.accent)
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 16, minHeight: 16)
                                    .background(Capsule().fill(WebUI.accentSoft))
                            } else {
                                Color.clear.frame(height: 16)
                            }
                        }
                        .foregroundStyle(isToday ? Color(macHex: 0x111111) : WebUI.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 88)
                        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                            .fill(isToday ? WebUI.text : (selected == key ? WebUI.fillActive : WebUI.fill)))
                        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                WebIconButton(systemImage: "chevron.right", label: "Neste uke", size: 32, iconSize: 14) { shift(7) }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
    }

    private var legend: some View {
        HStack(spacing: 16) {
            Spacer()
            dot(WebUI.success, "I biblioteket")
            dot(WebUI.accent, "Laster ned")
            dot(WebUI.info, "Kommer")
            dot(WebUI.danger, "Mangler")
        }
        .font(.web(WebUI.fsSmall))
        .foregroundStyle(WebUI.text2)
    }

    private func dot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
        }
    }

    // MARK: Dagene

    private func list(_ days: [CalendarDay]) -> some View {
        let today = Self.key(Date())
        let byKey = Dictionary(days.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let keys = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }.map(Self.key)
            .filter { $0 == today || !(byKey[$0]?.items.isEmpty ?? true) }
        return VStack(alignment: .leading, spacing: 10) {
            if keys.isEmpty {
                Text("Ingen utgivelser denne uken.")
                    .foregroundStyle(WebUI.text2)
                    .padding(.vertical, 20)
            }
            ForEach(keys, id: \.self) { key in
                VStack(alignment: .leading, spacing: 10) {
                    dayTitle(key, today: today)
                    let items = byKey[key]?.items ?? []
                    if items.isEmpty {
                        Text("Ingen utgivelser denne dagen.")
                            .font(.web(WebUI.fsControl))
                            .foregroundStyle(WebUI.text2)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: WebUI.rMD).strokeBorder(WebUI.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    }
                    ForEach(items) { entry in entryRow(entry) }
                }
                .id(key)
                .padding(.top, 8)
            }
        }
    }

    private func dayTitle(_ key: String, today: String) -> some View {
        let date = Self.date(key) ?? Date()
        let long = Self.longDay(date)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            if key == today {
                Text("I dag").font(.web(WebUI.fsSubtitle, .bold)).foregroundStyle(WebUI.accent)
                Text(long).font(.web(WebUI.fsSmall, .medium)).foregroundStyle(WebUI.text2)
            } else if Calendar.current.isDateInTomorrow(date) {
                Text("I morgen").font(.web(WebUI.fsSubtitle, .bold))
                Text(long).font(.web(WebUI.fsSmall, .medium)).foregroundStyle(WebUI.text2)
            } else {
                Text(long).font(.web(WebUI.fsSubtitle, .bold))
            }
        }
    }

    private func entryRow(_ entry: CalendarEntry) -> some View {
        let item = entry.summary
        let status = entry.status
        return Button {
            if entry.isInLibrary {
                router.go(.item(entry.librarySummary.id))
            } else if entry.source == "sonarr", let tvdb = entry.tvdbId,
                      let show = ArrShow.placeholder(tvdbId: tvdb, title: item.showTitle ?? item.title, posterUrl: item.posterUrl) {
                requestTarget = .show(show)
            }
        } label: {
            HStack(spacing: 14) {
                MacArtwork(url: model.api.imageURL(item.posterUrl ?? item.thumbUrl, width: 120), title: item.title, cornerRadius: 6, showsTitle: false)
                    .frame(width: 50, height: 75)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(item.showTitle ?? item.title).font(.web(WebUI.fsBody, .semibold)).lineLimit(1)
                        if entry.isPremiere { WebQualityBadge(text: "Premiere") }
                        if let release = entry.releaseLabel { WebQualityBadge(text: release) }
                    }
                    Text([Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber).map { $0.replacingOccurrences(of: ":", with: " · ") },
                          item.type == .episode ? item.episodeName : nil, entry.timeText].compactMap { $0 }.joined(separator: " · "))
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.text2)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(color(status)).frame(width: 7, height: 7)
                        Text(status == .downloading || status == .queued ? "Laster ned" : status.label)
                    }
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text2)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
    }

    private func color(_ status: ArrStatus) -> Color {
        switch status {
        case .available: WebUI.success
        case .downloading, .queued, .requested, .pending: WebUI.accent
        case .upcoming: WebUI.info
        default: WebUI.danger
        }
    }

    private func shift(_ days: Int) {
        weekStart = Calendar.current.date(byAdding: .day, value: days, to: weekStart) ?? weekStart
    }

    private func load() async {
        let to = Calendar.current.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        days = (try? await model.api.calendar(from: Self.key(weekStart), to: Self.key(to), mine: mine))?.days ?? []
    }

    // MARK: Datoer

    static func monday(of date: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        return cal.startOfDay(for: start)
    }

    static func key(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func date(_ key: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

    private static func formatted(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.setLocalizedDateFormatFromTemplate(format)
        let text = f.string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func monthTitle(_ date: Date) -> String { formatted(date, "MMMMyyyy") }
    static func weekday(_ date: Date) -> String { formatted(date, "EEE").replacingOccurrences(of: ".", with: "") }
    static func longDay(_ date: Date) -> String { formatted(date, "EEEEdMMMM") }
}

extension ArrShow {
    /// En serie fra kalenderen (Sonarr) til «Be om»-arket, når bare tvdb-id og tittel er kjent.
    static func placeholder(tvdbId: Int, title: String, posterUrl: String?) -> ArrShow? {
        let json: [String: Any] = ["tvdbId": tvdbId, "title": title, "posterUrl": posterUrl ?? NSNull(), "status": "notRequested"]
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(ArrShow.self, from: data)
    }
}

// MARK: - Søk og last ned

struct MacRequestPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @AppStorage("skjold.requestKind") private var kind = "movie"
    @State private var query = ""
    @State private var movies: [ArrMovie] = []
    @State private var shows: [ArrShow] = []
    @State private var searching = false
    @State private var error: String?
    @State private var target: ArrRequestTarget?
    @State private var statusOverride: [String: ArrStatus] = [:]
    @FocusState private var focused: Bool
    private var size = MacPosterSize()

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MacPageHeader(title: "Søk og last ned", tabs: [("movie", "Filmer"), ("show", "Serier")], selected: kind,
                              onTab: { kind = $0 })
                if !model.arrEnabled {
                    WebEmptyState(systemImage: "icloud.and.arrow.down", title: "Sonarr og Radarr er ikke satt opp",
                                  message: "Koble til Sonarr (serier) og Radarr (filmer) under Administrer server › Nedlastere.") {
                        Button("Åpne innstillingene") { router.go(.settings(.nedlastere)) }.buttonStyle(.webPrimary)
                    }
                } else {
                    searchField.padding(.horizontal, WebUI.gutter)
                    results
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .task(id: "\(kind)-\(query)") { await search() }
        .sheet(item: $target) { target in
            MacArrRequestSheet(target: target) { status in statusOverride[target.id] = status }
                .environment(model)
                .environment(router)
        }
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(WebUI.text2)
            TextField("", text: $query, prompt: Text(kind == "movie" ? "Søk etter filmer …" : "Søk etter serier …").foregroundStyle(WebUI.text3))
                .textFieldStyle(.plain)
                .font(.web(WebUI.fsHeadline))
                .focused($focused)
            if searching { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: 720)
        .frame(height: 48)
        .background(Capsule().fill(WebUI.surface2))
        .overlay(Capsule().strokeBorder(focused ? WebUI.accent : WebUI.lineStrong, lineWidth: 1))
        .onAppear { focused = true }
    }

    @ViewBuilder
    private var results: some View {
        let list: [ArrRequestTarget] = kind == "movie" ? movies.map { .movie($0) } : shows.map { .show($0) }
        if query.trimmingCharacters(in: .whitespaces).count < 2 {
            WebEmptyState(systemImage: "icloud.and.arrow.down", title: "Finn noe å se",
                          message: "Søk etter en film eller serie som ikke finnes i biblioteket, og trykk «\(model.requestVerb)».")
        } else if let error {
            WebErrorState(message: error) { Task { await search() } }
        } else if list.isEmpty && !searching {
            WebEmptyState(systemImage: "magnifyingglass", title: "Ingen treff", message: "Prøv et annet navn eller sjekk stavemåten.")
        } else {
            MacPosterGrid(minWidth: size.width) {
                ForEach(list) { t in card(t) }
            }
            .padding(.horizontal, WebUI.gutter)
        }
    }

    private func card(_ t: ArrRequestTarget) -> some View {
        let (title, year, poster, baseStatus, libraryId): (String, Int?, String?, ArrStatus, String?) = {
            switch t {
            case .movie(let m): return (m.title, m.year, m.posterUrl, m.status, m.libraryItemId)
            case .show(let s): return (s.title, s.year, s.posterUrl, s.status, s.libraryItemId)
            }
        }()
        let status = statusOverride[t.id] ?? baseStatus
        return VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay { MacArtwork(url: model.api.imageURL(poster, width: 342), title: title) }
                .overlay(alignment: .topLeading) {
                    if status != .notRequested && status != .unknown {
                        WebQualityBadge(text: status.label).padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous))
            Text(title).font(.web(WebUI.fsBody, .medium)).lineLimit(1)
            if let year { Text(String(year)).font(.web(WebUI.fsControl)).foregroundStyle(WebUI.text2) }
            if let libraryId, !libraryId.isEmpty {
                Button("Åpne") { router.go(.item(libraryId)) }.buttonStyle(WebButtonStyle(height: 32))
            } else if status.canRequest && model.canRequestDownloads {
                Button(model.requestVerb) { target = t }.buttonStyle(WebButtonStyle(kind: .primary, height: 32))
            }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            movies = []
            shows = []
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        do {
            let r = try await model.api.arrSearch(q, type: kind)
            movies = r.movies
            shows = r.shows
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Se sammen

struct MacPartyPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacPageHeader(title: "Se sammen", subtitle: "Se film og serier sammen med andre, synkronisert")
                .padding(.top, 8)
            PartyScreen()
        }
    }
}

// MARK: - Direkte-TV

struct MacLiveTVPage: View {
    @Environment(AppModel.self) private var model
    @State private var channels: [MacLiveChannel]?
    @State private var playing: MacLiveChannel?
    /// «Kanaler» eller «Opptak»
    @State private var view = "now"
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPageHeader(title: "Direkte-TV", subtitle: model.serverInfo?.name ?? "Skjold",
                              tabs: [("now", "Kanaler"), ("rec", "Opptak")], selected: view, onTab: { view = $0 })
                if let notice {
                    Text(notice).font(.web(WebUI.fsControl)).foregroundStyle(WebUI.text2).padding(.horizontal, WebUI.gutter)
                }
                if view == "rec" {
                    AnyView(MacRecordingsView())
                } else if let channels {
                    if channels.isEmpty {
                        WebEmptyState(systemImage: "tv", title: "Ingen kanaler", message: "Legg til kanaler under Administrer server › Direkte-TV.")
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 16) {
                            ForEach(channels) { channel in
                                MacChannelCard(channel: channel, onRecord: { series in record(channel, series: series) }) { playing = channel }
                            }
                        }
                        .padding(.horizontal, WebUI.gutter)
                    }
                } else {
                    WebLoader()
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .task {
            while !Task.isCancelled {
                channels = (try? await model.api.macLiveChannels()) ?? channels ?? []
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .sheet(item: $playing) { channel in
            MacLivePlayerSheet(channel: channel).environment(model)
        }
    }

    /// «Ta opp dette programmet» / «Ta opp serien» for programmet som går nå på kanalen.
    private func record(_ channel: MacLiveChannel, series: Bool) {
        guard let id = channel.now?.id, let title = channel.now?.title else { return }
        Task {
            do {
                _ = try await model.api.macRecord(programId: id, series: series)
                notice = series ? "«\(title)» tas opp som serie (bare nye episoder)." : "«\(title)» tas opp."
                channels = (try? await model.api.macLiveChannels()) ?? channels
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}

private struct MacChannelCard: View {
    @Environment(AppModel.self) private var model
    let channel: MacLiveChannel
    var onRecord: ((Bool) -> Void)? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                MacChannelLogo(channel: channel, width: 84, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let number = channel.number { Text("\(number)").font(.webMono(WebUI.fsSmall)).foregroundStyle(WebUI.text3) }
                        Text(channel.name).font(.web(WebUI.fsBody, .semibold))
                        if channel.now?.recordingNow == true {
                            MacRecPulse().help("Tas opp nå")
                        } else if channel.now?.recording != nil {
                            Circle().fill(MacRecordingFormat.red).frame(width: 8, height: 8).help("Planlagt opptak")
                        }
                    }
                    Text(channel.now?.title ?? "Ingen programinformasjon")
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.text2)
                        .lineLimit(1)
                    if let progress = nowProgress {
                        ProgressView(value: progress).tint(WebUI.accent)
                    }
                    if let next = channel.next?.title {
                        Text("Neste: \(next)").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(hovering ? WebUI.surface3 : WebUI.surface2))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(hovering ? WebUI.accent : WebUI.line, lineWidth: hovering ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .macWebContextMenu {
            if let onRecord, canRecord {
                MacMenuItem("Ta opp dette programmet", systemImage: "record.circle") { onRecord(false) }
                MacMenuItem("Ta opp serien", systemImage: "square.stack") { onRecord(true) }
            }
        }
    }

    private var canRecord: Bool {
        guard let now = channel.now, now.id != nil, now.placeholder != true, now.recording == nil, model.user?.isKid != true else { return false }
        return true
    }

    private var nowProgress: Double? {
        guard let start = channel.now?.start.flatMap(MacRelative.parse), let end = channel.now?.end.flatMap(MacRelative.parse),
              end > start else { return nil }
        return min(1, max(0, Date().timeIntervalSince(start) / end.timeIntervalSince(start)))
    }
}

/// Kanalbrikken: kanalens egen logo på bakgrunnen serveren har valgt (lys brikke, kanalfargen eller logoens egen
/// bakgrunn, så lyse logoer er lesbare), ellers kanalnavnet på kanalfargen – samme regel som web.
struct MacChannelLogo: View {
    @Environment(AppModel.self) private var model
    let channel: MacLiveChannel
    var width: CGFloat = 84
    var height: CGFloat = 60

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                .fill(logoURL != nil ? Self.color(channel.logoBackground) ?? WebUI.surface3 : Self.color(channel.color) ?? WebUI.surface3)
            if let url = logoURL {
                RemoteImage(url: url, contentMode: .fit, placeholderSymbol: nil).padding(height * 0.14)
            } else {
                Text(channel.name).font(.web(WebUI.fsBody, .bold)).foregroundStyle(.white).minimumScaleFactor(0.6).padding(6)
            }
        }
        .frame(width: width, height: height)
        .accessibilityLabel(channel.name)
    }

    private var logoURL: URL? {
        guard let logo = channel.logoUrl else { return nil }
        return model.api.imageURL(logo, width: 160)
    }

    static func color(_ hex: String?) -> Color? {
        guard let hex, let value = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) else { return nil }
        return Color(macHex: value)
    }
}

private struct MacLivePlayback: Decodable {
    var sessionId: String?
    var url: String
    /// "direct" = kringkasterens HLS via Skjold (uten omkoding); "remux"/"transcode" = Jellyfin
    var method: String?
}
private struct MacLivePlayBody: Encodable {
    var quality: String
    var direct: Bool?
    var fallbackReason: String?
}

/// Direkte-TV i et eget ark med systemets spiller. Kanaler med H.264 + AAC spilles direkte via Skjold (AVPlayer klarer
/// AES-128 og MPEG-TS selv); feiler det, eller kommer det ikke bilde innen 8 s, åpner Jellyfin strømmen som før.
private struct MacLivePlayerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let channel: MacLiveChannel
    @State private var player: AVPlayer?
    @State private var sessionId: String?
    @State private var error: String?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            if let player {
                VideoPlayer(player: player)
            } else if let error {
                Text(error).foregroundStyle(.white).padding()
            } else {
                ProgressView().tint(.white)
            }
            WebIconButton(systemImage: "xmark", label: "Lukk", size: 36, iconSize: 14) { dismiss() }
                .padding(12)
        }
        .frame(minWidth: 960, minHeight: 540)
        .task {
            // Bare én avspilling: en film eller episode i minispilleren stoppes (posisjonen lagres).
            MacPlayerHost.shared.close()
            do {
                let first = try await open(direct: true, fallbackReason: nil)
                guard first.method == "direct" else { return }
                // Direkte via Skjold: bilde innen 8 s, ellers Jellyfin
                if let reason = await waitForPicture(), !Task.isCancelled {
                    player?.pause()
                    player = nil
                    _ = try await open(direct: false, fallbackReason: reason)
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onDisappear {
            player?.pause()
            if let sessionId {
                let api = model.api
                Task { try? await api.stopHLS(sessionId) }
            }
        }
    }

    /// Starter kanalen: `direct` = direkte via Skjold når kanalen kan det, ellers Jellyfin (med grunnen til at
    /// direkte avspilling feilet, så den står i serverloggen).
    private func open(direct: Bool, fallbackReason: String?) async throws -> MacLivePlayback {
        let playback: MacLivePlayback = try await model.api.send(
            "POST", "/api/livetv/channels/\(APIClient.pathComponent(channel.id))/playback",
            body: MacLivePlayBody(quality: model.preferredQuality, direct: direct, fallbackReason: fallbackReason))
        sessionId = playback.sessionId
        if let url = model.api.mediaURL(playback.url) {
            let p = AVPlayer(url: url)
            p.play()
            player = p
        }
        return playback
    }

    /// nil når bildet kom; ellers grunnen (spilleren feilet, eller ikke noe bilde etter 8 s).
    private func waitForPicture() async -> String? {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if Task.isCancelled { return nil }
            guard let item = player?.currentItem else { return "ingen spiller" }
            if item.status == .failed {
                return "AVPlayer: \(item.error?.localizedDescription ?? "ukjent feil")"
            }
            if item.status == .readyToPlay, item.presentationSize != .zero { return nil }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return "ingen bilde etter 8 s"
    }
}

// MARK: - Gratis filmer

struct MacFreeFilmsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacPageHeader(title: "Gratis filmer", subtitle: "Offentlig eiendom og Creative Commons")
                .padding(.top, 8)
            WebEmptyState(systemImage: "film.stack", title: "Gratis filmer åpnes i nettleseren",
                          message: "Filmene fra Internet Archive, YouTube, Blender og Wikimedia Commons spilles av i Skjold på nettet.") {
                Button("Åpne Gratis filmer") {
                    if let url = model.api.url("/gratis") { openURL(url) }
                }
                .buttonStyle(.webPrimary)
            }
            Spacer()
        }
    }
}
#endif
