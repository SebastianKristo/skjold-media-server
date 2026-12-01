#if os(macOS)
import SwiftUI

// Personsiden, søkesiden, samlingene, «For deg» og «Favoritter» som på web (PersonPage.tsx, SearchPage.tsx,
// CollectionsPages.tsx, DiscoverPages.tsx).

// MARK: - Person

struct MacPersonPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let personId: String
    private var size = MacPosterSize()
    @State private var person: PersonDetail?
    @State private var extras = MacPersonExtras()
    @State private var error: String?
    @State private var expanded = false

    init(personId: String) {
        self.personId = personId
    }

    var body: some View {
        ScrollView {
            if let person {
                content(person)
            } else if let error {
                WebErrorState(message: error) { Task { await load() } }.padding(.top, 40)
            } else {
                WebLoader()
            }
        }
        .task(id: personId) { await load() }
    }

    private func content(_ p: PersonDetail) -> some View {
        let age = MacPersonPage.age(p.birthday, p.deathday)
        let jobs = extras.jobs?.isEmpty == false ? extras.jobs! : (p.knownFor.map { [Self.department[$0] ?? $0] } ?? [])
        let bio = p.biography ?? ""
        let movies = p.items.filter { $0.summary.type == .movie }
        let shows = p.items.filter { $0.summary.type != .movie }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 56) {
                MacArtwork(url: model.api.imageURL(p.profileUrl, width: 500), title: p.name, cornerRadius: WebUI.rSM)
                    .frame(width: 300, height: 450)
                    .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.name)
                        .font(.system(size: 36, weight: .bold))
                        .tracking(-0.7)
                        .textSelection(.enabled)
                    if !jobs.isEmpty {
                        Text(jobs.joined(separator: ", "))
                            .font(.web(WebUI.fsHeadline, .semibold))
                            .foregroundStyle(WebUI.text2)
                            .padding(.top, 6)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        if let born = Format.date(p.birthday) {
                            fact("Født", born + (p.deathday == nil ? age.map { " (\($0) år)" } ?? "" : ""))
                        }
                        if let died = Format.date(p.deathday) {
                            fact("Død", died + (age.map { " (\($0) år)" } ?? ""))
                        }
                        if let place = p.placeOfBirth, !place.isEmpty { fact("Fødested", place) }
                        if let aka = extras.alsoKnownAs, !aka.isEmpty { fact("Også kjent som", aka.prefix(3).joined(separator: ", ")) }
                    }
                    .padding(.top, 22)
                    if let links = extras.links, !links.isEmpty {
                        MacFlowLayout(spacing: 8) {
                            ForEach(links, id: \.url) { link in
                                Button {
                                    if let url = URL(string: link.url) { openURL(url) }
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(Self.linkLabel[link.kind] ?? link.kind)
                                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
                                    }
                                }
                                .buttonStyle(WebButtonStyle(height: 30, pill: true))
                            }
                        }
                        .padding(.top, 18)
                    }
                    if bio.isEmpty {
                        Text("Ingen biografi ennå. Den hentes fra TMDB – legg inn en TMDB-nøkkel under Innstillinger › Metadata og plugins, eller prøv igjen om litt.")
                            .font(.web(WebUI.fsBody))
                            .foregroundStyle(WebUI.text2)
                            .padding(.top, 22)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bio)
                                .font(.web(WebUI.fsBody))
                                .lineSpacing(5)
                                .lineLimit(expanded || bio.count <= 320 ? nil : 3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            if bio.count > 320 {
                                Button {
                                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(expanded ? "Mindre" : "Mer")
                                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold))
                                    }
                                    .font(.web(WebUI.fsControl, .semibold))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: 860, alignment: .leading)
                        .padding(.top, 22)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, WebUI.gutter)
            .padding(.top, 32)

            if p.items.isEmpty {
                WebEmptyState(systemImage: "film", title: "Ingen titler i biblioteket")
            } else {
                MacShelf(title: "Filmer og serier i bibliotekene", items: p.items, cardWidth: size.width) { credit in
                    MacPosterCard(item: credit.summary, subtitle: credit.role.isEmpty ? (credit.summary.year.map(String.init) ?? "") : credit.role)
                        .frame(width: size.width)
                }
                if !movies.isEmpty, !shows.isEmpty {
                    MacShelf(title: "Filmer", items: movies, cardWidth: size.width) { credit in
                        MacPosterCard(item: credit.summary,
                                      subtitle: [credit.summary.year.map(String.init), credit.role.isEmpty ? nil : credit.role]
                                          .compactMap { $0 }.joined(separator: " · "))
                            .frame(width: size.width)
                    }
                    MacShelf(title: "Serier", items: shows, cardWidth: size.width) { credit in
                        MacPosterCard(item: credit.summary, subtitle: credit.role.isEmpty ? (credit.summary.year.map(String.init) ?? "") : credit.role)
                            .frame(width: size.width)
                    }
                }
            }
        }
        .padding(.bottom, 40)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).foregroundStyle(WebUI.text2).frame(width: 146, alignment: .leading)
            Text(value)
        }
        .font(.web(WebUI.fsHeadline))
    }

    private static let department = ["Acting": "Skuespiller", "Directing": "Regissør", "Writing": "Manusforfatter", "Production": "Produsent"]
    private static let linkLabel = ["imdb": "IMDb", "tmdb": "TMDB", "instagram": "Instagram", "x": "X", "facebook": "Facebook",
                                    "tiktok": "TikTok", "youtube": "YouTube", "web": "Nettside"]

    static func age(_ birthday: String?, _ deathday: String?) -> Int? {
        guard let birthday, let born = MacRelative.parse(birthday) else { return nil }
        let end = deathday.flatMap(MacRelative.parse) ?? Date()
        return Calendar.current.dateComponents([.year], from: born, to: end).year
    }

    private func load() async {
        do {
            let (p, e) = try await model.api.macPerson(personId)
            person = p
            extras = e
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Søk

struct MacSearchPage: View {
    @Environment(AppModel.self) private var model
    let query: String
    private var size = MacPosterSize()
    @State private var results: SearchResults?
    @State private var shownQuery = ""
    @State private var searching = false

    init(query: String) {
        self.query = query
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MacPageHeader(title: shownQuery.isEmpty ? "Søk" : "Resultater for «\(shownQuery)»") {
                    if searching { ProgressView().controlSize(.small) }
                }
                .padding(.top, 8)
                if trimmed.isEmpty {
                    WebEmptyState(systemImage: "magnifyingglass", title: "Finn noe å se",
                                  message: "Søk etter filmer, serier, episoder og personer i bibliotekene. Trykk ⌘K for å søke fra hvor som helst.")
                } else if let results, results.isEmpty, !searching {
                    WebEmptyState(systemImage: "magnifyingglass", title: "Ingen treff for «\(shownQuery)»",
                                  message: "Sjekk stavemåten, eller prøv et annet ord.")
                } else if let results {
                    if !results.movies.isEmpty {
                        MacShelf(title: "Filmer", items: results.movies, cardWidth: size.width) { MacPosterCard(item: $0).frame(width: size.width) }
                    }
                    if !results.shows.isEmpty {
                        MacShelf(title: "Serier", items: results.shows, cardWidth: size.width) { MacPosterCard(item: $0).frame(width: size.width) }
                    }
                    if !results.episodes.isEmpty {
                        let w = size.width * 1.6
                        MacShelf(title: "Episoder", items: results.episodes, cardWidth: w) {
                            MacPosterCard(item: $0, variant: .thumb).frame(width: w)
                        }
                    }
                    if !results.people.isEmpty {
                        MacShelf(title: "Personer", items: results.people, cardWidth: WebUI.personWidth, spacing: 24) { person in
                            MacPersonCard(personId: person.id, name: person.name, role: person.knownFor, profileUrl: person.profileUrl)
                        }
                    }
                } else {
                    WebLoader()
                }
            }
            .padding(.bottom, 40)
        }
        .task(id: trimmed) {
            guard !trimmed.isEmpty else {
                results = nil
                shownQuery = ""
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            if let r = try? await model.api.search(trimmed), !Task.isCancelled {
                results = r
                shownQuery = trimmed
            }
        }
    }
}

// MARK: - Samlinger

struct MacCollectionsPage: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false
    @State private var version = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPageHeader(title: "Samlinger", subtitle: model.serverInfo?.name ?? "Skjold") {
                    Button {
                        creating = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                            Text("Ny samling")
                        }
                    }
                    .buttonStyle(WebButtonStyle(kind: .primary, height: 32))
                }
                MacCollectionsGrid(version: version)
                    .padding(.horizontal, WebUI.gutter)
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .sheet(isPresented: $creating) {
            MacNewCollectionSheet { version += 1 }
                .environment(model)
        }
    }
}

