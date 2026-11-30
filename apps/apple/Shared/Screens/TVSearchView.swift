#if os(tvOS)
import SwiftUI

// Søk på Apple TV: søkefelt øverst med én vannrett tastaturrad (a–å, 123, mellomrom, slett), nylige søk som brikker
// (hold inne for å fjerne ett, eller «Tøm søkehistorikk»), og «Populære søk» som plakater når feltet er tomt.
// Resultatene (Filmer, Serier, Episoder, Personer) oppdateres mens du skriver. Bruker /api/search.

struct TVSearchView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tvRecentSearches") private var recentStorage = ""
    @State private var query = ""
    @State private var digits = false
    @State private var results: SearchResults?
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var popular: [ItemSummary] = []
    @FocusState private var focusedKey: String?
    @Namespace private var focusNamespace

    private static let letters: [String] = "abcdefghijklmnopqrstuvwxyzæøå".map { String($0) }
    private static let numbers: [String] = "1234567890".map { String($0) }
    private static let maxRecent = 8

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    private var recent: [String] {
        recentStorage.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 26) {
                field
                keyboard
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

    // MARK: Field + keyboard

    private var field: some View {
        HStack(spacing: 22) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Brand.goldLight)
            HStack(spacing: 2) {
                Text(query.isEmpty ? "Søk" : query)
                    .font(.sora(50, .semibold))
                    .foregroundStyle(query.isEmpty ? Color.white.opacity(0.4) : Color.white)
                    .lineLimit(1)
                // Caret
                RoundedRectangle(cornerRadius: 2)
                    .fill(Brand.goldLight)
                    .frame(width: 4, height: 52)
                    .opacity(focusedKey?.hasPrefix("k-") == true ? 1 : 0.35)
            }
            Spacer(minLength: 0)
            if isSearching {
                ProgressView()
            }
        }
        .tvGutter()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(query.isEmpty ? "Søk" : "Søk: \(query)")
    }

    private var keyboard: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("k-mode", wide: true) { digits.toggle() } label: {
                    Text(digits ? "abc" : "123").font(.plexMono(22, medium: true))
                }
                .accessibilityLabel(digits ? "Bokstaver" : "Tall")
                key("k-space", wide: true) { type(" ") } label: {
                    Text("mellomrom").font(.plexMono(20, medium: true))
                }
                .accessibilityLabel("Mellomrom")
                ForEach(digits ? Self.numbers : Self.letters, id: \.self) { letter in
                    key("k-" + letter, prefersDefault: letter == "a") { type(letter) } label: {
                        Text(letter).font(.system(size: 34, weight: .medium))
                    }
                }
                key("k-delete", wide: true) { deleteLast() } label: {
                    Image(systemName: "delete.left").font(.system(size: 28, weight: .semibold))
                }
                .accessibilityLabel("Slett")
                .contextMenu {
                    Button(role: .destructive) { query = "" } label: { Label("Tøm feltet", systemImage: "xmark") }
                }
            }
            .tvGutter()
            .padding(.vertical, 14)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private func key<KeyLabel: View>(_ id: String, wide: Bool = false, prefersDefault: Bool = false, action: @escaping () -> Void,
                                  @ViewBuilder label: () -> KeyLabel) -> some View {
        Button(action: action) { label() }
            .buttonStyle(TVKeyStyle(wide: wide))
            .focused($focusedKey, equals: id)
            .prefersDefaultFocus(prefersDefault, in: focusNamespace)
    }

    private func type(_ text: String) {
        guard query.count < 60 else { return }
        if text == " ", query.isEmpty || query.hasSuffix(" ") { return }
        query += text
    }

    private func deleteLast() {
        guard !query.isEmpty else { return }
        query.removeLast()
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
        Text("Du kan søke etter filmer, serier, episoder og personer.")
            .font(.system(size: 26, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .tvGutter()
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

/// One key in the keyboard row: plain letter, white rounded key with black text when focused.
struct TVKeyStyle: ButtonStyle {
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, wide: wide)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let wide: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white.opacity(0.88))
                .padding(.horizontal, wide ? 18 : 0)
                .frame(minWidth: 48)
                .frame(height: 66)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isFocused ? Color.white : Color.white.opacity(wide ? 0.1 : 0))
                }
                .scaleEffect(configuration.isPressed ? 0.92 : (isFocused ? 1.18 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 12, y: 6)
                .animation(.spring(duration: 0.2), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
