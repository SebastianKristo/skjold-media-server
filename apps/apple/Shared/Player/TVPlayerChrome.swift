#if os(tvOS)
import AVKit
import SwiftUI
import UIKit

// Apple TV-spilleren er systemets AVPlayerViewController (fjernkontroll, tidslinje med tid brukt / igjen, kontekstknapper
// for «Hopp over intro» og «Neste episode»). Her ligger det Skjold legger til:
//  • menyene i transportlinjen: «Undertekster» (radioliste med språk og format, «Av») og «Innstillinger» (Kvalitet,
//    Undertekster, Lyd, Avspillingsalternativer med gjeldende verdi under hver). På tvOS 26 glir de inn fra høyre.
//  • infokortet øverst til høyre for neste episode når rulleteksten begynner.
//  • «Gå til» i transportlinjen: serien, sesongen og episoden (eller filmen), som tittelen i de andre spillerne
//    (PlayerTitleLinks.swift). TV-en har ingen minispiller, så spilleren lukkes (posisjonen lagres) og siden åpnes.

@MainActor
enum TVPlayerMenuBuilder {
    static func menus(for controller: PlayerController, refresh: @escaping () -> Void,
                      open: @escaping (String) -> Void) -> [UIMenuElement] {
        var menus: [UIMenuElement] = []
        if let goTo = goToMenu(controller, open: open) { menus.append(goTo) }
        menus.append(menu("Undertekster", symbol: "captions.bubble", value: subtitleValue(controller),
                          children: subtitleChildren(controller)))

        var settings: [UIMenuElement] = []
        if !controller.isOffline {
            settings.append(menu("Kvalitet", symbol: "slider.horizontal.3", value: qualityValue(controller),
                                 children: [UIMenu(title: "", options: [.displayInline, .singleSelection], children: qualityItems(controller))]))
        }
        settings.append(menu("Undertekster", symbol: "captions.bubble", value: subtitleValue(controller),
                             children: subtitleChildren(controller)))
        if !controller.isOffline, !controller.audioTracks.isEmpty {
            settings.append(menu("Lyd", symbol: "speaker.wave.2", value: audioValue(controller),
                                 children: [UIMenu(title: "", options: [.displayInline, .singleSelection], children: audioItems(controller))]))
        }
        settings.append(menu("Avspillingsalternativer", symbol: "gearshape.2", value: optionsValue(controller),
                             children: optionItems(controller, refresh: refresh)))
        menus.append(UIMenu(title: "Innstillinger", image: UIImage(systemName: "gearshape"), children: settings))
        return menus
    }

    /// «Gå til»: «Serien Doc», «Sesong 3», «Episode 9» – eller «Filmen …».
    private static func goToMenu(_ controller: PlayerController, open: @escaping (String) -> Void) -> UIMenu? {
        guard !controller.isOffline, let item = controller.currentItemSummary else { return nil }
        let links = PlayerTitleLinks(item: item).all
        guard !links.isEmpty else { return nil }
        let actions: [UIMenuElement] = links.compactMap { link in
            guard let id = link.itemId else { return nil }
            return UIAction(title: link.menuTitle, image: UIImage(systemName: symbol(for: link, in: item))) { _ in open(id) }
        }
        return UIMenu(title: "Gå til", image: UIImage(systemName: "arrow.up.forward.square"), children: actions)
    }

    private static func symbol(for link: PlayerTitleLink, in item: ItemSummary) -> String {
        if item.type != .episode { return "film" }
        if link.itemId == item.showId { return "tv" }
        if link.itemId == item.seasonId { return "square.stack" }
        return "play.rectangle"
    }

    // MARK: Building blocks

    private static func menu(_ title: String, symbol: String, value: String?, children: [UIMenuElement]) -> UIMenu {
        let menu = UIMenu(title: title, image: UIImage(systemName: symbol), children: children)
        menu.subtitle = value
        return menu
    }

    private static func action(_ title: String, subtitle: String? = nil, on: Bool, handler: @escaping () -> Void) -> UIAction {
        let action = UIAction(title: title, state: on ? .on : .off) { _ in handler() }
        action.subtitle = subtitle
        return action
    }

    // MARK: Subtitles

    /// «Engelsk (SRT)»
    static func subtitleTitle(_ track: SubtitleTrack) -> String {
        "\(Lang.name(track.language)) (\(track.format.uppercased()))"
    }

    /// «Tvungen · Original · SDH»-style second line: track title, forced, default, source.
    private static func subtitleDetail(_ track: SubtitleTrack) -> String? {
        var parts: [String] = []
        if let title = track.title, !title.isEmpty, title.lowercased() != Lang.name(track.language).lowercased() { parts.append(title) }
        if track.forced { parts.append("Tvungen") }
        if track.default { parts.append("Standard") }
        switch track.source {
        case .downloaded: parts.append("Lastet ned")
        case .uploaded: parts.append("Lastet opp")
        case .external: parts.append("Egen fil")
        case .embedded: break
        }
        if !track.textBased { parts.append("Bilde, brennes inn") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func subtitleValue(_ controller: PlayerController) -> String {
        controller.selectedSubtitle.map(subtitleTitle) ?? "Av"
    }

    private static func subtitleChildren(_ controller: PlayerController) -> [UIMenuElement] {
        var items: [UIMenuElement] = [
            action("Av", on: controller.selectedSubtitle == nil) { [weak controller] in controller?.selectSubtitle(nil) },
        ]
        for track in controller.subtitleTracks {
            items.append(action(subtitleTitle(track), subtitle: subtitleDetail(track),
                                on: controller.selectedSubtitle?.id == track.id) { [weak controller] in
                controller?.selectSubtitle(track)
            })
        }
        var children: [UIMenuElement] = [UIMenu(title: "", options: [.displayInline, .singleSelection], children: items)]
        if controller.selectedSubtitle?.textBased == true {
            children.append(offsetMenu(controller))
        }
        return children
    }

    private static func offsetMenu(_ controller: PlayerController) -> UIMenu {
        let steps: [(String, Double)] = [("−1 s", -1), ("−0,1 s", -0.1), ("+0,1 s", 0.1), ("+1 s", 1)]
        var items: [UIMenuElement] = steps.map { step in
            UIAction(title: step.0) { [weak controller] _ in controller?.adjustSubtitleOffset(by: step.1) }
        }
        items.append(UIAction(title: "Nullstill") { [weak controller] _ in controller?.resetSubtitleOffset() })
        if !controller.isOffline, controller.subtitleOffset != 0 {
            items.append(UIAction(title: "Lagre på serveren", image: UIImage(systemName: "square.and.arrow.down")) { [weak controller] _ in
                controller?.saveSubtitleOffset()
            })
        }
        return menu("Forskyvning", symbol: "timer", value: Format.offset(controller.subtitleOffset), children: items)
    }

    // MARK: Quality / audio

    private static func qualityValue(_ controller: PlayerController) -> String {
        controller.model.qualities.first { $0.id == controller.quality }?.label ?? controller.quality
    }

    private static func qualityItems(_ controller: PlayerController) -> [UIMenuElement] {
        controller.model.qualities.map { quality in
            action(quality.label, on: controller.quality == quality.id) { [weak controller] in controller?.selectQuality(quality.id) }
        }
    }

    /// «Engelsk (E-AC-3 5.1)»
    private static func audioTitle(_ track: AudioTrack) -> String {
        "\(Lang.name(track.language)) (\(TVFormat.codec(track.codec)) \(Format.channels(track.channels)))"
    }

    private static func audioValue(_ controller: PlayerController) -> String {
        let track = controller.audioTracks.first { $0.index == controller.selectedAudioIndex } ?? controller.audioTracks.first
        return track.map(audioTitle) ?? "Auto"
    }

    private static func audioItems(_ controller: PlayerController) -> [UIMenuElement] {
        controller.audioTracks.map { track in
            let detail = [track.title, track.default ? "Standard" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return action(audioTitle(track), subtitle: detail.isEmpty ? nil : detail,
                          on: controller.selectedAudioIndex == track.index) { [weak controller] in
                controller?.selectAudio(track.index)
            }
        }
    }

    // MARK: Playback options

    private static func optionsValue(_ controller: PlayerController) -> String {
        let prefs = controller.model.preferences
        return [prefs.autoSkipIntro ? "Hopper over intro" : nil, prefs.autoSkipCommercials ? "Hopper over reklame" : nil, prefs.autoPlayNext ? "Neste episode automatisk" : nil]
            .compactMap { $0 }.joined(separator: " · ").ifEmpty("Manuelt")
    }

    private static func optionItems(_ controller: PlayerController, refresh: @escaping () -> Void) -> [UIMenuElement] {
        let model = controller.model
        let prefs = model.preferences
        return [
            action("Hopp over intro automatisk", subtitle: "Også sammendrag", on: prefs.autoSkipIntro) {
                model.updatePreferences { $0.autoSkipIntro.toggle() }
                refresh()
            },
            action("Hopp automatisk over reklame", subtitle: "I opptak fra Direkte-TV", on: prefs.autoSkipCommercials) {
                model.updatePreferences { $0.autoSkipCommercials.toggle() }
                refresh()
            },
            action("Spill neste episode automatisk", subtitle: "Nedtelling når rulleteksten begynner", on: prefs.autoPlayNext) {
                model.updatePreferences { $0.autoPlayNext.toggle() }
                refresh()
            },
        ]
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

// MARK: - Info card

/// Top-right card while the credits roll and a next episode exists: still, «NESTE EPISODE», title, «S1 · E2 · 41 min»
/// and the countdown. The «Neste episode» button itself is the system contextual action at the bottom right.
struct TVPlayerInfoCard: View {
    let controller: PlayerController

    var body: some View {
        VStack(alignment: .trailing, spacing: 24) {
            // «Se sammen»: kode, hvem som ser på og hvor i takt vi er.
            if let sync = controller.partySync {
                TVPartyPlayerBadge(sync: sync, isPaused: controller.isPaused)
                    .environment(controller.model)
                    .transition(.opacity)
            }
            HStack {
                Spacer()
                if let next = controller.nextEpisode {
                    card(next)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 70)
        .padding(.trailing, 90)
        .animation(Motion.entrance, value: controller.nextEpisode?.id)
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private func card(_ next: ItemSummary) -> some View {
        HStack(alignment: .top, spacing: 22) {
            RemoteImage(url: controller.model.api.imageURL(next.landscapeImagePath, width: ImageWidth.thumb), placeholderSymbol: "play.rectangle")
                .frame(width: 240, height: 135)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text("NESTE EPISODE")
                    .font(.plexMono(17, medium: true))
                    .tracking(1.4)
                    .foregroundStyle(Brand.goldLight)
                Text(NextEpisodeText.line(next))
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text([next.showTitle, Format.runtime(next.runtime)].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                TVNextCountdownLine(text: countdownText, progress: controller.nextCountdownProgress)
                    .padding(.top, 4)
            }
            .frame(width: 400, alignment: .leading)
        }
        .padding(20)
        .skjoldGlass(cornerRadius: 26)
        .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
        .accessibilityElement(children: .combine)
    }

    /// The buttons are the system contextual actions («Spill av om 10» / «Spill av neste», «Lukk»).
    private var countdownText: String {
        if let seconds = controller.nextCountdown {
            return seconds <= 0 ? "Starter nå …" : "Spill av om \(seconds)"
        }
        if controller.nextWaitsForUser { return "Spill av neste når du er klar" }
        return "Velg «Spill av nå» for å fortsette"
    }
}

/// «Spill av om 10» with a gold bar that fills as the countdown runs (no bar without a countdown).
private struct TVNextCountdownLine: View {
    let text: String
    let progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.9))
            if let progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.2))
                        Capsule().fill(Brand.gold)
                            .frame(width: geo.size.width * progress)
                            .animation(.linear(duration: 1), value: progress)
                    }
                }
                .frame(height: 5)
            }
        }
    }
}
#endif
