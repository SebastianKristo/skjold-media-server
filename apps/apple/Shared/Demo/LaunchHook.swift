import SwiftUI
#if os(iOS)
import UIKit
#endif

// Testkrok for skjermbilder fra simulatoren (CI: .github/workflows/apple-skjermbilder.yml i skjold-media-server).
//
//   -SkjoldDemo YES          starter demoen med en gang (AppModel.bootstrap)
//   -SkjoldOpen <rute>       åpner en side etter oppstart: item:<demo-id>, person:<demo-id>, seeAll:shows, seeAll:movies,
//                            search, home, postplay:<episode-id> (helsiden etter avspilling på iPhone/iPad,
//                            PostPlayView.swift), library:shows|movies[:anbefalt|bla|kategorier[:<radnøkkel>]]
//                            (biblioteksiden, rullet til raden)
//   -SkjoldScrollY <pt>      personsiden: ruller så langt ned (for å sammenligne med Plex-skjermbildene)
//   -SkjoldPersonTab <navn>  personsiden: velger en fane i «Filmografi» (f.eks. «Opptredener»)
//   -SkjoldLandscape YES     ber om liggende format (iPadOS med vinduer lar ikke appen bestemme; arbeidsflyten
//                            dreier derfor simulatoren selv med ⌘←)
//   -SkjoldPlay <demo-id>    starter avspilling av en tittel litt etter oppstart (Mac: spillervinduet; brukes av
//                            .github/workflows/mac-oppstart.yml for å teste gjenoppretting av spillervinduet)
//   -SkjoldMinimize YES      iPhone/iPad, sammen med -SkjoldPlay: minimerer spilleren etter 9 sekunder (minispilleren,
//                            MiniPlayer.swift)
//   -SkjoldPause YES         iPhone/iPad, sammen med -SkjoldPlay: setter avspillingen på pause etter 6 sekunder, så
//                            kontrollene i spilleren står fremme (skjermbilder)
//   -SkjoldSidebar YES       iPad: åpner sidepanelet i systemets fanelinje (PadTabs.swift) etter oppstart
//   -SkjoldOpen livetv[:guide|:opptak|:spill|:program]
//                            Direkte-TV (iPad: fanen, iPhone: arket, Apple TV: sidemenyen) med «Nå», TV-guiden,
//                            opptakene, spilleren på første kanal eller programdetaljene for det som går nå
//   -SkjoldScroll <merke>    iPhone-detaljsiden ruller til et merke etter oppstart: play (avspillingsknappen festet
//                            øverst), seasons (sesongraden), cast (rollelisten), related (lignende titler) eller
//                            episodes (episodelisten åpnes)
//
// Uten startargumentene gjør kroken ingenting, så den kan stå i utgivelsesbygg.

enum LaunchHook {
    enum Route: Equatable {
        case home
        case item(String)
        case person(String)
        case seeAll(shows: Bool)
        case search
        /// Biblioteksiden: fanen («anbefalt», «bla», «kategorier») og eventuelt raden den skal rulles til.
        case library(shows: Bool, tab: String, row: String?)

        init?(_ raw: String) {
            let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
            switch (parts.first ?? "", parts.count > 1 ? parts[1] : "") {
            case ("home", _): self = .home
            case ("search", _): self = .search
            case ("item", let id) where !id.isEmpty: self = .item(id)
            case ("person", let id) where !id.isEmpty: self = .person(id)
            case ("seeAll", let kind): self = .seeAll(shows: kind != "movies")
            case ("library", let rest):
                let bits = rest.split(separator: ":", maxSplits: 2).map(String.init)
                self = .library(shows: bits.first != "movies", tab: bits.count > 1 ? bits[1] : "anbefalt",
                                row: bits.count > 2 ? bits[2] : nil)
            default: return nil
            }
        }
    }

    /// `-SkjoldScroll <merke>`: brukes én gang, av den første detaljsiden som vises.
    @MainActor private static var scrollTarget = UserDefaults.standard.string(forKey: "SkjoldScroll")

    @MainActor
    static func takeScrollTarget() -> String? {
        defer { scrollTarget = nil }
        return scrollTarget
    }

    /// `-SkjoldOpen postplay:<episode-id>`: episoden helsiden etter avspilling skal vise (nil ellers). Ruten står
    /// utenfor `Route`, så Hjem lar den være; AppModel åpner siden selv når demoen har startet.
    static var postPlayItemId: String? {
        guard let raw = UserDefaults.standard.string(forKey: "SkjoldOpen"), raw.hasPrefix("postplay:") else { return nil }
        let id = String(raw.dropFirst("postplay:".count))
        return id.isEmpty ? nil : id
    }

    /// Viser helsiden etter avspilling med demodata litt etter oppstart (bare iPhone/iPad).
    @MainActor
    static func openPostPlayIfAsked(model: AppModel) {
        #if os(iOS)
        guard let id = postPlayItemId else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            await PostPlayPreviewController.present(itemId: id, model: model)
        }
        #endif
    }

    /// `-SkjoldOpen livetv[:…]`: visningen i Direkte-TV («now», «guide», «opptak», «spill», «program»); nil uten.
    static var liveTVRequest: String? {
        guard let raw = UserDefaults.standard.string(forKey: "SkjoldOpen"), raw.hasPrefix("livetv") else { return nil }
        let rest = raw.dropFirst("livetv".count)
        return rest.hasPrefix(":") ? String(rest.dropFirst()) : "now"
    }

    @MainActor private static var liveTVTarget = liveTVRequest

    /// Brukes én gang, av den første Direkte-TV-siden som vises.
    @MainActor
    static func takeLiveTVTarget() -> String? {
        defer { liveTVTarget = nil }
        return liveTVTarget
    }

    /// Åpner Direkte-TV litt etter at demoen har startet (iPad: fanen, iPhone: arket). Apple TV velger selv i sidemenyen.
    @MainActor
    static func openLiveTVIfAsked(model: AppModel) {
        #if os(iOS)
        guard liveTVRequest != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            if UIDevice.current.userInterfaceIdiom == .pad {
                model.selectedTab = .livetv
            } else {
                model.showLiveTV = true
            }
        }
        #endif
    }

    /// `-SkjoldPlay <id>`: spiller av tittelen 2 sekunder etter at demoen har startet.
    @MainActor
    static func playIfAsked(model: AppModel) {
        guard let id = UserDefaults.standard.string(forKey: "SkjoldPlay"), !id.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            StartupLog.step("Testkrok: spiller av \(id)")
            model.play(id)
            #if os(iOS)
            if UserDefaults.standard.bool(forKey: "SkjoldPause") {
                try? await Task.sleep(for: .seconds(6))
                PlayerController.active?.pause()
            }
            if UserDefaults.standard.bool(forKey: "SkjoldMinimize") {
                try? await Task.sleep(for: .seconds(9))
                PlayerPresenter.shared.minimizePresentedPlayer()
            }
            #endif
        }
    }

    /// `-SkjoldSidebar YES`: åpner sidepanelet (iPadOS 18+) litt etter oppstart. SwiftUI-ens TabView er en
    /// UITabBarController under panseret; sidepanelet åpnes der.
    @MainActor
    static func openSidebarIfAsked() {
        #if os(iOS)
        guard UserDefaults.standard.bool(forKey: "SkjoldSidebar") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard #available(iOS 18, *) else { return }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            for window in scenes.flatMap(\.windows) {
                if let tabs = findTabBarController(window.rootViewController) {
                    tabs.sidebar.isHidden = false
                    return
                }
            }
        }
        #endif
    }

    #if os(iOS)
    @MainActor
    private static func findTabBarController(_ controller: UIViewController?) -> UITabBarController? {
        guard let controller else { return nil }
        if let tabs = controller as? UITabBarController { return tabs }
        for child in controller.children {
            if let found = findTabBarController(child) { return found }
        }
        return findTabBarController(controller.presentedViewController)
    }
    #endif

    /// `-SkjoldScrollY <pt>`: hvor langt personsiden rulles ned når den åpnes (0 = ikke).
    static var scrollY: CGFloat { CGFloat(UserDefaults.standard.double(forKey: "SkjoldScrollY")) }

    /// `-SkjoldPersonTab <navn>`: fanen i «Filmografi» som velges (nil = den første).
    static var personTab: String? { UserDefaults.standard.string(forKey: "SkjoldPersonTab") }

    /// `-SkjoldLandscape YES`: ber om liggende format. Virker bare der systemet lar appen bestemme retningen.
    @MainActor
    static func applyOrientation() {
        #if os(iOS)
        guard UserDefaults.standard.bool(forKey: "SkjoldLandscape") else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        #endif
    }
}
