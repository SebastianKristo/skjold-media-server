import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    @State private var home: HomeResponse?
    @State private var errorMessage: String?
    @State private var showSettings = false

    var body: some View {
        Group {
            if let home {
                content(home)
            } else if let errorMessage {
                offlineState(errorMessage)
            } else {
                LoadingView()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Hjem")
        .inlineNavigationTitle()
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let name = model.user?.displayName { Text(name) }
                    if model.profilesEnabled {
                        Button { model.showProfilePicker = true } label: { Label("Bytt profil", systemImage: "person.2.circle") }
                    }
                    Button { showSettings = true } label: { Label("Innstillinger", systemImage: "gearshape") }
                } label: {
                    CurrentProfileAvatar(size: 32)
                }
                .accessibilityLabel("Profil")
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Ferdig") { showSettings = false }
                        }
                    }
            }
        }
        #endif
        .task(id: model.libraryVersion) { await load() }
        .skjoldRefreshable { await load() }
    }

    private func load() async {
        do {
            let response = try await model.api.home()
            home = response
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if home == nil { errorMessage = error.localizedDescription }
        }
    }

    @ViewBuilder
    private func content(_ home: HomeResponse) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: layout.shelfSpacing) {
                if !home.featured.isEmpty {
                    HeroCarousel(items: home.featured)
                } else {
                    Color.clear.frame(height: 8)
                }

                Shelf("Fortsett å se", items: home.continueWatching) { item in
                    ThumbCard(item: item, width: layout.thumbWidth)
                }
                .environment(\.itemRowKey, "continue")
                Shelf("Neste episode", items: home.nextUp) { item in
                    ThumbCard(item: item, width: layout.thumbWidth)
                }
                Shelf("Nylig lagt til – Filmer", items: home.recentMovies) { item in
                    PosterCard(item: item, width: layout.posterWidth)
                }
                Shelf("Nylig lagt til – Serier", items: home.recentShows) { item in
                    PosterCard(item: item, width: layout.posterWidth)
                }
                ForEach(Array(home.rows.enumerated()), id: \.offset) { _, row in
                    Shelf(row.title, items: row.items) { item in
                        PosterCard(item: item, width: layout.posterWidth)
                    }
                }

                if isEmpty(home) {
                    ContentUnavailableView("Biblioteket er tomt",
                                           systemImage: "film.stack",
                                           description: Text("Legg til et bibliotek i serverens administrasjon, så dukker filmer og serier opp her."))
                        .padding(.top, 60)
                }
            }
            .padding(.bottom, 48)
        }
        .skjoldSoftScrollEdge()
        #if os(iOS)
        .ignoresSafeArea(edges: home.featured.isEmpty ? [] : .top)
        #endif
    }

    private func isEmpty(_ home: HomeResponse) -> Bool {
        home.featured.isEmpty && home.continueWatching.isEmpty && home.nextUp.isEmpty
            && home.recentMovies.isEmpty && home.recentShows.isEmpty && home.rows.allSatisfy { $0.items.isEmpty }
    }

    @ViewBuilder
    private func offlineState(_ message: String) -> some View {
        ContentUnavailableView {
            Label(model.network.isConnected ? "Får ikke kontakt med serveren" : "Du er frakoblet",
                  systemImage: model.network.isConnected ? "server.rack" : "wifi.slash")
        } description: {
            Text(message)
        } actions: {
            Button("Prøv igjen") {
                errorMessage = nil
                Task { await load() }
            }
            .skjoldPrimaryButton()
            #if !os(tvOS)
            Button("Gå til nedlastinger") { model.selectedTab = .downloads }
                .skjoldSecondaryButton()
            #endif
        }
    }
}

// MARK: - Hero carousel

