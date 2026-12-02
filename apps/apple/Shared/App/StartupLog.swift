import Foundation
import os

/// Logg og vakt for oppstarten. Hvert trinn skrives både til systemloggen (`os.Logger`, subsystem
/// `no.kristo.skjold.media`, kategori `oppstart`) og til en liten tekstfil, så neste krasj sier hvor det stoppet:
///
/// * Mac: `~/Library/Containers/no.kristo.skjold.media.mac/Data/Library/Application Support/Skjold/oppstart.log`
///   (Innstillinger → «Vis oppstartsloggen» åpner mappen i Finder).
/// * Terminal: `log show --last 10m --predicate 'subsystem == "no.kristo.skjold.media"' --info`
///
/// Vakten: oppstarten merkes som «påbegynt» med en gang og som «fullført» når første skjerm har stått i noen sekunder.
/// Står merket fortsatt som påbegynt ved neste start, krasjet forrige oppstart. Da nullstilles det appen selv har lagret
/// om vinduer og visning (lagret vinduestilstand og visningsvalg), så en ugyldig lagret tilstand ikke kan låse appen i
/// en krasjløkke. Serveradressen og innloggingen beholdes.
enum StartupLog {
    static let logger = Logger(subsystem: "no.kristo.skjold.media", category: "oppstart")

    private static let lock = NSLock()
    nonisolated(unsafe) private static var started = Date()
    nonisolated(unsafe) private static var lines: [String] = []

    /// Skriver ett trinn i oppstarten (og andre viktige hendelser) til loggen og filen.
    static func step(_ text: String) {
        logger.notice("\(text, privacy: .public)")
        let elapsed = String(format: "%7.3f", Date().timeIntervalSince(started))
        let line = "\(timestamp()) +\(elapsed)s  \(text)"
        lock.withLock {
            lines.append(line)
            append(line)
        }
    }

    /// Feil som ikke stopper appen (ugyldig lagret data som ble nullstilt o.l.).
    static func warning(_ text: String) {
        logger.error("\(text, privacy: .public)")
        let line = "\(timestamp()) ADVARSEL  \(text)"
        lock.withLock { append(line) }
    }

    /// Mappen med loggfilen (finnes når appen har startet minst én gang).
    static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Skjold", isDirectory: true)
    }

    static var fileURL: URL? { directory?.appendingPathComponent("oppstart.log") }

    /// Skriver unntak fra Objective-C (NSException) til loggfilen før appen stopper, med kallstakken.
    static func installExceptionLogging() {
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.prefix(40).joined(separator: "\n    ")
            StartupLog.warning("Ufanget unntak \(exception.name.rawValue): \(exception.reason ?? "")\n    \(stack)")
        }
    }

    // MARK: Vakt mot krasjløkker

    private static let unfinishedKey = "skjold.startup.unfinished"
    private static let crashCountKey = "skjold.startup.crashes"

    /// Kalles først i `SkjoldApp.init`. Rydder opp hvis forrige oppstart aldri ble fullført.
    static func beginLaunch() {
        started = Date()
        rotateFile()
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #if os(macOS)
        let platform = "Mac"
        #elseif os(tvOS)
        let platform = "Apple TV"
        #else
        let platform = "iPhone/iPad"
        #endif
        step("=== Skjold \(version) starter (\(platform)), \(os) ===")
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: unfinishedKey) {
            let crashes = defaults.integer(forKey: crashCountKey) + 1
            defaults.set(crashes, forKey: crashCountKey)
            warning("Forrige oppstart ble ikke fullført (\(crashes) gang(er) på rad). Nullstiller lagret vindus- og visningstilstand.")
            resetSavedState(deep: crashes >= 2)
        }
        defaults.set(true, forKey: unfinishedKey)
    }

    /// Første skjerm har stått i noen sekunder: oppstarten regnes som vellykket.
    static func finishLaunch() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: unfinishedKey) else { return }
        defaults.set(false, forKey: unfinishedKey)
        defaults.set(0, forKey: crashCountKey)
        step("Oppstarten er fullført")
    }

    /// Visningsvalg som appen lagrer selv (`@AppStorage`). Ugyldige verdier her skal aldri kunne stoppe oppstarten.
    private static let viewKeys = [
        "skjold.sidebarCollapsed", "skjold.compactLayout", "skjold.sidebarMore", "skjold.posterSize",
        "skjold.detailBackdrop", "skjold.downloadsPlace", "skjold.calendarMine", "skjold.requestKind",
        "skjold.homeGrid", "appearance", "appIcon", "phone.libraryKind", "discover.mode",
    ]

    /// Fjerner lagret vindustilstand og visningsvalg. `deep` (andre krasj på rad) fjerner også den bufrede brukeren og
    /// alt SwiftUI har lagret om vinduene; adressen til serveren og innloggingen (nøkkelringen) beholdes.
    private static func resetSavedState(deep: Bool) {
        let defaults = UserDefaults.standard
        for key in viewKeys { defaults.removeObject(forKey: key) }
        if deep {
            defaults.removeObject(forKey: "cachedUser")
            for key in defaults.dictionaryRepresentation().keys
            where key.hasPrefix("NSWindow Frame") || key.hasPrefix("NSSplitView") || key.hasPrefix("NSToolbar")
                || key.hasPrefix("NSNavPanel") || key.contains("SwiftUI") {
                defaults.removeObject(forKey: key)
            }
        }
        #if os(macOS)
        // Lagret vindustilstand (det macOS bruker for å gjenopprette vinduene). I sandkassen ligger den i containeren.
        if let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first,
           let id = Bundle.main.bundleIdentifier {
            let saved = library.appendingPathComponent("Saved Application State/\(id).savedState", isDirectory: true)
            if FileManager.default.fileExists(atPath: saved.path) {
                do {
                    try FileManager.default.removeItem(at: saved)
                    warning("Fjernet lagret vindustilstand: \(saved.lastPathComponent)")
                } catch {
                    warning("Kunne ikke fjerne lagret vindustilstand: \(error.localizedDescription)")
                }
            }
        }
        #endif
    }

    // MARK: Fil

    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    /// Holder filen liten: blir den større enn 256 kB, beholdes bare den siste halvdelen.
    private static func rotateFile() {
        guard let url = fileURL,
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size > 256 * 1024,
              let data = try? Data(contentsOf: url) else { return }
        try? data.suffix(size / 2).write(to: url, options: .atomic)
    }

    /// Legger til en linje. Feil (full disk, ingen tilgang) ignoreres: loggen skal aldri stoppe appen.
    private static func append(_ line: String) {
        guard let directory, let url = fileURL else { return }
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }
}
