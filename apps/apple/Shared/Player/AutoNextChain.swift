import Foundation

/// «Neste episode»: hvor mange episoder på rad som har startet av seg selv (nedtellingen nådde 0 uten at noen gjorde
/// noe). Når tallet når `limit`, viser kortet bare «Spill av neste», og videoen stopper på slutten.
/// Samme regler som webklienten (`web/src/player/autoNext.ts`) og Android (`AutoNextChain.kt`).
///
/// Ligger i `AppModel`, så den lever mellom spillerne i samme økt. Den lagres ikke: en ny app-start begynner på null.
@MainActor
final class AutoNextChain {
    /// Så mange episoder på rad kan starte av seg selv før spilleren venter på brukeren.
    static let limit = 3
    /// Sekunder kortet teller ned før neste episode starter.
    static let countdown = 10
    /// Apple TV: så lenge etter at kortet kom blir et trykk på «Spill av» ignorert, så et trykk som var ment for
    /// spilleren ikke starter neste episode ved et uhell.
    static let tvPressGuard: TimeInterval = 1

    private(set) var count = 0

    /// Stopp og vent på «Spill av neste» i stedet for å telle ned.
    var reachedLimit: Bool { count >= Self.limit }

    /// Brukeren gjorde noe (trykk, tast, fjernkontroll, pause, spoling, «Spill av nå», startet noe selv).
    func userActed() { count = 0 }

    /// Nedtellingen nådde 0, og neste episode starter av seg selv.
    func autoAdvanced() { count += 1 }
}
