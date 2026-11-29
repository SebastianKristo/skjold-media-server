import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    @State private var query = ""
    @State private var results: SearchResults?
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var genres: [Genre] = []
    /// Whether Sonarr/Radarr found anything for a query («Ikke i biblioteket»).
    @State private var arrFound: [String: Bool] = [:]

    var body: some View {
        Group {
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                suggestions
            } else if let results, results.isEmpty, !isSearching, !model.arrEnabled {
                ContentUnavailableView.search(text: trimmed)
            } else if let results {
                resultsView(results, query: trimmed)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage)
            } else {
                LoadingView()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Søk")
        .searchable(text: $query, prompt: "Filmer, serier, episoder og personer")
        .autocorrectionDisabled()
        .task(id: query) { await search() }
        .task { await loadGenres() }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            results = nil
            return
        }
        // Debounce typing.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            results = try await model.api.search(text)
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
            results = nil
        }
    }

    private func loadGenres() async {
        guard genres.isEmpty else { return }
        let movies = (try? await model.api.genres(type: "movie")) ?? []
        genres = movies.sorted { ($0.count ?? 0) > ($1.count ?? 0) }
    }

    // MARK: Suggestions (genre tiles)

    @ViewBuilder
    private var suggestions: some View {
        if genres.isEmpty {
            ContentUnavailableView("Søk i biblioteket", systemImage: "magnifyingglass",
                                   description: Text("Finn filmer, serier, episoder og skuespillere."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Utforsk sjangre")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.thumbWidth * 0.8), spacing: layout.cardSpacing)],
                              spacing: layout.cardSpacing) {
                        ForEach(genres) { genre in
                            MediaCard(action: .navigate(.library(.movies, genre: genre.name))) {
                                ZStack(alignment: .bottomLeading) {
                                    ArtworkView(url: model.api.imageURL(genre.backdropUrl, width: ImageWidth.thumb),
                                                aspectRatio: 16.0 / 9.0, placeholderSymbol: "film.stack")
                                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                                        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                                    Text(genre.name)
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                        .padding(12)
                                }
                            } caption: {
                                EmptyView()
                            }
                        }
                    }
                    .padding(.horizontal, layout.gutter)
                }
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: Results

    private func resultsView(_ results: SearchResults, query: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: layout.shelfSpacing) {
                Shelf("Filmer", items: results.movies) { item in
                    PosterCard(item: item, width: layout.posterWidth)
                }
                Shelf("Serier", items: results.shows) { item in
                    PosterCard(item: item, width: layout.posterWidth)
                }
                Shelf("Episoder", items: results.episodes) { item in
                    ThumbCard(item: item, width: layout.thumbWidth, playsOnTap: false)
                }
                Shelf("Personer", items: results.people) { person in
                    PersonCircle(personId: person.id, name: person.name, detail: person.knownFor,
                                 profileUrl: person.profileUrl, size: layout.castSize)
                }
                if model.arrEnabled {
                    NotInLibrarySection(query: query) { found in arrFound[query] = found }
                }
                if results.isEmpty && !isSearching && arrFound[query] == false {
                    ContentUnavailableView.search(text: query)
                        .padding(.top, 40)
                }
            }
            .padding(.vertical, 16)
        }
    }
}
