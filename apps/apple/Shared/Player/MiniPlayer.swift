#if os(iOS)
import AVKit
import SwiftUI
import UIKit

// Minispilleren (eierens ønske 3.12.2026: «la meg lukke medievinduet uten å stoppe avspillingen»).
//
// ⌄ oppe til venstre i spilleren, ⌄ nederst eller et sveip ned på videoen lukker spillervinduet uten å stoppe. Den
// samme spilleren (PlayerController, AVPlayer og spillerkontrolleren) lever videre i `MiniPlayer.shared`, og en
// minispiller i Liquid Glass står nederst i appen (over fanelinjen på iPhone, nederst på iPad der fanelinjen står
// øverst): lite videobilde fra den samme AVPlayer-en, tittel (serie · SxEy), fremdrift, spill/pause, +10 s og ✕.
// Trykk på bildet eller tittelen åpner spilleren i full skjerm igjen der den var. ✕ stopper og rapporterer
// posisjonen som når spilleren lukkes. Fremdriften rapporteres til serveren som før mens den er minimert.
//
// «Neste episode»: som i bilde-i-bilde (postPlaySuspended) – helsiden etter avspilling vises ikke, men kortet og
// nedtellingen virker, så minispilleren går videre til neste episode av seg selv. Er det ikke noe mer å spille,
// lukkes minispilleren (og avspillingen stoppes) slik spilleren ellers ville lukket seg.
//
// Bilde-i-bilde: går appen i bakgrunnen mens minispilleren vises, tar bilde-i-bilde over fra det lille bildet.
//
// Bare én av minispilleren og Chromecast-minikontrollen vises (BottomPlayerSlot).

@MainActor
@Observable
final class MiniPlayer {
    static let shared = MiniPlayer()

    /// Spillervinduet som er minimert (nil = ingen minispiller).
    private(set) var host: CustomPlayerHostingController?
    /// Bilde-i-bilde fra det lille bildet (automatisk når appen går i bakgrunnen).
    @ObservationIgnored private(set) var pip = PictureInPictureHolder()

    var controller: PlayerController? { host?.controller }

    /// Spilleren er lukket uten å stoppe (kalles fra CustomPlayerHostingController.minimize).
    func show(_ player: CustomPlayerHostingController) {
        pip = PictureInPictureHolder()
        host = player
    }

    /// Åpner spilleren i full skjerm igjen, med avspillingen som går.
    func expand() {
        guard let player = host else { return }
        if pip.controller?.isPictureInPictureActive == true { pip.controller?.stopPictureInPicture() }
        host = nil
        player.restoreFromMini()
    }

    /// ✕: stopper avspillingen og rapporterer posisjonen.
    func close() {
        host?.close()
    }

    /// Spilleren er lukket (stoppet, eller tatt over av en ny avspilling).
    func release(_ player: CustomPlayerHostingController) {
        guard host === player else { return }
        if pip.controller?.isPictureInPictureActive == true { pip.controller?.stopPictureInPicture() }
        host = nil
    }

    /// Det lille bildet kom på skjermen: bilde-i-bilde følger det bildet som vises.
    func surfaceAppeared(_ layer: AVPlayerLayer) {
        pip.reattach(layer)
    }
}

/// Nederst i hver fane (TabRoot): minispilleren hvis spilleren er minimert, ellers Chromecast-minikontrollen.
struct BottomPlayerSlot: View {
    private var mini: MiniPlayer { MiniPlayer.shared }

    var body: some View {
        Group {
            if let controller = mini.controller {
                MiniPlayerBar(mini: mini, controller: controller)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                CastMiniPlayerSlot()
            }
        }
        .animation(Motion.standard, value: mini.host == nil)
    }
}

/// Minispilleren: glasskort med videobildet, tittelen, fremdriften og knappene.
private struct MiniPlayerBar: View {
    let mini: MiniPlayer
    let controller: PlayerController
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var regular: Bool { sizeClass == .regular }

    var body: some View {
        HStack(spacing: 12) {
            Button { mini.expand() } label: {
                HStack(spacing: 12) {
                    MiniVideoSurface(player: controller.player) { mini.surfaceAppeared($0) }
                        .frame(width: regular ? 112 : 80, height: regular ? 63 : 45)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                        }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        MiniPlayerTitles(controller: controller)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Åpne spilleren")
            .accessibilityHint("Viser spilleren i full skjerm igjen")

            HStack(spacing: regular ? 6 : 0) {
                MiniPlayerButton(symbol: controller.isPaused ? "play.fill" : "pause.fill",
                                 label: controller.isPaused ? "Spill av" : "Pause", size: 20) {
                    controller.togglePlayPause()
                }
                MiniPlayerButton(symbol: "goforward.10", label: "Frem 10 sekunder", size: 19) {
                    controller.skip(by: 10)
                }
                MiniPlayerButton(symbol: "xmark", label: "Stopp og lukk", size: 16) {
                    mini.close()
                }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                MiniPlayerProgress(fraction: controller.totalDuration > 0
                                   ? min(max(controller.currentTime / controller.totalDuration, 0), 1) : 0)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 3)
        }
        .foregroundStyle(.white)
        .skjoldGlass(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 4)
        .environment(\.colorScheme, .dark)
        // iPad: et kort midt nederst (fanelinjen står øverst); iPhone: hele bredden over fanelinjen
        .frame(maxWidth: regular ? 620 : .infinity)
        .padding(.horizontal, 12)
        .padding(.bottom, regular ? 10 : 6)
        // Sveip opp på minispilleren åpner spilleren igjen
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            if value.translation.height < -30, abs(value.translation.height) > abs(value.translation.width) { mini.expand() }
        })
    }
}

/// Tittelen og linjen under: «Serie» / «S1 · E2 · Episode» for episoder, filmnavnet og metalinjen ellers.
private struct MiniPlayerTitles: View {
    let controller: PlayerController

    var body: some View {
        let item = controller.currentItemSummary
        let title = item?.showTitle ?? (controller.title.isEmpty ? (item?.title ?? "") : controller.title)
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let line = subtitle(item), !line.isEmpty {
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
        }
    }

    private func subtitle(_ item: ItemSummary?) -> String? {
        guard let item else { return controller.detailLine }
        if item.type == .episode {
            let code = [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }].compactMap { $0 }
            return (code + [item.title]).joined(separator: " · ")
        }
        return controller.detailLine
    }
}

private struct MiniPlayerProgress: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Theme.accent).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 2.5)
        .accessibilityElement()
        .accessibilityLabel("Fremdrift")
        .accessibilityValue("\(Int(fraction * 100)) prosent")
    }
}

private struct MiniPlayerButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 19
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Det lille videobildet: et eget lag på den samme AVPlayer-en (ingen ny avspilling). Sier fra når laget kommer på
/// skjermen, så bilde-i-bilde kan starte fra det.
private struct MiniVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let onWindow: (AVPlayerLayer) -> Void

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        view.onWindow = onWindow
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.onWindow = onWindow
    }

    static func dismantleUIView(_ view: SurfaceView, coordinator: ()) {
        view.playerLayer.player = nil
    }

    final class SurfaceView: PlayerLayerUIView {
        var onWindow: ((AVPlayerLayer) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { onWindow?(playerLayer) }
        }
    }
}
#endif
