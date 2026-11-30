import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Appikonet brukeren velger i Innstillinger → Appikon. Ikonene lages av media/brand/lag-ikoner.mjs.
///
/// * iOS/iPadOS: alternative app-ikoner (`setAlternateIconName`). Ikonsettene `AppIcon-StorOgLiten` og
///   `AppIcon-Skjermstabel` ligger i Assets.xcassets og er listet i `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`
///   i project.yml.
/// * macOS: Dock-ikonet byttes med `NSApplication.shared.applicationIconImage` mens appen kjører. Valget lagres og
///   brukes igjen ved neste start. Finder og Launchpad viser fortsatt standardikonet.
/// * tvOS har ikke alternative ikoner; der brukes alltid standardikonet.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case vifte, storOgLiten, skjermstabel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vifte: "Vifte"
        case .storOgLiten: "Stor og liten"
        case .skjermstabel: "Skjermstabel"
        }
    }

    /// Navnet på ikonsettet i Assets.xcassets; `nil` er standardikonet (AppIcon).
    var alternateIconName: String? {
        switch self {
        case .vifte: nil
        case .storOgLiten: "AppIcon-StorOgLiten"
        case .skjermstabel: "AppIcon-Skjermstabel"
        }
    }

    /// Forhåndsvisningen i Innstillinger (full flate, avrundes av `AppIconPreview`).
    var previewImageName: String {
        switch self {
        case .vifte: "Appikon-Vifte"
        case .storOgLiten: "Appikon-StorOgLiten"
        case .skjermstabel: "Appikon-Skjermstabel"
        }
    }

    /// Dock-ikonet på Mac (macOS-malen med skygge); `nil` er standardikonet fra appen.
    var dockImageName: String? {
        switch self {
        case .vifte: nil
        case .storOgLiten: "Dokkikon-StorOgLiten"
        case .skjermstabel: "Dokkikon-Skjermstabel"
        }
    }
}

@MainActor
enum AppIconSwitcher {
    private static let storageKey = "appIcon"

    /// Om plattformen kan bytte appikon.
    static var isSupported: Bool {
        #if os(iOS)
        UIApplication.shared.supportsAlternateIcons
        #elseif os(macOS)
        true
        #else
        false
        #endif
    }

    /// Ikonet som er i bruk nå.
    static var current: AppIconChoice {
        #if os(iOS)
        let name = UIApplication.shared.alternateIconName
        return AppIconChoice.allCases.first { $0.alternateIconName == name } ?? .vifte
        #else
        return AppIconChoice(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .vifte
        #endif
    }

    /// Bytter appikon. På iOS viser systemet selv en melding om at ikonet er endret.
    static func set(_ choice: AppIconChoice) async throws {
        #if os(iOS)
        guard UIApplication.shared.alternateIconName != choice.alternateIconName else { return }
        try await UIApplication.shared.setAlternateIconName(choice.alternateIconName)
        #elseif os(macOS)
        UserDefaults.standard.set(choice.rawValue, forKey: storageKey)
        applySavedIcon()
        #endif
    }

    #if os(macOS)
    /// Setter Dock-ikonet etter det lagrede valget. Kalles ved oppstart og når brukeren velger et nytt ikon.
    static func applySavedIcon() {
        if let name = current.dockImageName, let image = NSImage(named: name) {
            NSApplication.shared.applicationIconImage = image
        } else {
            // nil gir tilbake ikonet fra app-pakken.
            NSApplication.shared.applicationIconImage = nil
        }
    }
    #endif
}

/// Liten forhåndsvisning av et appikon med Apples avrundede hjørner.
struct AppIconPreview: View {
    let choice: AppIconChoice
    var size: CGFloat = 60

    var body: some View {
        Image(choice.previewImageName)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}
