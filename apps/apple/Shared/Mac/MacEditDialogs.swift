#if os(macOS)
import SwiftUI

// Dialogene på detaljsiden på Mac, som webdialogene (eierens beslutning 9.12.2026: Mac-appen følger webklienten, uten
// Liquid Glass): «Rediger …» (web/src/pages/detail/EditMetadataDialog.tsx + metadataEditorParts.tsx), «Fiks treff»
// (IdentifyDialog.tsx) og «Rediger intro og rulletekst» (SegmentsDialog.tsx). «Medieinfo» ligger i MacMediaInfoDialog.swift.
// De bruker de samme endepunktene som de delte arkene på iPhone og iPad (Screens/AdminSheets.swift) og, for redigeringen,
// `GET /api/items/:id/metadata` og bildene fra metadata-kildene som webredigeringen.

// MARK: - API

private struct MacEditCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// `GET /api/items/:id/metadata` (MetadataEditorInfo på web): feltene som kan redigeres, verdiene, låsene og bildetypene.
struct MacMetadataEditorInfo: Decodable, Sendable {
    var fields: [String]
    /// Tekstfeltene (og året som tekst).
    var text: [String: String] = [:]
    /// Sjangre, stikkord og studio.
    var lists: [String: [String]] = [:]
    /// Fellesskapets vurdering 0–10.
    var rating: Double?
    var lockedFields: [String]
    /// nil = motoren har ikke «lås alle».
    var lockAll: Bool?
    var imageKinds: [String]
    var ratingOptions: [String]

    private enum CodingKeys: String, CodingKey { case fields, values, lockedFields, lockAll, imageKinds, ratingOptions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fields = c.value(.fields, [])
        lockedFields = c.value(.lockedFields, [])
        lockAll = c.optional(.lockAll)
        imageKinds = c.value(.imageKinds, [])
        ratingOptions = c.value(.ratingOptions, [])
        guard let values = try? c.nestedContainer(keyedBy: MacEditCodingKey.self, forKey: .values) else { return }
        for key in values.allKeys {
            let name = key.stringValue
            if let list = try? values.decode([String].self, forKey: key) {
                lists[name] = list
            } else if let number = try? values.decode(Double.self, forKey: key) {
                if name == "rating" {
                    rating = number
                } else {
                    text[name] = number.rounded() == number ? String(Int(number)) : String(number)
                }
            } else if let string = try? values.decode(String.self, forKey: key) {
                text[name] = string
            }
        }
    }
}

/// PATCH-kroppen som på web (MetadataPatch): endrede felt (tomt = null), `lock`, `unlock` og `lockAll`.
private struct MacMetadataPatch: Encodable {
    enum Value {
        case text(String?)
        case int(Int?)
        case number(Double?)
        case list([String])
    }

    var values: [String: Value] = [:]
    var lock: [String] = []
    var unlock: [String] = []
    var lockAll: Bool?

    var isEmpty: Bool { values.isEmpty && lock.isEmpty && unlock.isEmpty && lockAll == nil }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: MacEditCodingKey.self)
        for (name, value) in values {
            let key = MacEditCodingKey(name)
            switch value {
            case .text(let v): if let v { try c.encode(v, forKey: key) } else { try c.encodeNil(forKey: key) }
            case .int(let v): if let v { try c.encode(v, forKey: key) } else { try c.encodeNil(forKey: key) }
            case .number(let v): if let v { try c.encode(v, forKey: key) } else { try c.encodeNil(forKey: key) }
            case .list(let v): try c.encode(v, forKey: key)
            }
        }
        if !lock.isEmpty { try c.encode(lock, forKey: MacEditCodingKey("lock")) }
        if !unlock.isEmpty { try c.encode(unlock, forKey: MacEditCodingKey("unlock")) }
        if let lockAll { try c.encode(lockAll, forKey: MacEditCodingKey("lockAll")) }
    }
}

/// Et bilde fra metadata-kildene (`GET /api/items/:id/images/:kind/candidates`).
struct MacImageCandidate: Decodable, Hashable, Sendable, Identifiable {
    var url: String
    var thumbUrl: String
    var provider: String?
    var width: Int?
    var height: Int?
    var language: String?
    var id: String { url }

    private enum CodingKeys: String, CodingKey { case url, thumbUrl, provider, width, height, language }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        thumbUrl = c.value(.thumbUrl, url)
        provider = c.optional(.provider)
        width = c.optional(.width)
        height = c.optional(.height)
        language = c.optional(.language)
    }
}

private struct MacImageCandidates: Decodable {
    var candidates: [MacImageCandidate]
    private enum CodingKeys: String, CodingKey { case candidates }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        candidates = (c.optional(.candidates) as LenientList<MacImageCandidate>?)?.values ?? []
    }
}

private struct MacImageURLBody: Encodable { var url: String }

private struct MacImageResult: Decodable {
    var url: String?
    private enum CodingKeys: String, CodingKey { case url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.optional(.url)
    }
}

extension APIClient {
    private func ep(_ id: String) -> String { APIClient.pathComponent(id) }

    func macMetadataEditor(_ id: String) async throws -> MacMetadataEditorInfo {
        try await get("/api/items/\(ep(id))/metadata")
    }

