import SwiftUI

// MARK: - Small building blocks

struct ProgressBar: View {
    let value: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3))
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(value * 100)) prosent")
    }
}

/// Small progress ring for the white play capsule (iPad «Fortsett S3 · E22»): grey track, black progress.
struct ResumeRing: View {
    let progress: Double
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().stroke(Color.black.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(progress, 0.02), 1))
                .stroke(Color.black, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(progress * 100)) prosent")
    }
}

/// Uppercase metadata pill ("4K", "HDR10", "15").
struct MetaPill: View {
    let text: String
    var prominent = false

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.5)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(prominent ? Color.black : Color.primary)
            .skjoldGlass(.clear, in: Capsule(), tint: prominent ? Theme.accent : nil)
    }
}

struct PlayedBadge: View {
    let item: ItemSummary

    var body: some View {
        if item.userData.played {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Theme.played)
                .font(.title3)
                .shadow(radius: 2)
                .accessibilityLabel("Sett")
        } else if let count = item.unplayedCount, count > 0, item.type == .show || item.type == .season {
            Text("\(count)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .skjoldGlass(in: Capsule(), tint: Theme.accent)
                .accessibilityLabel("\(count) usette")
        }
    }
}

struct SectionTitle: View {
    let title: String
    @Environment(\.layout) private var layout

    var body: some View {
        Text(title)
            .font(.title2.weight(.bold))
            .padding(.horizontal, layout.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Cards

enum CardAction {
    case navigate(Route)
    case perform(() -> Void)
}

/// A focusable/tappable card. On tvOS only the artwork gets the `.card` platter and the caption sits
/// below it; elsewhere the whole stack is one plain button.
struct MediaCard<Artwork: View, Caption: View>: View {
    let action: CardAction
    let artwork: Artwork
    let caption: Caption

    init(action: CardAction, @ViewBuilder artwork: () -> Artwork, @ViewBuilder caption: () -> Caption) {
        self.action = action
        self.artwork = artwork()
        self.caption = caption()
    }

    var body: some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 16) {
            button { artwork }
                .buttonStyle(.card)
            caption
        }
        #else
        button {
            VStack(alignment: .leading, spacing: 6) {
                artwork
                caption
            }
            .contentShape(Rectangle())
        }
        .skjoldCardPress()
        #endif
    }

    @ViewBuilder
    private func button<L: View>(@ViewBuilder label: () -> L) -> some View {
        switch action {
        case .navigate(let route):
            NavigationLink(value: route) { label() }
        case .perform(let perform):
            Button(action: perform) { label() }
        }
    }
}

struct PosterCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    var width: CGFloat?
    var caption: String?

    var body: some View {
        MediaCard(action: .navigate(.item(item.id))) {
            ArtworkView(url: model.api.imageURL(item.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                        placeholderSymbol: item.type == .movie ? "film" : "tv")
                .overlay(alignment: .topTrailing) {
                    PlayedBadge(item: item).padding(6)
                }
                .overlay(alignment: .bottom) {
                    if item.userData.isResumable {
                        ProgressBar(value: item.userData.progress).padding(8)
                    }
                }
                .skjoldZoomSource(item.id)
        } caption: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let sub = caption ?? item.posterCaption {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width)
        .itemContextMenu(item)
        .accessibilityLabel(item.title)
    }
}

/// 16:9 card used for "Fortsett å se" / "Neste episode" / episode shelves.
struct ThumbCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    var width: CGFloat?
    var playsOnTap = true

    var body: some View {
        MediaCard(action: playsOnTap ? .perform({ model.play(item.id) }) : .navigate(.item(item.id))) {
            ArtworkView(url: model.api.imageURL(item.landscapeImagePath, width: ImageWidth.thumb), aspectRatio: 16.0 / 9.0,
                        placeholderSymbol: "play.rectangle")
                .overlay(alignment: .bottom) {
                    if item.userData.isResumable {
                        ProgressBar(value: item.userData.progress).padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    PlayedBadge(item: item).padding(6)
                }
                .skjoldZoomSource(item.id)
        } caption: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.cardTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let line = secondaryLine {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                // «Neste episode» / «Fortsett å se»: «52 min · ★ 7,3»
                if item.type == .episode, let facts = item.episodeFacts {
                    Text(facts)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width)
        .itemContextMenu(item)
        .accessibilityLabel([item.cardTitle, secondaryLine, item.type == .episode ? item.episodeFacts : nil].compactMap { $0 }.joined(separator: ", "))
    }

    private var secondaryLine: String? {
        if item.userData.isResumable, item.type == .movie {
            return Format.remaining(position: item.userData.position, runtime: item.runtime)
        }
        return item.cardSubtitle
    }
}

/// Circular portrait for cast rows and people results.
struct PersonCircle: View {
    @Environment(AppModel.self) private var model
    let personId: String
    let name: String
    let detail: String?
    let profileUrl: String?
    let size: CGFloat

    var body: some View {
        let portrait = RemoteImage(url: model.api.imageURL(profileUrl, width: ImageWidth.profile), placeholderSymbol: "person.fill")
            .frame(width: size, height: size)
            .clipShape(Circle())

        let caption = VStack(spacing: 2) {
            Text(name)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: size + 16)

        #if os(tvOS)
        VStack(spacing: 12) {
            NavigationLink(value: Route.person(personId)) { portrait }
                .buttonStyle(.borderless)
            caption
        }
        #else
        NavigationLink(value: Route.person(personId)) {
            VStack(spacing: 8) {
                portrait
                caption
            }
        }
        .skjoldCardPress()
        #endif
    }
}

// MARK: - Shelves

/// Horizontal shelf with a title. Focus scaling on tvOS is not clipped.
struct Shelf<Items: RandomAccessCollection, Card: View>: View where Items.Element: Identifiable {
    let title: String
    let items: Items
    let card: (Items.Element) -> Card

    @Environment(\.layout) private var layout

    init(_ title: String, items: Items, @ViewBuilder card: @escaping (Items.Element) -> Card) {
        self.title = title
        self.items = items
        self.card = card
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: layout.cardSpacing) {
                        // The first cards fade and rise in once, the first time the shelf appears (Motion.swift).
                        StaggeredForEach(items) { item in
                            card(item)
                        }
                    }
                    .padding(.horizontal, layout.gutter)
                    #if os(tvOS)
                    .padding(.vertical, 24)
                    #endif
                }
                .scrollClipDisabled()
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
    }
}

