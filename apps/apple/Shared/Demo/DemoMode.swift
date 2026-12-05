import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// «Prøv uten server» (App Review, Guideline 2.1(a)): appen åpnes med eksempelinnhold uten en ekte Skjold-server.
//
// Slik henger det sammen:
// • `AppModel.startDemo()` setter serveradressen til den reserverte verten `demo.skjold.invalid` (.invalid kan aldri
//   slås opp i DNS) og et fast demotoken. Ingenting lagres: verken adresse, token eller bruker havner i UserDefaults
//   eller nøkkelringen.
// • `DemoURLProtocol` er registrert på `URLSession`-ene til APIClient, bildelasteren og «Se sammen». Den svarer på alle
//   forespørsler til demoverten fra `DemoServer` (innebygd JSON etter docs/API.md, bilder tegnet i koden).
// • AVPlayer går ikke gjennom URLProtocol, så `POST /api/items/:id/playback` svarer med en direkte, absolutt adresse til
//   Blender Foundations åpne filmer (CC BY) på download.blender.org eller archive.org.
// • Funksjoner som krever en ekte server (nedlasting, «Se sammen», Chromecast, Direkte-TV, administrasjon, «Søk og last
//   ned») viser `unavailableMessage` i stedet for å feile.

enum DemoMode {
    /// Reservert vert (RFC 2606) – svarene kommer fra `DemoServer`, aldri fra nettet.
    static let host = "demo.skjold.invalid"
    static let baseURL = URL(string: "https://demo.skjold.invalid")!
    static let token = "demo"

    static let unavailableTitle = "Ikke tilgjengelig i demoen"
    static let unavailableMessage = "Ikke tilgjengelig i demoen – koble til din egen Skjold-server."

    private static let flag = DemoFlag()

    /// Demoen kjører. Kan leses fra alle tråder (URLProtocol, nedlastingskø, Cast).
    static var isActive: Bool {
        get { flag.value }
        set { flag.value = newValue }
    }

    /// Feilen funksjoner som trenger en ekte server kaster i demoen (vises som vanlig feiltekst / melding).
    static var unavailableError: APIError {
        .server(status: 403, message: unavailableMessage)
    }

    /// Vennlig varsel over det som vises nå (også over spilleren og ark). Brukes av knapper som ellers ville åpnet noe
    /// som trenger en ekte server.
    @MainActor
    static func presentUnavailableNotice() {
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = unavailableTitle
        alert.informativeText = "Koble til din egen Skjold-server for å bruke dette."
        alert.addButton(withTitle: "OK")
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
        #else
        let alert = UIAlertController(title: unavailableTitle,
                                      message: "Koble til din egen Skjold-server for å bruke dette.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        topViewController()?.present(alert, animated: true)
        #endif
    }

    #if !os(macOS)
    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        let window = windows.first(where: \.isKeyWindow) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
    #endif
}

/// Trådsikkert flagg for `DemoMode.isActive`.
private final class DemoFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false

    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

// MARK: - Visning

/// Liten «DEMO»-pille i toppfeltet (iPhone/iPad/Mac) og øverst til høyre på Apple TV.
struct DemoPill: View {
    var size: CGFloat = 11

    var body: some View {
        Text("DEMO")
            .font(.plexMono(size, medium: true))
            .tracking(size * 0.12)
            .foregroundStyle(Brand.goldLight)
            .padding(.horizontal, size * 0.85)
            .padding(.vertical, size * 0.38)
            .skjoldGlass(.clear, in: Capsule(), tint: Brand.gold.opacity(0.16))
            .overlay { Capsule().stroke(Brand.gold.opacity(0.6), lineWidth: 1) }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Demomodus med eksempelinnhold")
    }
}

/// Erstatter en side som trenger en ekte server (Nedlastinger, «Se sammen», Direkte-TV …) mens demoen kjører.
struct DemoGate<Content: View>: View {
    @Environment(AppModel.self) private var model
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        if model.isDemo {
            DemoUnavailableView(title: title, systemImage: systemImage)
        } else {
            content
        }
    }
}

/// Vennlig side i stedet for en funksjon som trenger serveren, med en vei ut av demoen.
struct DemoUnavailableView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let systemImage: String

    #if os(tvOS)
    private let iconSize: CGFloat = 96
    private let titleSize: CGFloat = 52
    private let bodySize: CGFloat = 31
    #else
    private let iconSize: CGFloat = 44
    private let titleSize: CGFloat = 24
    private let bodySize: CGFloat = 16
    #endif

    var body: some View {
        VStack(spacing: tv ? 30 : 16) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Brand.goldLight)
                .frame(width: iconSize * 2, height: iconSize * 2)
                .skjoldGlass(.clear, in: Circle(), tint: Brand.gold.opacity(0.12))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: titleSize, weight: .bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(DemoMode.unavailableMessage)
                .font(.system(size: bodySize, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: tv ? 900 : 420)
                .fixedSize(horizontal: false, vertical: true)
            exitButton
                .padding(.top, tv ? 20 : 8)
        }
        .padding(tv ? 80 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tv: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    @ViewBuilder
    private var exitButton: some View {
        #if os(tvOS)
        Button { model.exitDemo() } label: {
            Label("Koble til en server", systemImage: "server.rack")
        }
        .buttonStyle(TVOnboardingButtonStyle(kind: .primary))
        #else
        Button { model.exitDemo() } label: {
            Label("Koble til en server", systemImage: "server.rack")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .frame(minHeight: 44)
                .skjoldGlass(.regular, in: Capsule(), tint: Brand.gold.opacity(0.22), interactive: true)
                .contentShape(Capsule())
        }
        .skjoldPlainButton()
        #endif
    }
}