    fileprivate func macPatchItem(_ id: String, _ patch: MacMetadataPatch) async throws -> ItemDetail {
        try await send("PATCH", "/api/items/\(ep(id))", body: patch)
    }

    func macImageCandidates(_ id: String, kind: String) async throws -> [MacImageCandidate] {
        let response: MacImageCandidates = try await get("/api/items/\(ep(id))/images/\(kind)/candidates")
        return response.candidates
    }

    /// Henter bildet fra en adresse (et av kandidatene eller en egen adresse) og bruker det. Gir den nye bildeadressen.
    func macSetImage(_ id: String, kind: String, url: String) async throws -> String? {
        let result: MacImageResult = try await send("POST", "/api/items/\(ep(id))/images/\(kind)", body: MacImageURLBody(url: url))
        return result.url
    }
}

// MARK: - Rediger metadata

/// «Rediger ‹tittel›»: henter `GET /api/items/:id/metadata` og viser skjemaet. Mens det hentes: «Henter metadata».
struct MacEditMetadataDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let onDone: (ItemDetail) -> Void
    /// «Fiks treff …» (bare filmer og serier).
    var onIdentify: (() -> Void)?

    @State private var info: MacMetadataEditorInfo?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let info {
                MacMetadataEditor(item: item, info: info, onDone: onDone, onIdentify: onIdentify)
            } else {
                MacDialogShell(title: "Rediger \(item.title)", systemImage: "pencil", width: 920, height: 680, headerDivider: true,
                               onClose: { dismiss() }) {
                    if let loadError {
                        WebErrorState(message: loadError) { Task { await load() } }
                    } else {
                        VStack(spacing: 12) {
                            ProgressView().controlSize(.regular).tint(WebUI.text2)
                            Text("Henter metadata").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        loadError = nil
        do {
            info = try await model.api.macMetadataEditor(item.id)
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }
}

private struct MacEditSection: Identifiable {
    let id: String
    let label: String
    let icon: String
}

private struct MacPendingImage: Equatable {
    var url: String
    var preview: String
    /// Skrevet inn som adresse (ikke et av kandidatene).
    var fromAddress: Bool
}

private struct MacCandidateState {
    var loading = false
    var error: String?
    var list: [MacImageCandidate] = []
}

/// Skjemaet: seksjoner til venstre (Generelt, Sjangre, bildene, Info, Avansert) og feltene til høyre. Låser per felt
/// (endrer du et felt, låses det), alt lagres samlet med «Lagre endringer».
private struct MacMetadataEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let info: MacMetadataEditorInfo
    let onDone: (ItemDetail) -> Void
    let onIdentify: (() -> Void)?

    private enum Busy { case save, refresh }
    private enum Confirm: String, Identifiable {
        case discard, refresh, identify
        var id: String { rawValue }
    }

    @State private var values: [String: String]
    @State private var lists: [String: [String]]
    @State private var rating: Double?
    @State private var locks: Set<String>
    @State private var lockAll: Bool
    @State private var images: [String: MacPendingImage] = [:]
    @State private var candidates: [String: MacCandidateState] = [:]
    @State private var imageAddress = ""
    @State private var section = "general"
    @State private var busy: Busy?
    @State private var confirm: Confirm?
    @State private var error: String?

    init(item: ItemDetail, info: MacMetadataEditorInfo, onDone: @escaping (ItemDetail) -> Void, onIdentify: (() -> Void)?) {
        self.item = item
        self.info = info
        self.onDone = onDone
        self.onIdentify = onIdentify
        _values = State(initialValue: info.text)
        _lists = State(initialValue: info.lists)
        _rating = State(initialValue: info.rating)
        _locks = State(initialValue: Set(info.lockedFields))
        _lockAll = State(initialValue: info.lockAll ?? false)
    }

    private static let listFields: Set<String> = ["genres", "tags", "studios"]
    private static let tagFields: Set<String> = ["genres", "tags"]
    private static let labels: [String: String] = [
        "title": "Tittel", "sortTitle": "Sorteringstittel", "originalTitle": "Originaltittel", "premiereDate": "Først tilgjengelig",
        "year": "År", "officialRating": "Aldersgrense", "rating": "Vurdering", "studios": "Studio", "tagline": "Slagord",
        "overview": "Handling", "genres": "Sjangre", "tags": "Stikkord",
    ]
    private static let imageLabels: [String: String] = ["poster": "Plakat", "backdrop": "Bakgrunn", "logo": "Logo", "thumb": "Stillbilde"]

    private func has(_ field: String) -> Bool { info.fields.contains(field) }
    private func label(_ field: String) -> String { Self.labels[field] ?? field }

    // MARK: Endringer

    private func isChanged(_ f: String) -> Bool {
        if Self.listFields.contains(f) { return (lists[f] ?? []) != (info.lists[f] ?? []) }
        if f == "rating" { return rating != info.rating }
        return (values[f] ?? "") != (info.text[f] ?? "")
    }

    private var changed: [String] { info.fields.filter(isChanged) }
    private var initialLocks: Set<String> { Set(info.lockedFields) }

    private var dirty: Bool {
        let changedNow = self.changed
        let initial = initialLocks
        let lockChanged = info.fields.contains { f in
            locks.contains(f) != initial.contains(f) && !(changedNow.contains(f) && locks.contains(f))
        }
        return !changedNow.isEmpty || lockChanged || lockAll != (info.lockAll ?? false) || !images.isEmpty
    }

    private func sectionDirty(_ id: String) -> Bool {
        let initial = initialLocks
        switch id {
        case "general":
            return changed.contains { !Self.tagFields.contains($0) }
                || info.fields.contains { !Self.tagFields.contains($0) && locks.contains($0) != initial.contains($0) }
        case "tags":
            return changed.contains { Self.tagFields.contains($0) } || Self.tagFields.contains { locks.contains($0) != initial.contains($0) }
        case "advanced":
            return lockAll != (info.lockAll ?? false)
        case "info":
            return false
        default:
            return images[id] != nil
        }
    }

    private var sections: [MacEditSection] {
        var list = [MacEditSection(id: "general", label: "Generelt", icon: "pencil")]
        if has("genres") || has("tags") {
            list.append(MacEditSection(id: "tags", label: has("tags") ? "Stikkord og sjangre" : "Sjangre", icon: "tag"))
        }
        for kind in info.imageKinds {
            list.append(MacEditSection(id: kind, label: Self.imageLabels[kind] ?? kind, icon: kind == "logo" ? "sparkles" : "photo"))
        }
        list.append(MacEditSection(id: "info", label: "Info", icon: "info.circle"))
        list.append(MacEditSection(id: "advanced", label: "Avansert", icon: "wrench.and.screwdriver"))
        return list
    }

    // MARK: Bindinger

    private func text(_ f: String) -> Binding<String> {
        Binding(get: { values[f] ?? "" }, set: { new in
            guard new != (values[f] ?? "") else { return }
            values[f] = new
            locks.insert(f)
        })
    }

    private func list(_ f: String) -> Binding<[String]> {
        Binding(get: { lists[f] ?? [] }, set: { new in
            lists[f] = new
            locks.insert(f)
        })
    }

    private var ratingBinding: Binding<Double?> {
        Binding(get: { rating }, set: { new in
            rating = new
            locks.insert("rating")
        })
    }

    private func toggleLock(_ f: String) {
        if locks.contains(f) { locks.remove(f) } else { locks.insert(f) }
    }

    // MARK: Visning

    var body: some View {
        MacDialogShell(title: "Rediger \(item.title)", systemImage: "pencil", width: 920, height: 680, headerDivider: true,
                       onClose: close) {
            HStack(spacing: 0) {
                nav
                ScrollView {
                    pane
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.top, 20)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(section)
            }
        } footer: {
            HStack(spacing: 6) {
                Image(systemName: "lock").font(.system(size: 11, weight: .semibold))
                Text("Låste felt overskrives ikke når metadata oppdateres.")
            }
            .font(.web(WebUI.fsCaption))
            .foregroundStyle(WebUI.text3)
            Spacer(minLength: 12)
            Button("Avbryt", action: close)
                .buttonStyle(.web)
                .disabled(busy != nil)
            Button {
                Task { await save() }
            } label: {
                if busy == .save { ProgressView().controlSize(.small) } else { Text("Lagre endringer") }
            }
            .buttonStyle(.webPrimary)
            .disabled(busy != nil || !dirty)
        }
        .task(id: section) { await loadCandidatesIfNeeded() }
        .alert(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { kind in
            Button(kind == .discard ? "Forkast" : "Fortsett", role: .destructive) { perform(kind) }
            Button("Avbryt", role: .cancel) {}
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .discard: "Forkaste endringene du ikke har lagret?"
        case .refresh: "Endringer du ikke har lagret, forsvinner. Oppdatere metadata likevel?"
        case .identify: "Endringer du ikke har lagret, forsvinner. Gå videre?"
        case nil: ""
        }
    }

    /// `.meta-ed__nav`: seksjonene, valgt = `--accent-soft`, prikk når seksjonen har endringer.
    private var nav: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(sections) { s in
                MacEditNavTab(label: s.label, icon: s.icon, active: section == s.id, dirty: sectionDirty(s.id)) { section = s.id }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 236)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.16))
        .overlay(alignment: .trailing) { Rectangle().fill(WebUI.line).frame(width: 1) }
    }

    @ViewBuilder
    private var pane: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch section {
            case "general": general
            case "tags": tags
            case "info":
                sectionTitle("Info")
                MacMediaInfoLoader(itemId: item.id)
            case "advanced": advanced
            default: imagePane(section)
            }
            if let error {
                Label(error, systemImage: "info.circle")
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.danger)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.web(WebUI.fsHeadline, .semibold))
            .padding(.bottom, 4)
    }

    private func lockState(_ f: String) -> Bool { locks.contains(f) || lockAll }

    private func row<Content: View>(_ f: String, label: String? = nil, hint: String? = nil,
                                    @ViewBuilder content: () -> Content) -> some View {
        MacDialogFieldRow(label ?? self.label(f), locked: lockState(f), lockDisabled: lockAll, onToggleLock: { toggleLock(f) },
                          hint: hint, content: content)
    }

    // MARK: Generelt

    @ViewBuilder
    private var general: some View {
        generalTop
        generalBottom
    }

    @ViewBuilder
    private var generalTop: some View {
        sectionTitle("Generelt")
        if lockAll {
            Text("Alle felt er låst under «Avansert». Lås dem opp der for å låse enkeltfelt.")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.accentSoft))
        }
        if has("title") {
            row("title") { MacDialogField(text: text("title"), invalid: (values["title"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty) }
        }
        if item.type == .episode {
            MacDialogFieldRow("Sesong og episode") {
                episodeReadonly
            }
        }
        if has("sortTitle") {
            row("sortTitle", hint: "Tom = sorteres etter tittelen.") {
                MacDialogField(placeholder: values["title"] ?? "", text: text("sortTitle"))
            }
        }
        if has("originalTitle") {
            row("originalTitle") { MacDialogField(text: text("originalTitle")) }
        }
        if has("premiereDate") {
            row("premiereDate", label: item.type == .episode ? "Sendt dato" : item.type == .show ? "Først sendt" : label("premiereDate"),
                hint: premiereHint) {
                MacDialogField(placeholder: "ÅÅÅÅ-MM-DD", text: text("premiereDate"), mono: true)
                    .frame(maxWidth: 220)
            }
        }
    }

    @ViewBuilder
    private var generalBottom: some View {
        if has("year") {
            row("year") {
                MacDialogField(placeholder: "ÅÅÅÅ", text: text("year"), mono: true)
                    .frame(maxWidth: 120)
            }
        }
        if has("officialRating") {
            row("officialRating") {
                HStack(spacing: 8) {
                    MacDialogField(placeholder: "F.eks. 12", text: text("officialRating"))
                        .frame(maxWidth: 220)
                    if !info.ratingOptions.isEmpty {
                        Menu {
                            ForEach(info.ratingOptions, id: \.self) { option in
                                Button(option) { text("officialRating").wrappedValue = option }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(WebUI.text2)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .skjoldPlainButton()
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Velg aldersgrense")
                    }
                }
            }
        }
        if has("rating") {
            row("rating", hint: "Vurderingen fra metadata-kildene som vises på siden (ikke din egen).") {
                MacDialogStarRating(value: ratingBinding)
            }
        }
        if has("studios") {
            row("studios", label: item.type == .show ? "Kanal / studio" : label("studios")) {
                MacDialogChips(label: label("studios"), values: list("studios"), placeholder: "Legg til studio")
            }
        }
        if has("tagline") {
            row("tagline") { MacDialogField(text: text("tagline")) }
        }
        if has("overview") {
            row("overview") { MacDialogField(text: text("overview"), multiline: true) }
        }
    }

    private var premiereHint: String? {
        guard has("year"), (values["premiereDate"] ?? "").isEmpty, let year = values["year"], !year.isEmpty else { return nil }
        return "Bare året er kjent: \(year)."
    }

    private var episodeReadonly: some View {
        HStack(spacing: 4) {
            Text("Sesong \(item.seasonNumber.map(String.init) ?? "–") · Episode \(item.episodeNumber.map(String.init) ?? "–")\(item.episodeEnd.map { "–\($0)" } ?? "")")
                .monospacedDigit()
            Text("· settes av filnavnet").foregroundStyle(WebUI.text3)
        }
        .font(.web(WebUI.fsControl))
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
            .strokeBorder(WebUI.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    // MARK: Sjangre og stikkord

    @ViewBuilder
    private var tags: some View {
        sectionTitle(has("tags") ? "Stikkord og sjangre" : "Sjangre")
        if has("genres") {
            row("genres", hint: "Enter eller komma legger til. Sjangrene brukes i filtrene og radene på Hjem.") {
                MacDialogChips(label: label("genres"), values: list("genres"), placeholder: "Legg til sjanger")
            }
        }
        if has("tags") {
            row("tags", hint: "Egne stikkord, for eksempel «julefilm» eller «4K-remaster».") {
                MacDialogChips(label: label("tags"), values: list("tags"), placeholder: "Legg til stikkord")
            }
        }
    }

    // MARK: Avansert

    @ViewBuilder
    private var advanced: some View {
        sectionTitle("Avansert")
        if info.lockAll != nil {
            option("Lås alle felt", "Medie-motoren endrer ingen felt på dette elementet når metadata oppdateres, heller ikke de ulåste.") {
                MacDialogSwitch(label: "Lås alle felt", isOn: $lockAll)
            }
        }
        option("Lås opp alle felt", "Fjerner låsene på alle feltene når du lagrer, så de kan oppdateres fra metadata-kildene igjen.") {
            Button("Lås opp") { locks.removeAll() }
                .buttonStyle(WebButtonStyle(height: 32))
                .disabled(!info.fields.contains { locks.contains($0) })
        }
        option("Oppdater metadata nå", "Henter tekst og bilder på nytt fra metadata-kildene. Låste felt beholdes.") {
            Button {
                if dirty { confirm = .refresh } else { Task { await refreshNow() } }
            } label: {
                HStack(spacing: 6) {
                    if busy == .refresh { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    Text("Oppdater")
                }
            }
            .buttonStyle(WebButtonStyle(height: 32))
            .disabled(busy != nil)
        }
        if onIdentify != nil, item.type == .movie || item.type == .show {
            option("Fiks treff", "Feil film eller serie? Søk opp riktig treff hos metadata-kildene.") {
                Button {
                    if dirty { confirm = .identify } else { onIdentify?() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                        Text("Fiks treff …")
                    }
                }
                .buttonStyle(WebButtonStyle(height: 32))
                .disabled(busy != nil)
            }
        }
    }

    /// `.meta-option`: tittel og forklaring til venstre, kontrollen til høyre.
    private func option<Control: View>(_ title: String, _ text: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.web(WebUI.fsControl, .semibold))
                Text(text)
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.fill))
    }

    // MARK: Bilder

    private func currentImage(_ kind: String) -> String? {
        switch kind {
        case "poster": item.posterUrl
        case "backdrop": item.backdropUrl
        case "logo": item.logoUrl
        default: item.thumbUrl
        }
    }

    @ViewBuilder
    private func imagePane(_ kind: String) -> some View {
        let label = Self.imageLabels[kind] ?? kind
        let state = candidates[kind]
        let pending = images[kind]
        sectionTitle(label)
        HStack(spacing: 8) {
            Image(systemName: "link").font(.system(size: 13)).foregroundStyle(WebUI.text3)
            MacDialogField(placeholder: "https://…", text: $imageAddress, small: true) { takeAddress(kind) }
            Button("Bruk") { takeAddress(kind) }
                .buttonStyle(WebButtonStyle(height: 32))
                .disabled(imageAddress.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        Text("Velg et bilde fra metadata-kildene, eller skriv inn adressen til et bilde.")
            .font(.web(WebUI.fsCaption))
            .foregroundStyle(WebUI.text3)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: kind == "poster" ? 128 : 210), spacing: 12, alignment: .top)],
                  alignment: .leading, spacing: 14) {
            MacImageTile(kind: kind, title: "Nåværende", meta: nil, badge: "Nå", selected: pending == nil,
                         url: model.api.imageURL(currentImage(kind), width: 400), empty: "Ingen \(label.lowercased())") {
                images[kind] = nil
            }
            if let pending, pending.fromAddress {
                MacImageTile(kind: kind, title: "Fra adresse", meta: URL(string: pending.url)?.host, badge: nil, selected: true,
                             url: URL(string: pending.preview), empty: nil) {}
            }
            ForEach(state?.list ?? []) { c in
                MacImageTile(kind: kind, title: c.provider ?? "Kandidat", meta: candidateMeta(c), badge: nil,
                             selected: pending?.fromAddress == false && pending?.url == c.url,
                             url: model.api.imageURL(c.thumbUrl, width: nil), empty: nil) {
                    images[kind] = MacPendingImage(url: c.url, preview: c.thumbUrl, fromAddress: false)
                }
            }
        }
        if state?.loading == true {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Henter bilder fra metadata-kildene …")
            }
            .font(.web(WebUI.fsSmall))
            .foregroundStyle(WebUI.text2)
        } else if let message = state?.error {
            HStack(spacing: 8) {
                Text(message).foregroundStyle(WebUI.danger)
                Button("Prøv igjen") { Task { await loadCandidates(kind) } }.buttonStyle(.webGhost)
            }
            .font(.web(WebUI.fsSmall))
        } else if state != nil, state?.list.isEmpty == true {
            Text("Metadata-kildene har ingen andre bilder av denne typen.")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text3)
        }
    }

    private func candidateMeta(_ c: MacImageCandidate) -> String {
        var parts: [String] = []
        if let w = c.width, let h = c.height { parts.append("\(w)×\(h)") }
        parts.append(c.language.map { Lang.name($0) } ?? "Uten tekst")
        return parts.joined(separator: " · ")
    }

    private func takeAddress(_ kind: String) {
        let address = imageAddress.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.contains(".") == true else {
            error = "Skriv inn en hel adresse som begynner med https://"
            return
        }
        error = nil
        images[kind] = MacPendingImage(url: address, preview: address, fromAddress: true)
        imageAddress = ""
    }

    private func loadCandidatesIfNeeded() async {
        guard info.imageKinds.contains(section), candidates[section] == nil else { return }
        await loadCandidates(section)
    }

    private func loadCandidates(_ kind: String) async {
        var state = candidates[kind] ?? MacCandidateState()
        state.loading = true
        state.error = nil
        candidates[kind] = state
        do {
            let list = try await model.api.macImageCandidates(item.id, kind: kind)
            candidates[kind] = MacCandidateState(loading: false, error: nil, list: list)
        } catch is CancellationError {
            candidates[kind] = nil
        } catch {
            candidates[kind] = MacCandidateState(loading: false, error: error.localizedDescription, list: [])
        }
    }

    // MARK: Lukk, lagre, oppdater

    private func close() {
        guard busy == nil else { return }
        if dirty { confirm = .discard } else { dismiss() }
    }

    private func perform(_ kind: Confirm) {
        confirm = nil
        switch kind {
        case .discard: dismiss()
        case .refresh: Task { await refreshNow() }
        case .identify: onIdentify?()
        }
    }

    private func save() async {
        guard dirty else { dismiss(); return }
        error = nil
        let changedNow = self.changed
        var patch = MacMetadataPatch()
        for f in changedNow {
            if Self.listFields.contains(f) {
                patch.values[f] = .list(lists[f] ?? [])
            } else if f == "rating" {
                patch.values[f] = .number(rating)
            } else {
                let value = (values[f] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if f == "title", value.isEmpty {
                    section = "general"
                    error = "Tittel kan ikke være tom"
                    return
                }
                if f == "year" {
                    if value.isEmpty {
                        patch.values[f] = .int(nil)
                    } else if let year = Int(value) {
                        patch.values[f] = .int(year)
                    } else {
                        section = "general"
                        error = "Skriv året med fire sifre"
                        return
                    }
                } else {
                    patch.values[f] = .text(value.isEmpty ? nil : value)
                }
            }
        }
        // Ny dato gir nytt år, med mindre året er endret for hånd
        if changedNow.contains("premiereDate"), has("year"), !changedNow.contains("year"),
           let date = values["premiereDate"]?.trimmingCharacters(in: .whitespaces), let year = Int(date.prefix(4)) {
            patch.values["year"] = .int(year)
        }
        let initial = initialLocks
        patch.lock = info.fields.filter { locks.contains($0) && !initial.contains($0) && !changedNow.contains($0) }
        patch.unlock = info.fields.filter { !locks.contains($0) && (initial.contains($0) || changedNow.contains($0)) }
        if let original = info.lockAll, lockAll != original { patch.lockAll = lockAll }

        busy = .save
        let api = model.api
        do {
            var detail: ItemDetail?
            if !patch.isEmpty { detail = try await api.macPatchItem(item.id, patch) }
            var urls: [String: String] = [:]
            for (kind, image) in images.sorted(by: { $0.key < $1.key }) {
                do {
                    if let url = try await api.macSetImage(item.id, kind: kind, url: image.url) { urls[kind] = url }
                } catch {
                    self.error = "\(Self.imageLabels[kind] ?? kind): \(error.localizedDescription)"
                    busy = nil
                    return
                }
            }
            if detail == nil { detail = try await api.item(item.id) }
            guard var updated = detail else { busy = nil; return }
            // Nye bildeadresser (med versjon), så detaljsiden ikke viser de gamle fra hurtigbufferen
            if let url = urls["poster"] { updated.posterUrl = url }
            if let url = urls["backdrop"] { updated.backdropUrl = url }
            if let url = urls["logo"] { updated.logoUrl = url }
            if let url = urls["thumb"] { updated.thumbUrl = url }
            router.show("Endringene er lagret", tone: .success)
            onDone(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            busy = nil
        }
    }

    private func refreshNow() async {
        busy = .refresh
        error = nil
        do {
            let updated = try await model.api.refreshMetadata(item.id)
            router.show("Metadata er oppdatert. Låste felt er beholdt.", tone: .success)
            onDone(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            busy = nil
        }
    }
}

/// `.meta-ed__tab`: ikon og navn, hover `--fill`, valgt `--accent-soft` med ikonet i aksentfarge.
private struct MacEditNavTab: View {
    let label: String
    let icon: String
    let active: Bool
    let dirty: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(active ? WebUI.accent : (hovering ? WebUI.text : WebUI.text2))
                    .frame(width: 20)
                Text(label)
                    .font(.web(WebUI.fsControl, .medium))
                    .foregroundStyle(active || hovering ? WebUI.text : WebUI.text2)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if dirty {
                    Circle().fill(WebUI.accent).frame(width: 7, height: 7).accessibilityLabel("endret")
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                .fill(active ? WebUI.accentSoft : (hovering ? WebUI.fill : .clear)))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// `.meta-tile`: bildet (valgt = aksentkant og ✓), navnet og størrelse/språk under.
private struct MacImageTile: View {
    let kind: String
    let title: String
    let meta: String?
    let badge: String?
    let selected: Bool
    let url: URL?
    let empty: String?
    let action: () -> Void
    @State private var hovering = false

    private var aspect: CGFloat { kind == "poster" ? 2.0 / 3.0 : 16.0 / 9.0 }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .aspectRatio(aspect, contentMode: .fit)
                        .overlay {
                            if url != nil {
                                MacArtwork(url: url, title: title, cornerRadius: WebUI.rSM, showsTitle: false)
                            } else {
                                ZStack {
                                    WebUI.placeholder
                                    Text(empty ?? "Kan ikke vises")
                                        .font(.web(WebUI.fsSmall))
                                        .foregroundStyle(WebUI.text3)
                                        .multilineTextAlignment(.center)
                                        .padding(8)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous))
                            }
                        }
                    if let badge {
                        Text(badge.uppercased())
                            .font(.webMono(WebUI.fsMicro))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(Capsule().fill(Color.black.opacity(0.7)))
                            .padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(WebUI.accentContrast)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(WebUI.accent))
                            .padding(6)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous)
                    .strokeBorder(selected ? WebUI.accent : (hovering ? WebUI.lineStrong : .clear), lineWidth: 2))
                Text(title)
                    .font(.web(WebUI.fsSmall, .medium))
                    .foregroundStyle(selected ? WebUI.text : WebUI.text2)
                    .lineLimit(1)
                if let meta {
                    Text(meta)
                        .font(.webMono(WebUI.fsLabel, medium: false))
                        .foregroundStyle(WebUI.text3)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
        .help([title, meta].compactMap { $0 }.joined(separator: " · "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Fiks treff

/// «Fiks treff»: søk på TMDB med tittel og år, og velg riktig treff (IdentifyDialog.tsx).
struct MacIdentifyDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let onDone: (ItemDetail) -> Void

    @State private var query = ""
    @State private var year = ""
    @State private var results: [IdentifyResult]?
    @State private var busy = false
    @State private var error: String?
    @State private var choosing: Int?

    var body: some View {
        MacDialogShell(title: "Fiks treff", width: 760, height: 640, onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        MacDialogLabel("Tittel")
                        MacDialogField(text: $query) { Task { await search() } }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 6) {
                        MacDialogLabel("År")
                        MacDialogField(text: Binding(get: { year }, set: { year = String($0.filter(\.isNumber).prefix(4)) }), mono: true) {
                            Task { await search() }
                        }
                    }
                    .frame(width: 110)
                    Button {
                        Task { await search() }
                    } label: {
                        if busy { ProgressView().controlSize(.small) } else { Text("Søk") }
                    }
                    .buttonStyle(.webPrimary)
                    .disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Fil: \(item.mediaSources.first?.path ?? "–")")
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text3)
                    .lineLimit(2)
                    .textSelection(.enabled)
                if let error {
                    Text(error)
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.danger)
                }
                if let results {
                    if results.isEmpty {
                        WebEmptyState(systemImage: "magnifyingglass", title: "Ingen treff på TMDB")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(results) { result in
                                    MacIdentifyRow(result: result, isCurrent: item.externalIds?.tmdb == result.tmdbId,
                                                   choosing: choosing == result.tmdbId) {
                                        Task { await choose(result) }
                                    }
                                    .disabled(choosing != nil)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .macDialogBody()
        }
        .task {
            guard results == nil, query.isEmpty else { return }
            query = item.originalTitle?.isEmpty == false ? item.originalTitle! : item.title
            year = item.year.map(String.init) ?? ""
            await search()
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            results = try await model.api.identifySearch(item.id, query: text, year: Int(year))
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func choose(_ result: IdentifyResult) async {
        choosing = result.tmdbId
        do {
            let updated = try await model.api.identify(item.id, tmdbId: result.tmdbId)
            router.show("Koblet til «\(result.title)»", tone: .success)
            onDone(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            choosing = nil
        }
    }
}

/// `.identify-result`: plakat, tittel (år), «NÅVÆRENDE», type · TMDB-id og handlingen.
private struct MacIdentifyRow: View {
    @Environment(AppModel.self) private var model
    let result: IdentifyResult
    let isCurrent: Bool
    let choosing: Bool
    let action: () -> Void
    @State private var hovering = false

    private var kind: String {
        switch result.type {
        case "movie": "Film"
        case "show", "tv": "Serie"
        default: result.type ?? ""
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 16) {
                MacArtwork(url: model.api.imageURL(result.posterUrl, width: 200), title: result.title, cornerRadius: WebUI.rSM)
                    .frame(width: 64, height: 96)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(result.title).font(.web(WebUI.fsBody, .semibold)).lineLimit(1)
                        if let year = result.year {
                            Text("(\(String(year)))").font(.web(WebUI.fsBody)).foregroundStyle(WebUI.text2)
                        }
                        if isCurrent { MacDialogPill(text: "Nåværende", accent: true) }
                    }
                    Text([kind, "TMDB \(result.tmdbId)"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text3)
                    if let overview = result.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.web(WebUI.fsSmall))
                            .foregroundStyle(WebUI.text2)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if choosing { ProgressView().controlSize(.small) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(hovering ? WebUI.fillHover : .clear))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
    }
}

// MARK: - Intro og rulletekst

/// «Rediger intro og rulletekst» (SegmentsDialog.tsx): én linje per segment (type, start – slutt, kilde, slett),
/// «+ Intro / + Sammendrag / + Rulletekst», «Oppdag automatisk» for serier og sesonger og «Lagre».
struct MacSegmentsDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let onSaved: () -> Void

    fileprivate struct Row: Identifiable {
        let id = UUID()
        var type: SegmentType
        var start: String
        var end: String
        var source: String?

        var invalid: Bool {
            guard let s = Format.parseTime(start), let e = Format.parseTime(end) else { return true }
            return e <= s
        }
    }

    @State private var rows: [Row]
    @State private var loaded = false
    @State private var busy = false
    @State private var detecting = false
    @State private var error: String?

    init(item: ItemDetail, onSaved: @escaping () -> Void) {
        self.item = item
        self.onSaved = onSaved
        _rows = State(initialValue: item.segments.map {
            Row(type: $0.type, start: Format.preciseClock($0.start), end: Format.preciseClock($0.end), source: $0.source)
        })
    }

    private var canEdit: Bool { item.type == .movie || item.type == .episode }
    private var canDetect: Bool { item.type != .movie }
    private var duration: Double {
        if let d = item.mediaSources.first?.duration, d > 0 { return d }
        return item.runtime ?? 0
    }

    private static let sourceLabels: [String: String] = ["detected": "Oppdaget", "manual": "Manuell", "chapter": "Kapittel"]

    var body: some View {
        MacDialogShell(title: "Rediger intro og rulletekst", width: 760, onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                if !canEdit {
                    Text("Intro og rulletekst redigeres per episode. Bruk «Oppdag automatisk» for å analysere alle episoder\(item.type == .show ? " i serien" : " i sesongen") med lydfingeravtrykk.")
                        .font(.web(WebUI.fsBody))
                        .foregroundStyle(WebUI.text2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Tider i mm:ss (eller t:mm:ss). Varighet: \(Format.preciseClock(duration)).")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text3)
                    if rows.isEmpty {
                        Text("Ingen segmenter. Legg til intro eller rulletekst under.")
                            .font(.web(WebUI.fsBody))
                            .foregroundStyle(WebUI.text2)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach($rows) { $row in
                            segmentRow($row)
                        }
                    }
                    HStack(spacing: 8) {
                        addButton("Intro", .intro)
                        addButton("Sammendrag", .recap)
                        addButton("Rulletekst", .credits)
                    }
                    .padding(.top, 4)
                }
                if let error {
                    Label(error, systemImage: "info.circle")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.danger)
                }
            }
            .macDialogBody()
        } footer: {
            if canDetect {
                Button {
                    Task { await detect() }
                } label: {
                    HStack(spacing: 6) {
                        if detecting { ProgressView().controlSize(.small) } else { Image(systemName: "wand.and.stars") }
                        Text("Oppdag automatisk")
                    }
                }
                .buttonStyle(.web)
                .disabled(detecting)
            }
            Spacer(minLength: 12)
            if canEdit {
                Button {
                    Task { await save() }
                } label: {
                    if busy { ProgressView().controlSize(.small) } else { Text("Lagre") }
                }
                .buttonStyle(.webPrimary)
                .disabled(busy || rows.contains(where: \.invalid) || !loaded)
            }
        }
        .task { await load() }
    }

    private func segmentRow(_ row: Binding<Row>) -> some View {
        let r = row.wrappedValue
        return HStack(spacing: 8) {
            MacDialogSelect(options: SegmentType.allCases.map { ($0, $0.label) },
                            selection: Binding(get: { row.wrappedValue.type }, set: { row.wrappedValue.type = $0; row.wrappedValue.source = "manual" }),
                            small: true, label: "Type")
                .frame(width: 170)
            MacDialogField(placeholder: "00:00", text: Binding(get: { row.wrappedValue.start }, set: {
                row.wrappedValue.start = $0
                row.wrappedValue.source = "manual"
            }), small: true, invalid: r.invalid, mono: true, centered: true)
                .frame(width: 112)
                .accessibilityLabel("Start")
            Text("–").foregroundStyle(WebUI.text3)
            MacDialogField(placeholder: "01:30", text: Binding(get: { row.wrappedValue.end }, set: {
                row.wrappedValue.end = $0
                row.wrappedValue.source = "manual"
            }), small: true, invalid: r.invalid, mono: true, centered: true)
                .frame(width: 112)
                .accessibilityLabel("Slutt")
            if let source = r.source {
                MacDialogPill(text: Self.sourceLabels[source] ?? source)
            }
            Spacer(minLength: 0)
            WebIconButton(systemImage: "trash", label: "Fjern", size: 36, iconSize: 15) {
                rows.removeAll { $0.id == r.id }
            }
        }
    }

    private func addButton(_ title: String, _ type: SegmentType) -> some View {
        Button {
            let start = type == .credits && duration > 0 ? max(0, duration - 120) : 0
            let end = type == .credits && duration > 0 ? duration : 90
            rows.append(Row(type: type, start: Format.preciseClock(start), end: Format.preciseClock(end), source: "manual"))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                Text(title)
            }
        }
        .buttonStyle(WebButtonStyle(height: 32))
    }

    private func load() async {
        guard !loaded else { return }
        if canEdit, let current = try? await model.api.segments(item.id) {
            rows = current.map {
                Row(type: $0.type, start: Format.preciseClock($0.start), end: Format.preciseClock($0.end), source: $0.source)
            }
        }
        loaded = true
    }

    private func save() async {
        var result: [MediaSegment] = []
        for row in rows {
            guard let start = Format.parseTime(row.start), let end = Format.parseTime(row.end), end > start else {
                error = "Ugyldig tid for \(row.type.label.lowercased()). Slutt må være etter start."
                return
            }
            result.append(MediaSegment(type: row.type, start: start, end: end))
        }
        busy = true
        error = nil
        do {
            try await model.api.saveSegments(item.id, result)
            router.show("Intro og rulletekst lagret", tone: .success)
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
            busy = false
        }
    }

    private func detect() async {
        detecting = true
        defer { detecting = false }
        do {
            try await model.api.detectSegments(item.id)
            router.show("Gjenkjenning startet – se Innstillinger → Oppgaver", tone: .success)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif
