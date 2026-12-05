#if os(macOS)
import SwiftUI
import AVFoundation

// Temamusikken, vurderingen, undertekstene og «Legg til i samling» på Mac (som ThemeMusic.tsx, RatingDialog.tsx,
// SubtitlesDialog.tsx og CollectionPicker.tsx på web).

// MARK: - Temamusikk

/// Serien eller filmen sin temasang lavt i bakgrunnen på detaljsiden. Toner inn på 1,5 s og ut på 1 s, og fortsetter
/// når du går mellom serien, sesongene og episodene (samme eier). Stopper når en video starter.
@MainActor
@Observable
final class MacThemeMusic {
    static let shared = MacThemeMusic()

    /// Innstillinger › Avspilling › Temamusikk (av/på og lydnivå).
    static let enabledKey = "skjold.themeMusic"
    static let volumeKey = "skjold.themeMusicVolume"
    private static let mutedKey = "skjold.themeMuted"

    private(set) var owner: String?
    private(set) var muted: Bool = UserDefaults.standard.bool(forKey: "skjold.themeMuted")
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    private var level: Float {
        switch UserDefaults.standard.string(forKey: Self.volumeKey) {
        case "low": 0.15
        case "high": 0.5
        default: 0.3
        }
    }

    /// Høyttalerknappen vises når sangen til denne siden spiller (eller er dempet).
    func available(for ownerId: String?) -> Bool {
        guard let owner, player != nil else { return false }
        return ownerId == nil || ownerId == owner
    }

    func want(itemId: String, api: APIClient) async {
        // Ikke mens en video spilles (også i minispilleren nede i hjørnet).
        guard enabled, MacPlayerHost.shared.session == nil else { return }
        guard let info = try? await api.macTheme(itemId), info.available,
              let path = info.url, let ownerId = info.ownerId, let url = api.mediaURL(path) else {
            return
        }
        guard MacPlayerHost.shared.session == nil else { return }
        if owner == ownerId, let player {
            if !muted { player.play() }
            fade(to: muted ? 0 : level, over: 0.75)
            return
        }
        stop()
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        player.actionAtItemEnd = .pause
        self.player = player
        owner = ownerId
        if !muted {
            player.play()
            fade(to: level, over: 1.5)
        }
    }

    /// Siden lukkes eller en video starter: ton ut (eller stopp med en gang).
    func release(fade: Bool) {
        guard player != nil else { return }
        if fade {
            self.fade(to: 0, over: 1.0) { [weak self] in self?.stop() }
        } else {
            stop()
        }
    }

    func toggleMute() {
        muted.toggle()
        UserDefaults.standard.set(muted, forKey: Self.mutedKey)
        guard let player else { return }
        if muted {
            fade(to: 0, over: 0.4) { player.pause() }
        } else {
            player.play()
            fade(to: level, over: 0.8)
        }
    }

    private func stop() {
        fadeTask?.cancel()
        fadeTask = nil
        player?.pause()
        player = nil
        owner = nil
    }

    private func fade(to target: Float, over seconds: Double, then done: (@MainActor () -> Void)? = nil) {
        fadeTask?.cancel()
        guard let player else { return }
        let start = player.volume
        let steps = max(1, Int(seconds / 0.05))
        fadeTask = Task { @MainActor in
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                player.volume = start + (target - start) * Float(step) / Float(steps)
            }
            done?()
        }
    }
}

// MARK: - Vurdering

struct MacRatingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemId: String
    let title: String
    let rating: Int?
    let onSaved: (Int?) -> Void
    @State private var stars = 0
    @State private var hover = 0
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Gi vurdering").font(.web(WebUI.fsSubtitle, .bold))
                Text(title).font(.web(WebUI.fsBody)).foregroundStyle(WebUI.text2).lineLimit(2)
            }
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { n in
                    Button { stars = n } label: {
                        Image(systemName: n <= (hover > 0 ? hover : stars) ? "star.fill" : "star")
                            .font(.system(size: 30))
                            .foregroundStyle(n <= (hover > 0 ? hover : stars) ? WebUI.accent : WebUI.text3)
                    }
                    .buttonStyle(PressScaleStyle())
                    .onHover { hover = $0 ? n : (hover == n ? 0 : hover) }
                    .accessibilityLabel("\(n) av 5 stjerner")
                }
            }
            if let error {
                Label(error, systemImage: "info.circle").foregroundStyle(WebUI.danger).font(.web(WebUI.fsSmall))
            }
            HStack {
                if rating != nil {
                    Button("Fjern vurdering") { Task { await save(nil) } }.buttonStyle(.webGhost)
                }
                Spacer()
                Button("Avbryt") { dismiss() }.buttonStyle(.web)
                Button("Lagre") { Task { await save(stars * 2) } }
                    .buttonStyle(.webPrimary)
                    .disabled(stars == 0 || saving)
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(WebUI.surfacePop)
        .onAppear { stars = Int((Double(rating ?? 0) / 2).rounded()) }
    }

    private func save(_ value: Int?) async {
        saving = true
        defer { saving = false }
        do {
            try await model.api.macSetRating(itemId, rating: value)
            onSaved(value)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Undertekster

struct MacSubtitlesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let detail: ItemDetail
    let source: MediaSource?
    let onChanged: () -> Void
    @State private var languages = ""
    @State private var results: [SubtitleSearchResult] = []
    @State private var searching = false
    @State private var downloading: String?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Undertekster").font(.web(WebUI.fsSubtitle, .bold))
                Spacer()
                Button("Ferdig") { dismiss() }.buttonStyle(.webPrimary)
            }
            Text(detail.title).foregroundStyle(WebUI.text2)
            VStack(alignment: .leading, spacing: 6) {
                Text("PÅ FILEN").font(.webMono(WebUI.fsLabel)).tracking(1.4).foregroundStyle(WebUI.text3)
                let tracks = source?.subtitleTracks ?? []
                if tracks.isEmpty {
                    Text("Ingen undertekster ennå.").foregroundStyle(WebUI.text2)
                }
                ForEach(tracks) { track in
                    HStack {
                        Image(systemName: "captions.bubble").foregroundStyle(WebUI.text2)
                        Text(track.displayName)
                        Spacer()
                        Text(track.format.uppercased()).font(.webMono(WebUI.fsLabel)).foregroundStyle(WebUI.text3)
                    }
                    .padding(.vertical, 4)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("SØK PÅ NETTET").font(.webMono(WebUI.fsLabel)).tracking(1.4).foregroundStyle(WebUI.text3)
                HStack {
                    TextField("Språk", text: $languages, prompt: Text("nor,eng"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await search() } }
                    Button {
                        Task { await search() }
                    } label: {
                        if searching { ProgressView().controlSize(.small) } else { Text("Søk") }
                    }
                    .buttonStyle(.webPrimary)
                    .disabled(searching)
                }
                if let message { Text(message).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2) }
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(results) { result in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.release ?? result.fileName ?? "Undertekst").lineLimit(1)
                                    Text([Lang.name(result.language), result.provider, result.downloads.map { "\($0) nedlastinger" }]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                                }
                                Spacer()
                                Button {
                                    Task { await download(result) }
                                } label: {
                                    if downloading == result.id { ProgressView().controlSize(.small) } else { Text("Last ned") }
                                }
                                .buttonStyle(.web)
                                .disabled(downloading != nil)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear {
            languages = model.preferences.subtitleLanguage ?? "nor,eng"
        }
    }

    private func search() async {
        searching = true
        defer { searching = false }
        let list = languages.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        do {
            results = try await model.api.searchSubtitles(detail.id, languages: list)
            message = results.isEmpty ? "Fant ingen undertekster." : nil
        } catch {
            message = error.localizedDescription
        }
    }

    private func download(_ result: SubtitleSearchResult) async {
        downloading = result.id
        defer { downloading = nil }
        do {
            _ = try await model.api.downloadSubtitle(detail.id, result: result)
            message = "Lastet ned. Den kan velges i spilleren."
            onChanged()
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Legg til i samling

struct MacCollectionPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    let item: ItemSummary
    @State private var collections: [MacCollection]?
    @State private var newName = ""
    @State private var busy: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Legg til i samling").font(.web(WebUI.fsSubtitle, .bold))
                Text(item.title).foregroundStyle(WebUI.text2)
            }
            if let collections {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(collections.filter(\.canEdit)) { c in
                            Button { Task { await toggle(c) } } label: {
                                HStack(spacing: 12) {
                                    MacArtwork(url: model.api.imageURL(c.posterUrl ?? c.posters.first, width: 120), title: c.name, cornerRadius: 4,
                                               showsTitle: false)
                                        .frame(width: 32, height: 48)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.name).font(.web(WebUI.fsBody, .medium))
                                        Text(c.isServer ? "Serverens samling" : "Personlig").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                                    }
                                    Spacer()
                                    if busy == c.id {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: c.contains == true ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 20))
                                            .foregroundStyle(c.contains == true ? WebUI.accent : WebUI.text2)
                                    }
                                }
                                .padding(8)
                                .contentShape(Rectangle())
                            }
                            .skjoldPlainButton()
                        }
                    }
                }
                .frame(maxHeight: 320)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
            HStack {
                TextField("Ny samling", text: $newName, prompt: Text("Navn på ny samling"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await create() } }
                Button("Opprett") { Task { await create() } }
                    .buttonStyle(.webPrimary)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || busy != nil)
            }
            if let error { Text(error).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.danger) }
            HStack {
                Spacer()
                Button("Ferdig") { dismiss() }.buttonStyle(.web)
            }
        }
        .padding(24)
        .frame(width: 460)
        .task { await load() }
    }

    private func load() async {
        collections = (try? await model.api.macCollections(itemId: item.id))?.collections ?? []
    }

    private func toggle(_ c: MacCollection) async {
        busy = c.id
        defer { busy = nil }
        do {
            if c.contains == true {
                try await model.api.macRemoveFromCollection(c.id, itemIds: [item.id])
                router.show("Fjernet fra «\(c.name)»", tone: .success)
            } else {
                try await model.api.macAddToCollection(c.id, itemIds: [item.id])
                router.show("Lagt til i «\(c.name)»", tone: .success)
            }
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        busy = "ny"
        defer { busy = nil }
        do {
            try await model.api.macCreateCollection(name: name, description: nil, itemIds: [item.id])
            router.show("Lagt til i «\(name)»", tone: .success)
            newName = ""
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif
