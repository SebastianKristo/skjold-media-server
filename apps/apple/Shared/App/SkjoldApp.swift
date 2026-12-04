import SwiftUI
import AVFoundation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@main
struct SkjoldApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(SkjoldAppDelegate.self) private var appDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(SkjoldMacAppDelegate.self) private var appDelegate
    #endif

    @State private var model: AppModel

    init() {
        // Først av alt: oppstartsloggen og vakten mot krasjløkker (StartupLog.swift). Rydder lagret vindustilstand hvis
        // forrige oppstart krasjet, før macOS rekker å gjenopprette vinduene.
        StartupLog.beginLaunch()
        StartupLog.installExceptionLogging()
        StartupLog.step("App.init: lager AppModel")
        _model = State(initialValue: AppModel())
        // Larger shared URL cache for API responses (artwork has its own cache in ImagePipeline).
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 128 * 1024 * 1024)
        #if os(iOS)
        // .playback + .moviePlayback; .longFormVideo lets AirPlay route the video to an Apple TV like the TV app does.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        #elseif os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
        StartupLog.step("App.init ferdig")
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            RootView()
                .environment(model)
                // Dock-ikonet brukeren har valgt i Innstillinger → Appikon.
                .onAppear { AppIconSwitcher.applySavedIcon() }
        }
        .defaultSize(width: 1440, height: 900)
        // Toppfeltet er appens eget (som på web); trafikklysene sitter inne i det (Shared/Mac/MacShell.swift).
        .windowStyle(.hiddenTitleBar)
        .commands {
            SidebarCommands()
        }

        // Spilleren ligger nå inne i hovedvinduet (MacPlayerHost i Player/MacPlayerView.swift), og ingenting åpner dette
        // vinduet lenger. Scenen står igjen bare så spillervinduer macOS gjenoppretter fra eldre versjoner har et sted
        // å lande: MacPlayerWindowGate lukker dem med en gang, uten å spille noe.
        WindowGroup("Avspiller", id: "player", for: PlayRequest.self) { $request in
            MacPlayerWindowGate(request: request)
        }
        .defaultSize(width: 1280, height: 720)
        .windowStyle(.hiddenTitleBar)
        .commandsRemoved()

        Settings {
            NavigationStack {
                SettingsView()
            }
            .frame(minWidth: 520, minHeight: 560)
            .environment(model)
            .tint(Theme.accent)
        }
        #else
        WindowGroup {
            RootView()
                .environment(model)
        }
        #endif
    }
}

#if os(macOS)
/// Mac: logger trinnene i oppstarten (StartupLog.swift) og sier ja til sikker gjenoppretting av vinduer.
final class SkjoldMacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        StartupLog.step("NSApplication: willFinishLaunching")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let windows = NSApplication.shared.windows.map { "\($0.identifier?.rawValue ?? "?") «\($0.title)»" }
        StartupLog.step("NSApplication: didFinishLaunching, vinduer: \(windows.joined(separator: ", "))")
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func application(_ app: NSApplication, willEncodeRestorableState coder: NSCoder) {}

    func application(_ app: NSApplication, didDecodeRestorableState coder: NSCoder) {
        StartupLog.step("NSApplication: gjenopprettet lagret tilstand")
    }

    func applicationWillTerminate(_ notification: Notification) {
        StartupLog.step("NSApplication: avslutter")
        // Vanlig avslutning er ikke et krasj, selv om den kommer før oppstarten er regnet som fullført.
        StartupLog.finishLaunch()
    }
}

/// Det gamle spillervinduet. Spilleren ligger nå inne i hovedvinduet, så et spillervindu macOS gjenoppretter fra en
/// eldre versjon (med eller uten en lesbar forespørsel) lukkes med en gang i stedet for å starte avspilling.
struct MacPlayerWindowGate: View {
    @Environment(\.dismiss) private var dismiss
    let request: PlayRequest?

    var body: some View {
        Color.black
            .frame(width: 1, height: 1)
            .onAppear {
                StartupLog.warning(request == nil
                    ? "Gammelt spillervindu uten (lesbar) forespørsel lukkes"
                    : "Gammelt spillervindu fra en tidligere versjon lukkes (spilleren ligger nå i hovedvinduet)")
                dismiss()
            }
    }
}
#endif

#if os(iOS)
final class SkjoldAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Google Cast (Default Media Receiver) – a no-op when the SDK isn't linked.
        MainActor.assumeIsolated { CastManager.shared.configure() }
        return true
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        BackgroundSessionCompletion.store(completionHandler, for: identifier)
    }
}
#endif
