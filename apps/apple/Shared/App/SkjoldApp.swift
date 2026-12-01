import SwiftUI
import AVFoundation
#if os(iOS)
import UIKit
#endif

@main
struct SkjoldApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(SkjoldAppDelegate.self) private var appDelegate
    #endif

    @State private var model = AppModel()

    init() {
        // Larger shared URL cache for API responses (artwork has its own cache in ImagePipeline).
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 128 * 1024 * 1024)
        #if os(iOS)
        // .playback + .moviePlayback; .longFormVideo lets AirPlay route the video to an Apple TV like the TV app does.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        #elseif os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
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
            if let request {
                MacPlayerScreen(request: request)
                    .environment(model)
            }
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
