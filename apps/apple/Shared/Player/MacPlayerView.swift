#if os(macOS)
import AVKit
import SwiftUI

/// Player window content on macOS: AVPlayerView + SwiftUI overlays (skip intro pill, next-episode card,
/// subtitle overlay, options popover).
struct MacPlayerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: PlayRequest

    @State private var controller: PlayerController?
    @State private var showOptions = false
    @State private var isHovering = false
    @Namespace private var glassSpace

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let controller {
                MacAVPlayerView(player: controller.player)
                    .ignoresSafeArea()
                if controller.isExternalPlaybackActive {
                    externalPlayback(controller)
                }
                SubtitleOverlayView(controller: controller)
                if controller.isLoading && controller.errorMessage == nil {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }
                overlays(controller)
            }
        }
        .onHover { isHovering = $0 }
        .navigationTitle(controller?.title ?? "Skjold")
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task {
            guard controller == nil else { return }
            let player = PlayerController(model: model, request: request)
            player.onRequestDismiss = { dismiss() }
            controller = player
            player.start()
        }
        .onDisappear {
            controller?.stop()
        }
    }

    @ViewBuilder
    private func overlays(_ controller: PlayerController) -> some View {
        VStack {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.title).font(.headline)
                    if let line = controller.subtitleLine {
                        Text(line).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                // AirPlay to an Apple TV / AirPlay TV (the stream switches to HLS with subtitles inside)
                MacAirPlayButton(player: controller.player)
                    .frame(width: 36, height: 36)
                    .skjoldGlass(.clear, in: Circle(), interactive: true)
                    .help("AirPlay")
                Button {
                    showOptions.toggle()
                } label: {
                    Image(systemName: "captions.bubble")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                        .skjoldGlass(.clear, in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .help("Lyd og undertekster")
                .popover(isPresented: $showOptions, arrowEdge: .bottom) {
                    NavigationStack {
                        PlayerOptionsView(controller: controller)
                    }
                    .frame(width: 380, height: 520)
                    .environment(model)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 36)
            .opacity(isHovering || controller.isPaused || showOptions ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: isHovering)

            Spacer()

            // The skip button and the next-episode card share one glass container, so the pill
            // morphs into the card when the credits start (Liquid Glass on macOS 26).
            GlassGroup(spacing: 16) {
            HStack(alignment: .bottom, spacing: 12) {
                Spacer()
                if controller.nextEpisode != nil {
                    nextEpisodeCard(controller)
                        .skjoldGlassID("playerAction", in: glassSpace)
                } else if controller.activeSkipSegment != nil {
                    Button {
                        controller.skipActiveSegment()
                    } label: {
                        Label(controller.skipTitle, systemImage: "forward.fill")
                            .font(.headline)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .skjoldGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("s", modifiers: [])
                    .skjoldGlassID("playerAction", in: glassSpace)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            }
            .padding(.trailing, 28)
            .padding(.bottom, 90) // above the floating AVPlayerView controls
            .animation(.easeInOut(duration: 0.25), value: controller.activeSkipSegment?.id)
            .animation(.easeInOut(duration: 0.25), value: controller.nextEpisode?.id)
        }
    }

    /// «Spilles på …» while AirPlay plays the video on a TV.
    private func externalPlayback(_ controller: PlayerController) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "airplayvideo")
                .font(.system(size: 56))
                .foregroundStyle(Theme.accent)
                .frame(width: 112, height: 112)
                .skjoldGlass(.clear, in: Circle())
            Text("Spilles på \(controller.externalDeviceName ?? "AirPlay-enhet")")
                .font(.title3.weight(.semibold))
            Text("Undertekster vises på TV-en.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .allowsHitTesting(false)
    }

    private func nextEpisodeCard(_ controller: PlayerController) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Neste episode").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let next = controller.nextEpisode {
                Text(next.cardSubtitle ?? next.title)
                    .font(.headline)
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                Button {
                    controller.playNextEpisode()
                } label: {
                    Label(controller.nextCountdown.map { "Spill av om \($0) s" } ?? "Spill av", systemImage: "play.fill")
                }
                .skjoldPrimaryButton()
                if controller.nextCountdown != nil {
                    Button("Se rulletekst") { controller.cancelAutoplay() }
                        .skjoldSecondaryButton()
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .skjoldGlass(cornerRadius: 16)
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }
}

/// System AirPlay route picker for this player's video.
struct MacAirPlayButton: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = false
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

struct MacAVPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
#endif