/// «Skuespillere og team»: the people behind the camera first, a thin line marked SKUESPILLERE, then the cast – one
/// horizontal row like the other shelves.
struct CreditShelf<Card: View>: View {
    let title: String
    let crew: [Credit]
    let cast: [Credit]
    /// Height of the portrait the divider lines up with.
    let portrait: CGFloat
    let card: (Credit) -> Card

    @Environment(\.layout) private var layout

    init(_ title: String, crew: [Credit], cast: [Credit], portrait: CGFloat, @ViewBuilder card: @escaping (Credit) -> Card) {
        self.title = title
        self.crew = crew
        self.cast = cast
        self.portrait = portrait
        self.card = card
    }

    var body: some View {
        if !crew.isEmpty || !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: layout.cardSpacing) {
                        ForEach(crew) { card($0) }
                        if !crew.isEmpty && !cast.isEmpty {
                            CreditDivider(height: portrait)
                        }
                        ForEach(cast) { card($0) }
                    }
                    .padding(.horizontal, layout.gutter)
                    #if os(tvOS)
                    .padding(.vertical, 24)
                    #endif
                }
                .scrollClipDisabled()
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
    }
}

/// Thin vertical line with «SKUESPILLERE» written upwards next to it, between the crew and the cast.
struct CreditDivider: View {
    let height: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Theme.separator)
                .frame(width: 1, height: height)
            Text(verbatim: "SKUESPILLERE")
                .font(.plexMono(height > 120 ? 15 : 10, medium: true))
                .tracking(2)
                .foregroundStyle(.secondary)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: height > 120 ? 18 : 12, height: height)
        }
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }
}

// MARK: - States

struct ErrorStateView: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label("Noe gikk galt", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if let retry {
                Button("Prøv igjen", action: retry)
                    .skjoldPrimaryButton()
            }
        }
    }
}

struct LoadingView: View {
    var body: some View {
        ProgressView()
            .largeControlSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Fades in after a short pause, so a fast load never flashes a spinner.
            .skjoldAppear(delay: 0.25)
    }
}

// MARK: - Context menu

private struct ItemContextMenuModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    let item: ItemSummary

    func body(content: Content) -> some View {
        content.contextMenu {
            if item.type == .movie || item.type == .episode {
                Button {
                    model.play(item.id)
                } label: {
                    Label(item.userData.isResumable ? "Fortsett" : "Spill av", systemImage: "play.fill")
                }
                if item.userData.isResumable {
                    Button {
                        model.play(item.id, startPosition: 0)
                    } label: {
                        Label("Spill fra start", systemImage: "backward.end.fill")
                    }
                }
            }
            if item.type != .unknown {
                PartyMenuButton(item: item)
            }
            Button {
                navigate(.item(item.id))
            } label: {
                Label("Vis detaljer", systemImage: "info.circle")
            }
            if item.type == .episode, let showId = item.showId {
                Button {
                    navigate(.item(showId))
                } label: {
                    Label("Gå til serien", systemImage: "tv")
                }
            }
            Button {
                Task { await model.togglePlayed(item) }
            } label: {
                Label(item.userData.played ? "Marker som usett" : "Marker som sett",
                      systemImage: item.userData.played ? "eye.slash" : "checkmark.circle")
            }
            Button {
                Task { await model.toggleFavorite(item) }
            } label: {
                Label(item.userData.favorite ? "Fjern fra favoritter" : "Legg til i favoritter",
                      systemImage: item.userData.favorite ? "heart.slash" : "heart")
            }
        }
    }
}

extension View {
    func itemContextMenu(_ item: ItemSummary) -> some View {
        modifier(ItemContextMenuModifier(item: item))
    }
}
