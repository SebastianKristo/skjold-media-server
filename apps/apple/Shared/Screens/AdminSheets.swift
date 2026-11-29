import SwiftUI

// MARK: - Fix match

/// Search TMDB for the right match and re-identify the item (admin).
struct IdentifySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let onUpdated: (ItemDetail) -> Void

    @State private var query = ""
    @State private var year = ""
    @State private var results: [IdentifyResult] = []
    @State private var isSearching = false
    @State private var applyingId: Int?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("Tittel", text: $query)
                    .autocorrectionDisabled()
                    .onSubmit { Task { await search() } }
                TextField("År", text: $year)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                Button {
                    Task { await search() }
                } label: {
                    HStack {
                        Text("Søk på TMDB")
                        if isSearching { Spacer(); ProgressView() }
                    }
                }
                .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
            } footer: {
                Text("Velg riktig treff for å hente metadata og bilder på nytt.")
            }

            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }

            if !results.isEmpty {
                Section("Treff") {
                    ForEach(results) { result in
                        Button {
                            Task { await apply(result) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                ArtworkView(url: result.posterUrl.flatMap(URL.init(string:)), aspectRatio: 2.0 / 3.0,
                                            cornerRadius: 6)
                                    .frame(width: 54)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(result.year.map { "\(result.title) (\($0))" } ?? result.title)
                                        .font(.headline)
                                    if let overview = result.overview, !overview.isEmpty {
                                        Text(overview)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }
                                    Text("TMDB \(result.tmdbId)")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 0)
                                if applyingId == result.tmdbId { ProgressView() }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(applyingId != nil)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Rett treff")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Avbryt") { dismiss() }
            }
        }
        .onAppear {
            if query.isEmpty {
                query = item.title
                year = item.year.map(String.init) ?? ""
                Task { await search() }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 520)
        #endif
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            results = try await model.api.identifySearch(item.id, query: text, year: Int(year))
            if results.isEmpty { errorMessage = "Ingen treff. Prøv uten år eller med originaltittelen." }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func apply(_ result: IdentifyResult) async {
        applyingId = result.tmdbId
        defer { applyingId = nil }
        do {
            let updated = try await model.api.identify(item.id, tmdbId: result.tmdbId)
            onUpdated(updated)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Edit metadata

struct MetadataEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let onUpdated: (ItemDetail) -> Void

    @State private var title = ""
    @State private var sortTitle = ""
    @State private var year = ""
    @State private var tagline = ""
    @State private var overview = ""
    @State private var genres = ""
    @State private var officialRating = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Generelt") {
                TextField("Tittel", text: $title)
                TextField("Sorteringstittel", text: $sortTitle)
                TextField("År", text: $year)
                TextField("Aldersgrense", text: $officialRating)
                TextField("Sjangre (kommaseparert)", text: $genres)
            }
            Section("Tekst") {
                TextField("Slagord", text: $tagline)
                TextField("Handling", text: $overview, axis: .vertical)
                    .lineLimit(4...12)
            }
            if !item.lockedFields.isEmpty {
                Section {
                    Text(item.lockedFields.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Låste felt")
                } footer: {
                    Text("Felt du endrer manuelt blir låst og overskrives ikke ved oppdatering.")
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Rediger metadata")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Avbryt") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") { Task { await save() } }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear(perform: populate)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    private func populate() {
        guard title.isEmpty else { return }
        title = item.title
        year = item.year.map(String.init) ?? ""
        tagline = item.tagline ?? ""
        overview = item.overview ?? ""
        genres = item.genres.joined(separator: ", ")
        officialRating = item.officialRating ?? ""
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        var patch = ItemPatch()
        func changed(_ new: String, _ old: String?) -> String? {
            let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed == (old ?? "") ? nil : trimmed
        }
        patch.title = changed(title, item.title)
        patch.sortTitle = sortTitle.isEmpty ? nil : sortTitle
        if let y = Int(year), y != item.year { patch.year = y }
        patch.tagline = changed(tagline, item.tagline)
        patch.overview = changed(overview, item.overview)
        patch.officialRating = changed(officialRating, item.officialRating)
        let genreList = genres.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if genreList != item.genres { patch.genres = genreList }
        do {
            let updated = try await model.api.updateItem(item.id, patch)
            onUpdated(updated)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Intro / credits editor

struct SegmentEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ItemDetail
    let onSaved: () -> Void

    private struct EditableSegment: Identifiable {
        let id = UUID()
        var type: SegmentType
        var start: String
        var end: String
    }

    @State private var segments: [EditableSegment] = []
    @State private var loaded = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Text("Angi tider som m:ss eller t:mm:ss (desimaler tillatt). Lagrede tider erstatter manuelle segmenter for denne episoden/filmen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach($segments) { $segment in
                Section {
                    Picker("Type", selection: $segment.type) {
                        ForEach(SegmentType.allCases) { type in
                            Text(type.label).tag(type)
                        }
                    }
                    LabeledContent("Start") {
                        TextField("0:00", text: $segment.start)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Slutt") {
                        TextField("0:00", text: $segment.end)
                            .multilineTextAlignment(.trailing)
                    }
                    Button("Fjern", role: .destructive) {
                        segments.removeAll { $0.id == segment.id }
                    }
                } header: {
                    Text(segment.type.label)
                }
            }
            Section {
                Button {
                    segments.append(EditableSegment(type: .intro, start: "0:00", end: "1:30"))
                } label: {
                    Label("Legg til intro", systemImage: "plus.circle")
                }
                Button {
                    let start = max(0, (item.runtime ?? 0) - 120)
                    segments.append(EditableSegment(type: .credits, start: Format.preciseClock(start),
                                                    end: Format.preciseClock(item.runtime ?? start + 120)))
                } label: {
                    Label("Legg til rulletekst", systemImage: "plus.circle")
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Intro og rulletekst")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Avbryt") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") { Task { await save() } }
                    .disabled(isSaving || !loaded)
            }
        }
        .task { await load() }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private func load() async {
        guard !loaded else { return }
        let current = (try? await model.api.segments(item.id)) ?? item.segments
        segments = current.map {
            EditableSegment(type: $0.type, start: Format.preciseClock($0.start), end: Format.preciseClock($0.end))
        }
        loaded = true
    }

    private func save() async {
        var result: [MediaSegment] = []
        for segment in segments {
            guard let start = Format.parseTime(segment.start), let end = Format.parseTime(segment.end), end > start else {
                errorMessage = "Ugyldig tid for \(segment.type.label.lowercased()). Slutt må være etter start."
                return
            }
            result.append(MediaSegment(type: segment.type, start: start, end: end))
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await model.api.saveSegments(item.id, result)
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