/// Flisene med samlingene (også fanen «Samlinger» på biblioteksidene).
struct MacCollectionsGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    var version = 0
    private var size = MacPosterSize()
    @State private var collections: [MacCollection]?
    @State private var error: String?

    init(version: Int = 0) {
        self.version = version
    }

    var body: some View {
        Group {
            if let collections {
                if collections.isEmpty {
                    WebEmptyState(systemImage: "square.stack", title: "Ingen samlinger ennå",
                                  message: "Lag en samling fra menyen på et kort («Legg til i samling …») eller med «Ny samling».")
                } else {
                    MacPosterGrid(minWidth: size.width * 1.13) {
                        ForEach(collections) { c in
                            MacCollectionTile(collection: c) { router.go(.collection(c.id)) }
                        }
                    }
                }
            } else if let error {
                WebErrorState(message: error) { Task { await load() } }
            } else {
                WebLoader()
            }
        }
        .task(id: "\(version)-\(model.libraryVersion)") { await load() }
    }

    private func load() async {
        do {
            collections = try await model.api.macCollections().collections
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct MacCollectionTile: View {
    @Environment(AppModel.self) private var model
    let collection: MacCollection
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay { mosaic }
                    .overlay(alignment: .topLeading) {
                        WebPill(text: collection.isServer ? "Server" : "Personlig", tone: collection.isServer ? WebUI.accentLight : .white)
                            .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).strokeBorder(WebUI.accent, lineWidth: 2).opacity(hovering ? 1 : 0))
                    .offset(y: hovering ? -3 : 0)
                VStack(alignment: .leading, spacing: 1) {
                    Text(collection.name).font(.web(WebUI.fsBody, .semibold)).lineLimit(1)
                    Text("\(collection.count) \(collection.count == 1 ? "tittel" : "titler")")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.2), value: hovering)
    }

    @ViewBuilder
    private var mosaic: some View {
        let posters = collection.posters.isEmpty ? [collection.posterUrl].compactMap { $0 } : collection.posters
        if posters.count >= 4 {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow {
                    MacArtwork(url: model.api.imageURL(posters[0], width: 240), cornerRadius: 0)
                    MacArtwork(url: model.api.imageURL(posters[1], width: 240), cornerRadius: 0)
                }
                GridRow {
                    MacArtwork(url: model.api.imageURL(posters[2], width: 240), cornerRadius: 0)
                    MacArtwork(url: model.api.imageURL(posters[3], width: 240), cornerRadius: 0)
                }
            }
        } else if let first = posters.first {
            MacArtwork(url: model.api.imageURL(first, width: 342), cornerRadius: 0)
        } else {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [webPlaceholderColor(collection.name), WebUI.placeholder], startPoint: .top, endPoint: .bottom)
                Text(collection.name)
                    .font(.web(WebUI.fsBody, .semibold))
                    .padding(20)
            }
        }
    }
}

