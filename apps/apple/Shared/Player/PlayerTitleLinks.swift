import SwiftUI
#if os(macOS)
import AppKit
#endif

// Tittelen i spilleren er lenker (eierens ønske 2.12.2026): serienavnet (eller filmnavnet) åpner serien (filmen),
// «S3» åpner sesongen, og «E9» og episodenavnet (3.12.2026) åpner episoden. Samme regel som web (web/src/player/titleLinks.ts) og Android.
// Spilleren ber appen om siden med `AppModel.openItem(_:)`; navigasjonen bak spilleren (TabRoot på iPhone/iPad,
// TV-stakkene, Mac-ruteren) åpner den.

/// Én del av tittelen: teksten, siden den åpner (nil når vi ikke vet hvor den er) og hva siden er («serien Doc»).
struct PlayerTitleLink: Hashable {
    let label: String
    let itemId: String?
    let target: String

    /// Det VoiceOver sier og verktøytipset på Mac: «Åpne serien Doc».
    var accessibilityLabel: String { "Åpne \(target)" }
    /// Raden i «Gå til»-menyen på Apple TV: «Serien Doc».
    var menuTitle: String { target.prefix(1).uppercased() + target.dropFirst() }
}

struct PlayerTitleLinks: Hashable {
    let title: PlayerTitleLink
    let season: PlayerTitleLink?
    let episode: PlayerTitleLink?
    /// Episodenavnet («Fire Fight»), også en lenke til episoden. Nil for filmer og generiske navn («Episode 5»).
    let name: PlayerTitleLink?

    /// Filmer (og alt som ikke er episoder) har bare navnet.
    init(item: ItemSummary) {
        guard item.type == .episode else {
            title = PlayerTitleLink(label: item.title, itemId: item.id,
                                    target: item.type == .movie ? "filmen \(item.title)" : item.title)
            season = nil
            episode = nil
            name = nil
            return
        }
        let show = item.showTitle ?? item.title
        title = PlayerTitleLink(label: show, itemId: item.showId, target: "serien \(show)")
        season = item.seasonNumber.map {
            PlayerTitleLink(label: "S\($0)", itemId: item.seasonId, target: "sesong \($0)")
        }
        episode = item.episodeNumber.map { number in
            let label = item.episodeEnd.map { $0 != number ? "\(number)–\($0)" : "\(number)" } ?? "\(number)"
            return PlayerTitleLink(label: "E\(label)", itemId: item.id, target: "episode \(label)")
        }
        name = item.episodeName.map { PlayerTitleLink(label: $0, itemId: item.id, target: "episoden \($0)") }
    }

    /// Delene som kan åpnes, i rekkefølgen de står (til menyen på Apple TV).
    var all: [PlayerTitleLink] { [title, season, episode].compactMap { $0 }.filter { $0.itemId != nil } }
}

/// En del av tittelen som knapp: ser ut som teksten rundt, får understrek og pekerhånd når pekeren er over
/// (Mac og iPad med styreflate), og VoiceOver leser den som en knapp med «Åpne …».
struct PlayerTitleLinkButton: View {
    let link: PlayerTitleLink
    let action: (String) -> Void
    @State private var hovering = false

    var body: some View {
        if let id = link.itemId {
            Button { action(id) } label: {
                Text(link.label)
                    .underline(hovering)
                    .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .accessibilityLabel(link.accessibilityLabel)
            .accessibilityAddTraits(.isLink)
            #if os(macOS)
            .help(link.accessibilityLabel)
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
            #elseif os(iOS)
            .onHover { hovering = $0 }
            .hoverEffect(.highlight)
            #endif
        } else {
            Text(link.label)
        }
    }
}
