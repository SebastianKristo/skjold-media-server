#if os(tvOS)
import SwiftUI

// Søk på Apple TV: systemets søkefelt og tastatur (`.searchable`), så fjernkontrollens mikrofon kan brukes – trykk på
// mikrofonen i tastaturet, eller hold inne mikrofonknappen mens feltet er i fokus, og si det du leter etter.
// Under tastaturet: nylige søk som brikker (hold inne for å fjerne ett, eller «Tøm søkehistorikk»), og «Populære søk»
// som plakater når feltet er tomt. Resultatene (Filmer, Serier, Episoder, Personer) oppdateres mens du skriver eller
// snakker. Bruker /api/search.

struct TVSearchView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tvRecentSearches") private var recentStorage = ""
    @State private var query = ""
    @State private var results: SearchResults?
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var popular: [ItemSummary] = []
    @FocusState private var focusedKey: String?
    @Namespace private var focusNamespace

    private static let maxRecent = 8

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    private var recent: [String] {
        recentStorage.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 26) {
                if !recent.isEmpty { recentChips }
                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).tvGutter()
                if trimmed.isEmpty {
                    suggestions
                } else {
                    resultsSection
                }
            }
            .padding(.top, TVChrome.barHeight + 10)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .focusScope(focusNamespace)
        // Systemets søkefelt med tastatur og diktering (mikrofon). Teksten herfra går rett inn i det samme søket.
        .searchable(text: $query, prompt: Text("Søk etter filmer, serier og personer"))
        .onSubmit(of: .search) {
            if !trimmed.isEmpty { remember(trimmed) }
        }
        .background(alignment: .top) {
            ZStack {
                Brand.background
                RadialGradient(colors: [Brand.gold.opacity(0.14), .clear], center: .topTrailing, startRadius: 0, endRadius: 1100)
            }
            .ignoresSafeArea()
        }
        .task(id: query) { await search() }
        .task { await loadPopular() }
        .onChange(of: focusedKey) { _, key in
            // Moving into the results counts as using the search: remember it.
            if let key, key.hasPrefix("r-"), !trimmed.isEmpty { remember(trimmed) }
        }
    }

    /// Hint om tale under feltet.
    private var voiceHint: some View {
        Label("Hold inne mikrofonknappen på fjernkontrollen for å snakke", systemImage: "mic.fill")
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .labelStyle(TVHintLabelStyle())
            .tvGutter()
    }

    // MARK: Recent searches

    private var recentChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(recent, id: \.self) { text in
                    Button { query = text } label: {
                        Label(text, systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(TVChipStyle())
                    .focused($focusedKey, equals: "h-" + text)
                    .contextMenu {
                        Button(role: .destructive) { forget(text) } label: { Label("Fjern fra historikken", systemImage: "trash") }
                    }
                    .accessibilityHint("Hold inne for å fjerne")
                }
                Button { recentStorage = "" } label: {
                    Label("Tøm søkehistorikk", systemImage: "xmark")
                }
                .buttonStyle(TVChipStyle(subtle: true))
                .focused($focusedKey, equals: "h-clear")
            }
            .tvGutter()
            .padding(.vertical, 10)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private func remember(_ text: String) {
        var list = recent.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        list.insert(text, at: 0)
        recentStorage = list.prefix(Self.maxRecent).joined(separator: "\n")
    }

    private func forget(_ text: String) {
        recentStorage = recent.filter { $0 != text }.joined(separator: "\n")
    }

    // MARK: Suggestions

    @ViewBuilder
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Du kan søke etter filmer, serier, episoder og personer.")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .tvGutter()
            voiceHint
        }
        if !popular.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Populære søk")
                    .font(.sora(31, .semibold))
                    .foregroundStyle(.white)
                    .tvGutter()
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(TVChrome.posterWidth), spacing: 44, alignment: .top), count: 6),
                          alignment: .leading, spacing: 50) {
                    ForEach(popular) { item in
                        TVPosterCard(item: item, focusKey: "p-" + item.id, focus: $focusedKey)
                    }
                }
                .tvGutter()
                .padding(.vertical, 20)
            }
            .focusSection()
        }
    }

    // MARK: Results

    @ViewBuilder
    private var resultsSection: some View {
        if isSearching, results != nil {
            ProgressView().tvGutter()
        }
        if let results {
            if results.isEmpty && !isSearching {
                ContentUnavailableView.search(text: trimmed)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
            } else {
                VStack(alignment: .leading, spacing: 30) {
                    if !results.movies.isEmpty {
                        TVShelfRow(row: TVRowModel(id: "r-movies", title: "Filmer", items: results.movies), focus: $focusedKey, namespace: focusNamespace)
                    }
                    if !results.shows.isEmpty {
                        TVShelfRow(row: TVRowModel(id: "r-shows", title: "Serier", items: results.shows), focus: $focusedKey, namespace: focusNamespace)
                    }
                    if !results.episodes.isEmpty {
                        TVShelfRow(row: TVRowModel(id: "r-episodes", title: "Episoder", style: .thumb, items: results.episodes),
                                   focus: $focusedKey, namespace: focusNamespace)
                    }
                    if !results.people.isEmpty {
                        peopleRow(results.people)
                    }
                }
            }
        } else if let errorMessage {
            ErrorStateView(message: errorMessage) { Task { await search() } }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        }
    }

    private func peopleRow(_ people: [Person]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Personer")
                .font(.sora(31, .semibold))
                .foregroundStyle(.white)
                .tvGutter()
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(people) { person in
                        PersonCircle(personId: person.id, name: person.name, detail: person.knownFor,
                                     profileUrl: person.profileUrl, size: 160)
                    }
                }
                .tvGutter()
                .padding(.vertical, 26)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    // MARK: Loading

    private func search() async {
        let text = trimmed
        guard !text.isEmpty else {
            results = nil
            errorMessage = nil
            return
        }
        // Wait for a pause in typing.
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await model.api.search(text)
            guard !Task.isCancelled else { return }
            results = found
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadPopular() async {
        guard popular.isEmpty else { return }
        if let home = try? await model.api.home() {
            var items = home.popular
            if items.isEmpty, let row = home.rows.first(where: { $0.reason == "popular" }) { items = row.items }
            if !items.isEmpty {
                popular = Array(items.prefix(18))
                return
            }
        }
        var query = ItemQuery()
        query.types = ["movie", "show"]
        query.sort = .rating
        query.ascending = false
        query.limit = 18
        popular = (try? await model.api.items(query))?.items ?? []
    }
}

/// Ikon og tekst på én linje, ikonet i Skjold-gull (hintet om tale).
struct TVHintLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.icon.foregroundStyle(Brand.goldLight)
            configuration.title
        }
    }
}

/// Glass chip (recent searches): white when focused.
struct TVChipStyle: ButtonStyle {
    var subtle = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, subtle: subtle)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let subtle: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(isFocused ? Color.black : Color.white.opacity(subtle ? 0.65 : 0.9))
                .padding(.horizontal, 22)
                .frame(height: 56)
                .skjoldGlass(.clear, in: Capsule(), tint: isFocused ? Color.white : Color.white.opacity(subtle ? 0.03 : 0.08), interactive: true)
                .scaleEffect(configuration.isPressed ? 0.95 : (isFocused ? 1.06 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 12, y: 6)
                .animation(.spring(duration: 0.22), value: isFocused)
                .contentShape(Capsule())
        }
    }
}
#endif