struct MacCollectionPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let collectionId: String
    private var size = MacPosterSize()
    @State private var collection: MacCollection?
    @State private var error: String?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    init(collectionId: String) {
        self.collectionId = collectionId
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let collection {
                    MacPageHeader(title: collection.name,
                                  subtitle: collection.description ?? (collection.isServer ? "Serverens samling" : "Personlig samling"),
                                  showsSlider: true) {
                        Button {
                            if let first = collection.items.first { MacPlayback.play(first, model: model) }
                        } label: {
                            HStack(spacing: 6) { Image(systemName: "play.fill"); Text("Spill alle") }
                        }
                        .buttonStyle(WebButtonStyle(kind: .play, height: 32))
                        .disabled(collection.items.isEmpty)
                        Button {
                            if let pick = collection.items.randomElement() { MacPlayback.play(pick, model: model) }
                        } label: {
                            HStack(spacing: 6) { Image(systemName: "shuffle"); Text("Bland") }
                        }
                        .buttonStyle(WebButtonStyle(height: 32, pill: true))
                        .disabled(collection.items.isEmpty)
                        if collection.canEdit {
                            Menu {
                                Button("Gi nytt navn …") {
                                    newName = collection.name
                                    renaming = true
                                }
                                Button("Slett samlingen …", role: .destructive) { confirmDelete = true }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 17, weight: .semibold))
                                    .frame(width: 36, height: 36)
                                    .contentShape(Circle())
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                    }
                    if collection.items.isEmpty {
                        WebEmptyState(systemImage: "square.stack", title: "Samlingen er tom",
                                      message: "Legg til titler med «Legg til i samling …» i menyen på kortene.")
                    } else {
                        MacPosterGrid(minWidth: size.width) {
                            ForEach(collection.items) { item in MacPosterCard(item: item) }
                        }
                        .padding(.horizontal, WebUI.gutter)
                    }
                } else if let error {
                    WebErrorState(message: error) { Task { await load() } }
                } else {
                    WebLoader()
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .task(id: "\(collectionId)-\(model.libraryVersion)") { await load() }
        .alert("Gi nytt navn", isPresented: $renaming) {
            TextField("Navn", text: $newName)
            Button("Lagre") {
                Task {
                    try? await model.api.macRenameCollection(collectionId, name: newName)
                    await load()
                }
            }
            Button("Avbryt", role: .cancel) {}
        }
        .alert("Slette «\(collection?.name ?? "")»?", isPresented: $confirmDelete) {
            Button("Slett", role: .destructive) {
                Task {
                    try? await model.api.macDeleteCollection(collectionId)
                    router.show("Samlingen er slettet", tone: .success)
                    router.goBack()
                }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Titlene blir værende i biblioteket.")
        }
    }

    private func load() async {
        do {
            collection = try await model.api.macCollection(collectionId)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct MacNewCollectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onCreated: () -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ny samling").font(.web(WebUI.fsSubtitle, .bold))
            TextField("Navn", text: $name).textFieldStyle(.roundedBorder)
            TextField("Beskrivelse (valgfritt)", text: $description).textFieldStyle(.roundedBorder)
            if let error { Text(error).foregroundStyle(WebUI.danger).font(.web(WebUI.fsSmall)) }
            HStack {
                Spacer()
                Button("Avbryt") { dismiss() }.buttonStyle(.web)
                Button("Opprett") {
                    Task {
                        do {
                            try await model.api.macCreateCollection(name: name.trimmingCharacters(in: .whitespaces),
                                                                    description: description.isEmpty ? nil : description, itemIds: nil)
                            onCreated()
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.webPrimary)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

// MARK: - For deg

struct MacForYouPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    private var size = MacPosterSize()
    @State private var rows: [HomeRow]?
    @State private var error: String?

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MacPageHeader(title: "For deg", subtitle: "Forslag basert på det du har sett, favorittene dine og sjangrene du liker.")
                    .padding(.top, 8)
                if let rows {
                    if rows.isEmpty {
                        WebEmptyState(systemImage: "sparkles", title: "Ingen forslag ennå",
                                      message: "Se noen filmer eller serier, så får du personlige anbefalinger her.") {
                            Button("Til forsiden") { router.go(.start) }.buttonStyle(.web)
                        }
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        MacShelf(title: row.title, items: row.items, cardWidth: size.width) { MacPosterCard(item: $0).frame(width: size.width) }
                            .padding(.top, index == 0 ? -30 : 0)
                    }
                } else if let error {
                    WebErrorState(message: error) { Task { await load() } }
                } else {
                    WebLoader()
                }
            }
            .padding(.bottom, 40)
        }
        .task(id: model.libraryVersion) { await load() }
    }

    private func load() async {
        do {
            rows = try await model.api.macHome().rows.filter { !$0.items.isEmpty }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Favoritter

struct MacFavoritesPage: View {
    @Environment(AppModel.self) private var model
    private var size = MacPosterSize()
    @State private var items: [ItemSummary] = []
    @State private var total: Int?
    @State private var loading = false
    @State private var error: String?

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPageHeader(title: "Favoritter", subtitle: (total ?? 0) > 0 ? "\(total!) titler" : nil, showsSlider: true) { EmptyView() }
                if items.isEmpty {
                    if loading {
                        WebLoader()
                    } else if let error {
                        WebErrorState(message: error) { Task { await load(0) } }
                    } else if total == 0 {
                        WebEmptyState(systemImage: "bookmark", title: "Ingen favoritter ennå",
                                      message: "Trykk på bokmerket på en film eller serie for å samle den her.")
                    }
                } else {
                    MacPosterGrid(minWidth: size.width) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            MacPosterCard(item: item)
                                .onAppear { if index >= items.count - 10 { Task { await load(items.count) } } }
                        }
                    }
                    .padding(.horizontal, WebUI.gutter)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .task(id: model.libraryVersion) { await load(0) }
    }

    private func load(_ offset: Int) async {
        if offset > 0 {
            guard !loading, let total, items.count < total else { return }
        }
        loading = true
        defer { loading = false }
        var q = MacItemQuery()
        q.favorite = true
        q.types = ["movie", "show", "season", "episode"]
        q.limit = 60
        q.offset = offset
        do {
            let page = try await model.api.macItems(q)
            items = offset == 0 ? page.items : items + page.items
            total = page.total
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif
