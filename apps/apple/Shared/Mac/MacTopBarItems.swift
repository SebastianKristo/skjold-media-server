#if os(macOS)
import SwiftUI
import AppKit

// Delene i toppfeltet til høyre for logoen: søkekapselen med «Topp treff» (SearchDropdown.tsx), aktivitet, «Spill av
// på», appvelgeren og kontomenyen (AppShell.tsx).

// MARK: - Søk

struct MacSearchAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Et treff i «Topp treff»: en tittel eller en person.
enum MacSearchHit: Identifiable, Hashable {
    case item(ItemSummary)
    case person(Person)

    var id: String {
        switch self {
        case .item(let item): "i" + item.id
        case .person(let person): "p" + person.id
        }
    }

    /// Hvor godt et navn passer søket: likt 4, starter med 3, et ord starter med 2, inneholder 1.
    static func score(_ name: String, _ query: String) -> Double {
        func fold(_ s: String) -> String {
            s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "nb_NO"))
                .replacingOccurrences(of: "'", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        let n = fold(name), q = fold(query)
        guard !q.isEmpty else { return 0 }
        if n == q { return 4 }
        if n.hasPrefix(q) { return 3 }
        let words = n.split(whereSeparator: { " :–-".contains($0) })
        if words.contains(where: { $0.hasPrefix(q) }) { return 2 }
        return n.contains(q) ? 1 : 0
    }

    /// Filmer og serier før episoder, personer etter hvor godt navnet passer (høyst åtte).
    static func top(_ r: SearchResults, query q: String) -> [MacSearchHit] {
        var scored: [(MacSearchHit, Double)] = []
        scored += r.movies.map { (MacSearchHit.item($0), score($0.title, q) + 0.3) }
        scored += r.shows.map { (MacSearchHit.item($0), score($0.title, q) + 0.35) }
        scored += r.episodes.map { (MacSearchHit.item($0), max(score($0.title, q), score($0.showTitle ?? "", q)) - 0.2) }
        scored += r.people.map { (MacSearchHit.person($0), score($0.name, q)) }
        let ordered = scored.enumerated().sorted { a, b in
            a.element.1 != b.element.1 ? a.element.1 > b.element.1 : a.offset < b.offset
        }
        return Array(ordered.map { $0.element.0 }.prefix(8))
    }
}

/// Tilstanden til søkelisten under feltet (delt mellom feltet og listen).
@MainActor
@Observable
final class MacSearchState {
    var open = false
    var active = -1
    var hits: [MacSearchHit] = []
    var loadedQuery = ""
}

struct MacTopSearch: View {
    @Environment(MacRouter.self) private var router
    @Environment(MacSearchState.self) private var search
    @FocusState private var focused: Bool
    @State private var hovering = false

    var body: some View {
        @Bindable var router = router
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(focused ? Color.white : Color.white.opacity(0.6))
            TextField("Søk", text: $router.searchText, prompt: Text("Søk").foregroundStyle(Color.white.opacity(0.5)))
                .textFieldStyle(.plain)
                .font(.web(WebUI.fsBody))
                .foregroundStyle(WebUI.text)
                .focused($focused)
                .padding(.horizontal, 12)
                .onSubmit(submit)
                .onKeyPress(.downArrow) {
                    guard showsDrop else { return .ignored }
                    search.active = min(search.hits.count - 1, search.active + 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard showsDrop else { return .ignored }
                    search.active = max(-1, search.active - 1)
                    return .handled
                }
                .onExitCommand {
                    if showsDrop {
                        search.open = false
                    } else {
                        router.searchText = ""
                        focused = false
                    }
                }
                .accessibilityLabel("Søk i filmer, serier og personer")
            if router.searchText.isEmpty {
                Text("⌘K")
                    .font(.webMono(WebUI.fsLabel))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: WebUI.rSM).strokeBorder(WebUI.lineStrong, lineWidth: 1))
                    .opacity(focused ? 0 : 1)
            } else {
                tool("slider.horizontal.3", "Alle resultater og filtre") {
                    search.open = false
                    router.go(.search(router.searchText))
                }
                tool("xmark", "Tøm søket") {
                    router.searchText = ""
                    focused = true
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 40)
        .background(Capsule().fill(focused ? Color(macHex: 0x0F0F10) : Color.black.opacity(0.42)))
        .overlay(Capsule().strokeBorder(focused ? WebUI.accent : (hovering ? WebUI.lineStrong : WebUI.line), lineWidth: 1))
        .overlay(Capsule().stroke(WebUI.accentSoft, lineWidth: 3).padding(-2).opacity(focused ? 1 : 0))
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .onHover { hovering = $0 }
        .anchorPreference(key: MacSearchAnchorKey.self, value: .bounds) { $0 }
        .background {
            Button("Søk") {
                focused = true
            }
            .keyboardShortcut("k", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
        .onChange(of: router.searchText) { _, text in
            search.active = -1
            if isOnSearchPage {
                router.replace(.search(text))
            } else {
                search.open = focused
            }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                if !isOnSearchPage { search.open = true }
            } else {
                // La et klikk i listen bli ferdig før den lukkes.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    if !focused { search.open = false }
                }
            }
        }
        .onChange(of: router.current) { _, route in
            search.open = false
            if case .search(let text) = route {
                if router.searchText != text { router.searchText = text }
            } else if !focused {
                router.searchText = ""
            }
        }
    }

    private var isOnSearchPage: Bool {
        if case .search = router.current { return true }
        return false
    }

    private var showsDrop: Bool {
        search.open && !isOnSearchPage && router.searchText.trimmingCharacters(in: .whitespaces).count >= 2
    }

    private func submit() {
        if showsDrop, search.active >= 0, search.active < search.hits.count {
            open(search.hits[search.active])
            return
        }
        search.open = false
        router.go(.search(router.searchText.trimmingCharacters(in: .whitespaces)))
    }

    private func open(_ hit: MacSearchHit) {
        search.open = false
        focused = false
        switch hit {
        case .item(let item): router.go(.item(item.id))
        case .person(let person): router.go(.person(person.id))
        }
    }

    private func tool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .skjoldPlainButton()
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Legger «Topp treff» rett under søkefeltet, over alt annet i vinduet.
struct MacSearchDropdownHost: View {
    @Environment(MacRouter.self) private var router
    @Environment(MacSearchState.self) private var search
    let anchor: Anchor<CGRect>?

    var body: some View {
        GeometryReader { proxy in
            if let anchor, visible {
                let rect = proxy[anchor]
                MacSearchDropdown(query: query)
                    .frame(width: max(rect.width, 420))
                    .offset(x: rect.minX, y: rect.maxY + 8)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: visible)
    }

    private var query: String { router.searchText.trimmingCharacters(in: .whitespaces) }

    private var visible: Bool {
        if case .search = router.current { return false }
        return search.open && query.count >= 2
    }
}

struct MacSearchDropdown: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(MacSearchState.self) private var search
    @Environment(MacShellData.self) private var data
    let query: String
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Topp treff for «\(query)»")
                .font(.web(WebUI.fsSmall, .semibold))
                .foregroundStyle(WebUI.text2)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
            if search.hits.isEmpty || search.loadedQuery != query {
                Text(loading || search.loadedQuery != query ? "Søker …" : "Ingen treff.")
                    .font(.web(WebUI.fsControl))
                    .foregroundStyle(WebUI.text2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(search.hits.enumerated()), id: \.element.id) { index, hit in
                            MacSearchHitRow(hit: hit, active: index == search.active, libraryName: libraryName(for: hit)) {
                                pick(hit)
                            } onPlay: {
                                if case .item(let item) = hit { MacPlayback.play(item, model: model) }
                                search.open = false
                            }
                            .onHover { if $0 { search.active = index } }
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(maxHeight: 440)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(WebUI.line)
            Button {
                search.open = false
                router.go(.search(query))
            } label: {
                HStack {
                    Text("Vis flere resultater")
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .font(.web(WebUI.fsControl, .medium))
                .foregroundStyle(WebUI.text)
                .padding(.horizontal, 16)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
        }
        .webPopSurface()
        .task(id: query) { await load() }
    }

    private func load() async {
        guard query.count >= 2 else { return }
        loading = true
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        if let result = try? await model.api.search(query), !Task.isCancelled {
            search.hits = MacSearchHit.top(result, query: query)
            search.loadedQuery = query
            search.active = -1
        }
        loading = false
    }

    private func pick(_ hit: MacSearchHit) {
        search.open = false
        switch hit {
        case .item(let item): router.go(.item(item.id))
        case .person(let person): router.go(.person(person.id))
        }
    }

    private func libraryName(for hit: MacSearchHit) -> String? {
        guard case .item(let item) = hit else { return nil }
        let list = data.libraries(of: item.type == .movie ? .movies : .shows)
        return list.count == 1 ? list[0].name : nil
    }
}

private struct MacSearchHitRow: View {
    @Environment(AppModel.self) private var model
    let hit: MacSearchHit
    let active: Bool
    let libraryName: String?
    let onPick: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPick) {
                HStack(spacing: 12) {
                    art
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.web(WebUI.fsControl, .semibold))
                            .foregroundStyle(WebUI.text)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.web(WebUI.fsSmall))
                            .foregroundStyle(WebUI.text2)
                            .lineLimit(1)
                        if let libraryName {
                            Text(libraryName)
                                .font(.web(WebUI.fsCaption).italic())
                                .foregroundStyle(WebUI.text3)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            if case .item = hit, active {
                Button(action: onPlay) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(WebUI.accentContrast)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(WebUI.accent))
                }
                .buttonStyle(PressScaleStyle())
                .help("Spill av")
                .accessibilityLabel("Spill av \(title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(active ? WebUI.fillHover : .clear))
    }

    @ViewBuilder
    private var art: some View {
        switch hit {
        case .person(let person):
            MacPortrait(name: person.name, url: model.api.imageURL(person.profileUrl, width: 120))
                .frame(width: 44, height: 44)
        case .item(let item):
            let wide = item.type == .episode
            MacArtwork(url: model.api.imageURL(wide ? (item.thumbUrl ?? item.posterUrl) : item.posterUrl, width: 160),
                       title: item.title, cornerRadius: 6)
                .frame(width: wide ? 78 : 40, height: wide ? 44 : 60)
        }
    }

    private var title: String {
        switch hit {
        case .item(let item): item.title
        case .person(let person): person.name
        }
    }

    private var subtitle: String {
        switch hit {
        case .person(let person): return person.knownFor ?? "Person"
        case .item(let item):
            if item.type == .episode {
                return [item.showTitle, Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber)]
                    .compactMap { $0 }.joined(separator: " · ")
            }
            let kind: String = switch item.type {
            case .movie: "Film"
            case .show: "Serie"
            case .season: "Sesong"
            default: ""
            }
            return [kind, item.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

// MARK: - Aktivitet

struct MacActivityButton: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var open = false
    @State private var busy = 0

    var body: some View {
        WebIconButton(systemImage: "waveform.path.ecg", label: "Aktivitet", iconSize: 18, isOn: false) { open.toggle() }
            .overlay(alignment: .topTrailing) {
                if busy > 0 {
                    Circle()
                        .fill(WebUI.accent)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(WebUI.topbar, lineWidth: 2))
                        .offset(x: -8, y: 8)
                        .accessibilityLabel("\(busy) aktive")
                }
            }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                MacActivityPanel { open = false }
                    .environment(model)
                    .presentationBackground(WebUI.surfacePop)
            }
            // «Skann bibliotekfiler» i bibliotekmenyen øker `activityPoke`: da spør den med en gang (pokeActivity på web).
            .task(id: router.activityPoke) {
                while !Task.isCancelled {
                    let api = model.api
                    async let tasks = try? api.macTasks()
                    async let sessions = try? api.macSessions()
                    let (t, s) = await (tasks, sessions)
                    busy = (t ?? []).filter(\.isRunning).count + (s ?? []).filter { $0.active != false }.count
                    try? await Task.sleep(for: .seconds(20))
                }
            }
    }
}

private struct MacActivityPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let close: () -> Void
    @State private var tasks: [MacTask]?
    @State private var sessions: [MacPlaybackSession]?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            head("Spilles nå")
            if let sessions {
                let playing = sessions.filter { $0.active != false }
                if playing.isEmpty { empty("Ingen avspillinger akkurat nå.") }
                ForEach(playing) { s in
                    row("play.fill", s.title ?? "Ukjent", [s.user, s.device, s.methodLabel].compactMap { $0 }.joined(separator: " · "))
                }
            } else {
                ProgressView().controlSize(.small).padding(12)
            }
            head("Oppgaver")
            if let tasks {
                if tasks.isEmpty { empty("Ingen oppgaver.") }
                ForEach(tasks.prefix(6)) { t in
                    VStack(alignment: .leading, spacing: 4) {
                        row(t.status == "running" ? "arrow.clockwise" : t.status == "failed" ? "info.circle" : "checkmark",
                            t.title, t.statusLabel + (t.status == "running" ? " · \(Int(t.progress * 100)) %" : ""))
                        if t.status == "running" {
                            ProgressView(value: min(max(t.progress, 0), 1))
                                .tint(WebUI.accent)
                                .padding(.leading, 38)
                                .padding(.trailing, 12)
                        }
                    }
                }
            } else {
                ProgressView().controlSize(.small).padding(12)
            }
            Divider().padding(.top, 6)
            Button {
                if let url = model.api.url("/settings/status/aktivitet") { openURL(url) }
                close()
            } label: {
                Text("Vis alle oppgaver")
                    .font(.web(WebUI.fsControl, .medium))
                    .foregroundStyle(WebUI.accent)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .skjoldPlainButton()
        }
        .padding(8)
        .frame(width: 340)
        .task {
            while !Task.isCancelled {
                let api = model.api
                async let t = try? api.macTasks()
                async let s = try? api.macSessions()
                let (tt, ss) = await (t, s)
                tasks = tt ?? tasks ?? []
                sessions = ss ?? sessions ?? []
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func head(_ text: String) -> some View {
        Text(text)
            .font(.webMono(WebUI.fsLabel))
            .tracking(1.4)
            .textCase(.uppercase)
            .foregroundStyle(WebUI.text3)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 2)
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.web(WebUI.fsSmall))
            .foregroundStyle(WebUI.text2)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }

    private func row(_ symbol: String, _ title: String, _ sub: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WebUI.text2)
                .frame(width: 14)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.web(WebUI.fsControl, .medium)).lineLimit(1)
                Text(sub).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

// MARK: - Spill av på

struct MacCastButton: View {
    @State private var open = false

    var body: some View {
        WebIconButton(systemImage: "airplayvideo", label: "Spill av på", iconSize: 18) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SPILL AV PÅ")
                        .font(.webMono(WebUI.fsLabel))
                        .tracking(1.4)
                        .foregroundStyle(WebUI.text3)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                    castRow("desktopcomputer", "Denne Macen", nil, current: true)
                    castRow("airplayvideo", "AirPlay", "Start avspilling og velg AirPlay i spilleren", current: false)
                }
                .padding(8)
                .frame(width: 320)
                .presentationBackground(WebUI.surfacePop)
            }
    }

    private func castRow(_ symbol: String, _ title: String, _ sub: String?, current: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(WebUI.text2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.web(WebUI.fsControl, .medium))
                if let sub { Text(sub).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2) }
            }
            Spacer()
            if current { Image(systemName: "checkmark").foregroundStyle(WebUI.accent) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: WebUI.rSM).fill(current ? WebUI.fill : .clear))
    }
}

// MARK: - Appvelgeren («Skjold-tjenestene»)

struct MacAppSwitcherButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        WebIconButton(systemImage: "circle.grid.3x3", label: "Skjold-tjenestene", iconSize: 17) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                MacAppSwitcherPanel { open = false }
                    .environment(model)
                    .presentationBackground(WebUI.surfacePop)
            }
    }
}

private struct MacAppSwitcherPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let close: () -> Void
    @State private var response: MacAppsResponse?
    @State private var failed = false

    private static let standard: [(String, String)] = [
        ("media", "Media"), ("musikk", "Musikk"), ("bilder", "Bilder"), ("drive", "Drive"), ("kontor", "Kontor"),
        ("notat", "Notat"), ("skriv", "Skriv"), ("stack", "Stack"), ("backup", "Backup"), ("lab", "Lab"), ("kalender", "Kalender"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Skjold-tjenestene").font(.web(WebUI.fsBody, .semibold))
                Text(response?.cloud_url != nil ? "Åpnes gjennom Skjold Cloud" : (response == nil && !failed ? "Henter …" : "Standardlisten"))
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text2)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 8), count: 3), spacing: 12) {
                ForEach(apps, id: \.id) { app in
                    Button {
                        if let raw = app.url, let url = URL(string: raw) {
                            openURL(url)
                            close()
                        }
                    } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(color(app.color))
                                .frame(width: 48, height: 48)
                                .overlay {
                                    Text(String((app.name ?? app.id).prefix(1)).uppercased())
                                        .font(.custom("Sora-SemiBold", fixedSize: 20))
                                        .foregroundStyle(.white)
                                }
                                .overlay {
                                    if app.her == true {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(WebUI.accent, lineWidth: 2)
                                    }
                                }
                            Text(app.name ?? app.id)
                                .font(.web(WebUI.fsSmall))
                                .lineLimit(1)
                        }
                        .frame(width: 84)
                        .opacity(app.url == nil && app.her != true ? 0.45 : 1)
                    }
                    .skjoldPlainButton()
                    .disabled(app.url == nil)
                    .help(app.description ?? (app.name ?? app.id))
                }
            }
            if response?.cloud_url == nil {
                Text("Koble serveren til Skjold Cloud for å åpne de andre tjenestene herfra.")
                    .font(.web(WebUI.fsCaption))
                    .foregroundStyle(WebUI.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 300)
        .task {
            do { response = try await model.api.macApps() } catch { failed = true }
        }
    }

    private var apps: [MacAppsResponse.App] {
        if let list = response?.apps, !list.isEmpty { return list }
        return Self.standard.map { MacAppsResponse.App(id: $0.0, name: $0.1, color: nil, url: nil, description: nil, her: $0.0 == "media") }
    }

    private func color(_ hex: String?) -> Color {
        guard let hex, let value = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) else { return WebUI.surface3 }
        return Color(macHex: value)
    }
}

// MARK: - Kontomenyen

struct MacAccountButton: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var open = false
    @State private var hovering = false
    @State private var newCount = 0
    private static let seenKey = "skjold.newItemsSeenAt"

    var body: some View {
        Button {
            open.toggle()
            markSeen()
        } label: {
            HStack(spacing: 4) {
                CurrentProfileAvatar(size: 32)
                    .overlay(alignment: .topTrailing) {
                        if newCount > 0 {
                            Text(newCount > 99 ? "99+" : "\(newCount)")
                                .font(.webMono(WebUI.fsLabel))
                                .foregroundStyle(WebUI.accentContrast)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(RoundedRectangle(cornerRadius: WebUI.rSM).fill(WebUI.accent))
                                .offset(x: 7, y: -4)
                        }
                    }
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(hovering || open ? 1 : 0.7))
            }
            .padding(.leading, 4)
            .padding(.trailing, 6)
            .frame(height: 44)
            .background(Capsule().fill(hovering || open ? WebUI.fill : .clear))
            .contentShape(Capsule())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
        .help("Konto")
        .accessibilityLabel("Konto: \(model.user?.displayName ?? "")")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            MacMenuPanel(heading: heading, items: items) { open = false }
                .presentationBackground(WebUI.surfacePop)
        }
        .task { await countNew() }
    }

    private var heading: String {
        let name = model.user?.displayName ?? ""
        return newCount > 0 ? "\(name) · \(newCount) nye titler" : name
    }

    private var items: [MacMenuEntry] {
        var list: [MacMenuEntry] = []
        if model.profilesEnabled {
            list.append(.item("Bytt profil", "person.2", action: { model.showProfilePicker = true }))
        }
        list.append(.item("Innstillinger", "gearshape", action: { router.go(.settings(.konto)) }))
        if model.isAdmin {
            list.append(.item("Administrer server", "shield", action: { router.go(.settings(.server)) }))
        }
        list.append(.item("Koble til en enhet", "link", action: { model.linkRequest = LinkRequest(code: nil) }))
        list.append(.separator)
        list.append(.item("Logg ut", "rectangle.portrait.and.arrow.right", danger: true, action: { Task { await model.logout() } }))
        return list
    }

    private func markSeen() {
        UserDefaults.standard.set(ISO8601DateFormatter().string(from: Date()), forKey: Self.seenKey)
        newCount = 0
    }

    /// Titler lagt til siden kontomenyen sist ble åpnet (merket på avataren, som på web).
    private func countNew() async {
        guard let since = UserDefaults.standard.string(forKey: Self.seenKey) else {
            markSeen()
            return
        }
        var query = MacItemQuery()
        query.types = ["movie", "show"]
        query.sort = "added"
        query.order = "desc"
        query.limit = 100
        if let page = try? await model.api.macItems(query) {
            newCount = page.items.filter { ($0.addedAt ?? "") > since }.count
        }
    }
}

/// En rad i en meny i webstil (`Menu.tsx`).
enum MacMenuEntry {
    case item(String, String, danger: Bool = false, checked: Bool = false, action: () -> Void)
    case separator
}

struct MacMenuPanel: View {
    var heading: String?
    let items: [MacMenuEntry]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let heading, !heading.isEmpty {
                Text(heading)
                    .font(.web(WebUI.fsSmall, .semibold))
                    .foregroundStyle(WebUI.text2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                switch entry {
                case .separator:
                    Divider().padding(.vertical, 4)
                case .item(let title, let symbol, let danger, let checked, let action):
                    MacMenuRow(title: title, systemImage: symbol, danger: danger, checked: checked) {
                        close()
                        action()
                    }
                }
            }
        }
        .padding(6)
        .frame(minWidth: 240)
    }
}

struct MacMenuRow: View {
    let title: String
    let systemImage: String
    var danger = false
    var checked = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                    .frame(width: 18)
                Text(title)
                    .font(.web(WebUI.fsControl))
                Spacer(minLength: 12)
                if checked { Image(systemName: "checkmark").foregroundStyle(WebUI.accent) }
            }
            .foregroundStyle(danger ? WebUI.danger : WebUI.text)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(hovering ? WebUI.fillHover : .clear))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
    }
}
#endif