struct HeroCarousel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    let items: [ItemDetail]
    @State private var currentId: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { item in
                        HeroPage(item: item)
                            .containerRelativeFrame(.horizontal)
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentId)
            .frame(height: layout.heroHeight)

            if items.count > 1 {
                pageIndicator
                    .padding(.bottom, 12)
            }
        }
        #if os(macOS)
        .overlay(alignment: .leading) { arrow(-1) }
        .overlay(alignment: .trailing) { arrow(1) }
        #endif
        #if !os(tvOS)
        .task(id: items.map(\.id)) {
            // Auto-advance every 8 s (not on tvOS where it would fight the focus engine).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.6)) { step(1) }
            }
        }
        #endif
    }

    private var currentIndex: Int {
        items.firstIndex(where: { $0.id == currentId }) ?? 0
    }

    private func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        let next = (currentIndex + delta + items.count) % items.count
        currentId = items[next].id
    }

    private var pageIndicator: some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                Capsule()
                    .fill(item.id == (currentId ?? items.first?.id) ? Theme.accent : Color.white.opacity(0.4))
                    .frame(width: item.id == (currentId ?? items.first?.id) ? 18 : 6, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .skjoldGlass(.clear, in: Capsule())
        .animation(.spring(duration: 0.35), value: currentId)
        .accessibilityHidden(true)
    }

    #if os(macOS)
    private func arrow(_ delta: Int) -> some View {
        Button {
            withAnimation(.easeInOut) { step(delta) }
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.title2.weight(.semibold))
                .frame(width: 40, height: 40)
                .skjoldGlass(.clear, in: Circle(), interactive: true)
        }
        .skjoldPlainButton()
        .padding(.horizontal, 16)
        .opacity(items.count > 1 ? 1 : 0)
    }
    #endif
}

private struct HeroPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    @Environment(\.navigate) private var navigate
    let item: ItemDetail

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { RemoteImage(url: model.api.imageURL(item.backdropUrl, width: ImageWidth.backdrop), placeholderSymbol: nil) }
                .clipped()
                .skjoldBackgroundExtension()
                .accessibilityHidden(true)

            LinearGradient(stops: [
                .init(color: Theme.background.opacity(0), location: 0.35),
                .init(color: Theme.background.opacity(0.75), location: 0.75),
                .init(color: Theme.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 14) {
                titleView
                metadata
                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: 560, alignment: .leading)
                }
                buttons
            }
            .padding(.horizontal, layout.gutter)
            .padding(.bottom, 44)
        }
        .frame(height: layout.heroHeight)
        .clipped()
    }

    @ViewBuilder
    private var titleView: some View {
        if let logo = item.logoUrl {
            RemoteImage(url: model.api.imageURL(logo, width: ImageWidth.logo), contentMode: .fit, placeholderSymbol: nil)
                .frame(maxWidth: layout.heroHeight * 0.6, maxHeight: layout.heroHeight * 0.18, alignment: .bottomLeading)
                .accessibilityLabel(item.title)
        } else {
            Text(item.title)
                .font(.largeTitle.weight(.bold))
                .lineLimit(2)
        }
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            if let rating = Format.rating(item.rating) {
                Label(rating, systemImage: "star.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
            }
            if let year = item.year { MetaPill(text: String(year)) }
            if let age = item.officialRating, !age.isEmpty { MetaPill(text: age) }
            ForEach(item.genres.prefix(2), id: \.self) { genre in
                MetaPill(text: genre)
            }
        }
    }

    private var buttons: some View {
        GlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    play()
                } label: {
                    Label(playTitle, systemImage: "play.fill")
                        .padding(.horizontal, 6)
                }
                .skjoldPrimaryButton()

                Button {
                    navigate(.item(item.id))
                } label: {
                    Label("Mer info", systemImage: "info.circle")
                        .padding(.horizontal, 6)
                }
                .skjoldSecondaryButton()
            }
            .largeControlSize()
        }
    }

    private var playTitle: String {
        if item.type == .show {
            if let next = item.nextUp, next.userData.isResumable { return "Fortsett" }
            return "Spill av"
        }
        return item.userData.isResumable ? "Fortsett" : "Spill av"
    }

    private func play() {
        if item.type == .show {
            if let next = item.nextUp {
                model.play(next.id)
            } else {
                navigate(.item(item.id))
            }
        } else {
            model.play(item.id)
        }
    }
}
