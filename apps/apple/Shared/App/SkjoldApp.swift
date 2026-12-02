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

        WindowGroup("Avspiller", id: "player", for: PlayRequest.self) { $request in
            // macOS gjenoppretter spillervinduer fra forrige gang med den lagrede forespørselen. Spilleren skal bare
            // åpnes når brukeren ber om det i denne økten (MacPlayerWindowGate lukker gjenopprettede vinduer).
            MacPlayerWindowGate(request: request)
                .environment(model)
        }
        .defaultSize(width: 1280, height: 720)
        .windowStyle(.hiddenTitleBar)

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

/// Spillervinduet. Viser spilleren bare for forespørsler fra denne økten; et vindu macOS har gjenopprettet fra forrige
/// gang (eller med en forespørsel som ikke kunne leses) lukkes med en gang i stedet for å starte avspilling.
struct MacPlayerWindowGate: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: PlayRequest?

    var body: some View {
        if let request, model.isCurrentSession(request) {
            MacPlayerScreen(request: request)
                .onAppear { StartupLog.step("Spillervinduet åpnet for \(request.itemId)") }
        } else {
            Color.black
                .frame(width: 1, height: 1)
                .onAppear {
                    StartupLog.warning(request == nil
                        ? "Spillervindu uten (lesbar) forespørsel lukkes"
                        : "Gjenopprettet spillervindu fra forrige økt lukkes")
                    dismiss()
                }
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
