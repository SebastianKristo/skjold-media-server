import SwiftUI
#if os(iOS)
import UIKit
#endif

// Testkrok for skjermbilder fra simulatoren (CI: .github/workflows/apple-skjermbilder.yml i skjold-media-server).
//
//   -SkjoldDemo YES          starter demoen med en gang (AppModel.bootstrap)
//   -SkjoldOpen <rute>       åpner en side etter oppstart: item:<demo-id>, person:<demo-id>, seeAll:shows, seeAll:movies,
//                            search, home, library:shows|movies[:anbefalt|bla|kategorier[:<radnøkkel>]] (biblioteksiden,
//                            rullet til raden)
//   -SkjoldScrollY <pt>      personsiden: ruller så langt ned (for å sammenligne med Plex-skjermbildene)
//   -SkjoldPersonTab <navn>  personsiden: velger en fane i «Filmografi» (f.eks. «Opptredener»)
//   -SkjoldLandscape YES     ber om liggende format (iPadOS med vinduer lar ikke appen bestemme; arbeidsflyten
//                            dreier derfor simulatoren selv med ⌘←)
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
