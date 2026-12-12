import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @AppStorage("appearance") private var appearance = "dark"

    var body: some View {
        content
            // «Vifte»-animasjonen ved kaldstart (Design/LaunchAnimation.swift); tones over i appen når første skjerm er klar.
            .launchSplash(isReady: model.phase != .launching)
            .environment(\.layout, layout)
            .tint(Theme.accent)
            .preferredColorScheme(colorScheme)
            .task {
                StartupLog.step("RootView vises (fase: \(model.phase))")
                await model.bootstrap()
            }
            .onChange(of: model.phase) { _, phase in StartupLog.step("Fase: \(phase)") }
            // Har første skjerm stått i 5 sekunder uten krasj, er oppstarten vellykket (vakten i StartupLog.swift).
            .task {
                try? await Task.sleep(for: .seconds(5))
                StartupLog.finishLaunch()
            }
            // skjold://link?code=… («Koble til en enhet») and skjold://auth?code=… (browser sign-in).
            .onOpenURL { model.handleOpenURL($0) }
            #if os(macOS)
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .frame(minWidth: 900, minHeight: 600)
            #endif
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .launching:
            LoadingView()
                .background(Theme.background)
        case .needsServer:
            #if os(tvOS)
            TVConnectView()
            #else
            NavigationStack { ConnectView() }
            #endif
        case .needsLogin:
            #if os(tvOS)
            TVLoginView()
            #else
            NavigationStack { LoginView() }
            #endif
        case .ready:
            #if os(iOS)
            if model.showSetupWizard && model.isAdmin {
                // Oppsettveiviseren etter førstegangsoppsettet eller «Kjør veiviseren» (Screens/ServerSetupWizard.swift)
                ServerSetupWizard()
            } else {
                mainContent
            }
            #elseif os(macOS)
            if model.showSetupWizard && model.isAdmin {
                // Mac: som webklienten, uten glass (Mac/MacSetupWizard.swift)
                MacSetupWizard()
            } else {
                mainContent
            }
            #else
            mainContent
            #endif
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        MainView()
            .sheet(item: Binding(get: { model.linkRequest }, set: { model.linkRequest = $0 })) { request in
                #if os(macOS)
                // Mac: samme dialog som /link på web (Shared/Mac/MacLinkDevice.swift).
                MacLinkDeviceSheet(initialCode: request.code)
                    .environment(model)
                #else
                LinkDeviceSheet(initialCode: request.code)
                    .environment(model)
                #endif
            }
            .modifier(ProfilePickerPresenter())
            #if !os(macOS)
            // Aktivitet og «noe nytt i biblioteket» (Shared/Activity): ringen, meldingene og libraryVersion
            .modifier(ActivityWatcher())
            #endif
            #if !os(tvOS)
            // «Se sammen»: the sheet on iPhone and invitation links (skjold://party?code=…).
            .modifier(PartyPresenter())
            #endif
    }

    private var layout: LayoutMetrics {
        #if os(iOS)
        horizontalSizeClass == .regular ? .tablet : .phone
        #else
        .platformDefault
        #endif
    }

    private var colorScheme: ColorScheme? {
        #if os(tvOS)
        return .dark
        #else
        switch appearance {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
        #endif
    }
}
