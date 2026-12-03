#if os(iOS) || os(tvOS)
import AVKit
import SwiftUI
import UIKit

/// Presents the native AVPlayerViewController modally (gives the system close button, PiP, AirPlay,
/// Siri Remote handling on tvOS).
@MainActor
final class PlayerPresenter {
    static let shared = PlayerPresenter()

    /// Kept alive while Picture in Picture runs without a presented player UI.
    fileprivate var pictureInPictureController: SkjoldPlayerViewController?
    #if os(iOS)
    /// iPhone/iPad custom player kept alive during Picture in Picture or while it is minimized (MiniPlayer.swift).
    var activeCustomPlayer: CustomPlayerHostingController?

    /// Testkrok (`-SkjoldMinimize`, LaunchHook.swift): minimerer spilleren som vises.
    func minimizePresentedPlayer() {
        (Self.topViewController() as? CustomPlayerHostingController)?.minimize()
    }
    #endif

    func present(_ request: PlayRequest, model: AppModel) {
        guard let presenter = Self.topViewController() else { return }
        let controller = PlayerController(model: model, request: request)
        #if os(iOS)
        // iPhone / iPad: Skjold's own player UI (see CustomPlayerView).
        // En ny avspilling tar over: den i bilde-i-bilde eller minispilleren stoppes (posisjonen rapporteres).
        if let previous = activeCustomPlayer {
            previous.close()
            activeCustomPlayer = nil
        }
        MiniPlayer.shared.close()
        let viewController = CustomPlayerHostingController(controller: controller)
        #else
        // Apple TV: the system player (Siri Remote, transport bar menus, contextual actions).
        let viewController = SkjoldPlayerViewController(controller: controller)
        #endif
        // Bestill avspillingen med en gang – serveren og strømmen laster mens spilleren glir inn.
        controller.start()
        presenter.present(viewController, animated: true)
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

final class SkjoldPlayerViewController: AVPlayerViewController, AVPlayerViewControllerDelegate {
    let controller: PlayerController
    private var subtitleHost: UIHostingController<SubtitleOverlayView>?
    #if os(tvOS)
    /// «Neste episode» card top right (Skjold's own; the buttons are the system contextual actions).
    private var infoHost: UIHostingController<TVPlayerInfoCard>?
    #endif
    private var isInPictureInPicture = false
    private var restoringFromPictureInPicture = false

    /// iOS: `transportBarCustomMenuItems` is resolved at runtime (it is public on tvOS; on iOS we only use
    /// it when the running OS exposes it). Otherwise a contextual action opens our SwiftUI picker.
    private var supportsTransportBarMenus: Bool {
        #if os(tvOS)
        return true
        #else
        return responds(to: NSSelectorFromString("setTransportBarCustomMenuItems:"))
        #endif
    }

    init(controller: PlayerController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        player = controller.player
        delegate = self
        #if os(iOS)
        allowsPictureInPicturePlayback = true
        canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        installSubtitleOverlay()

        controller.onStateChange = { [weak self] in
            self?.refreshControls()
        }
        controller.onRequestDismiss = { [weak self] in
            guard let self else { return }
            if self.presentingViewController != nil {
                self.dismiss(animated: true)
            } else {
                self.controller.stop()
            }
        }
        refreshControls()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Closing the player (Done / swipe down / Menu on the Siri Remote) – unless PiP took over.
        if (isBeingDismissed || presentingViewController == nil) && !isInPictureInPicture {
            controller.stop()
            controller.onStateChange = nil
        }
    }

    private func installSubtitleOverlay() {
        let host = UIHostingController(rootView: SubtitleOverlayView(controller: controller))
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        addChild(host)
        if let overlay = contentOverlayView {
            host.view.frame = overlay.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(host.view)
        }
        host.didMove(toParent: self)
        subtitleHost = host

        #if os(tvOS)
        let info = UIHostingController(rootView: TVPlayerInfoCard(controller: controller))
        info.view.backgroundColor = .clear
        info.view.isUserInteractionEnabled = false
        addChild(info)
        if let overlay = contentOverlayView {
            info.view.frame = overlay.bounds
            info.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(info.view)
        }
        info.didMove(toParent: self)
        infoHost = info
        #endif
    }

    // MARK: Contextual actions & menus

    private func refreshControls() {
        var actions: [UIAction] = []
        if controller.activeSkipSegment != nil {
            actions.append(UIAction(title: controller.skipTitle, image: UIImage(systemName: "forward.fill")) { [weak self] _ in
                self?.controller.skipActiveSegment()
            })
        }
        if controller.nextEpisode != nil {
            // «Spill av om 10» / «Spill av neste» får fokus av seg selv; det første sekundet gjør et trykk ingenting
            // (playNextFromCard), så et trykk ment for spilleren ikke starter neste episode ved et uhell.
            actions.append(UIAction(title: controller.nextEpisodeTitle, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.controller.playNextFromCard()
            })
            actions.append(UIAction(title: "Lukk", image: UIImage(systemName: "xmark")) { [weak self] _ in
                self?.controller.dismissNextOffer()
            })
        }
        #if os(iOS)
        if !supportsTransportBarMenus, controller.isPaused, !controller.isLoading {
            actions.append(UIAction(title: "Lyd og undertekster", image: UIImage(systemName: "captions.bubble")) { [weak self] _ in
                self?.presentOptionsSheet()
            })
        }
        #endif
        #if os(tvOS)
        contextualActions = actions
        // «Se sammen»: in a «Verten velger» room members can't scrub or skip (the host is the clock).
        requiresLinearPlayback = controller.partySync?.locked == true
        #else
        _ = actions // iOS uses CustomPlayerView instead of this controller
        #endif

        #if os(tvOS)
        // «Undertekster» and «Innstillinger» (Kvalitet / Undertekster / Lyd / Avspillingsalternativer).
        transportBarCustomMenuItems = TVPlayerMenuBuilder.menus(
            for: controller,
            refresh: { [weak self] in self?.refreshControls() },
            // «Gå til»: ingen minispiller på TV-en – spilleren lukkes (posisjonen lagres) og siden åpnes bak den.
            open: { [weak self] id in
                guard let self else { return }
                self.controller.model.openItem(id)
                self.dismiss(animated: true)
            }
        )
        #else
        let menus = PlayerMenuBuilder.menus(for: controller)
        if supportsTransportBarMenus {
            setValue(menus, forKey: "transportBarCustomMenuItems")
        }
        #endif
    }

    #if os(tvOS)
    // MARK: Siri Remote

    /// Alle knapper på fjernkontrollen betyr at noen ser på: telleren for «Neste episode» starter på null.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        controller.noteUserActivity()
        super.pressesBegan(presses, with: event)
    }

    // MARK: «Se sammen» – the system transport bar seeks the AVPlayer directly

    func playerViewController(_ playerViewController: AVPlayerViewController,
                              timeToSeekAfterUserNavigatedFrom oldTime: CMTime, to targetTime: CMTime) -> CMTime {
        controller.noteUserActivity()
        guard let sync = controller.partySync, targetTime.seconds.isFinite else { return targetTime }
        return sync.allowsSeek(to: targetTime.seconds) ? targetTime : oldTime
    }
    #endif

    #if os(iOS)
    private func presentOptionsSheet() {
        let root = NavigationStack {
            PlayerOptionsView(controller: controller) { [weak self] in
                self?.presentedViewController?.dismiss(animated: true)
            }
        }
        .environment(controller.model)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)

        let host = UIHostingController(rootView: root)
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        if #available(iOS 26, tvOS 26, *) {
            // Let the Liquid Glass sheet material show through (partial-height sheets are glass on 26).
            host.view.backgroundColor = .clear
        }
        present(host, animated: true)
    }

    // MARK: Picture in Picture

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isInPictureInPicture = true
        PlayerPresenter.shared.pictureInPictureController = self
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isInPictureInPicture = false
        if !restoringFromPictureInPicture && presentingViewController == nil {
            controller.stop()
        }
        restoringFromPictureInPicture = false
        PlayerPresenter.shared.pictureInPictureController = nil
    }

    func playerViewController(_ playerViewController: AVPlayerViewController,
                              restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        restoringFromPictureInPicture = true
        if presentingViewController == nil, let top = PlayerPresenter.topViewController() {
            top.present(self, animated: true) { completionHandler(true) }
        } else {
            completionHandler(true)
        }
    }
    #endif
}

/// Builds "Undertekster", "Lyd" and "Kvalitet" menus for `transportBarCustomMenuItems`.
@MainActor
enum PlayerMenuBuilder {
    static func menus(for controller: PlayerController) -> [UIMenuElement] {
        var menus: [UIMenuElement] = []

        // Subtitles
        var subtitleItems: [UIMenuElement] = [
            UIAction(title: "Av", state: controller.selectedSubtitle == nil ? .on : .off) { [weak controller] _ in
                controller?.selectSubtitle(nil)
            },
        ]
        for track in controller.subtitleTracks {
            subtitleItems.append(UIAction(title: track.displayName,
                                          state: controller.selectedSubtitle?.id == track.id ? .on : .off) { [weak controller] _ in
                controller?.selectSubtitle(track)
            })
        }
        var subtitleChildren: [UIMenuElement] = [UIMenu(title: "", options: .displayInline, children: subtitleItems)]
        if controller.selectedSubtitle?.textBased == true {
            let steps: [(String, Double)] = [("−1 s", -1), ("−0,1 s", -0.1), ("+0,1 s", 0.1), ("+1 s", 1)]
            var offsetItems: [UIMenuElement] = steps.map { step in
                UIAction(title: step.0) { [weak controller] _ in controller?.adjustSubtitleOffset(by: step.1) }
            }
            offsetItems.append(UIAction(title: "Nullstill") { [weak controller] _ in controller?.resetSubtitleOffset() })
            if !controller.isOffline, controller.subtitleOffset != 0 {
                offsetItems.append(UIAction(title: "Lagre på serveren", image: UIImage(systemName: "square.and.arrow.down")) { [weak controller] _ in
                    controller?.saveSubtitleOffset()
                })
            }
            subtitleChildren.append(UIMenu(title: "Forskyvning (\(Format.offset(controller.subtitleOffset)))",
                                           image: UIImage(systemName: "timer"), children: offsetItems))
        }
        menus.append(UIMenu(title: "Undertekster", image: UIImage(systemName: "captions.bubble"), children: subtitleChildren))

        guard !controller.isOffline else { return menus }

        // Audio
        if controller.audioTracks.count > 1 {
            let audioItems: [UIMenuElement] = controller.audioTracks.map { track in
                UIAction(title: track.displayName, state: controller.selectedAudioIndex == track.index ? .on : .off) { [weak controller] _ in
                    controller?.selectAudio(track.index)
                }
            }
            menus.append(UIMenu(title: "Lyd", image: UIImage(systemName: "speaker.wave.2"), children: audioItems))
        }

        // Quality
        let qualityItems: [UIMenuElement] = controller.model.qualities.map { quality in
            UIAction(title: quality.label, state: controller.quality == quality.id ? .on : .off) { [weak controller] _ in
                controller?.selectQuality(quality.id)
            }
        }
        menus.append(UIMenu(title: "Kvalitet", image: UIImage(systemName: "slider.horizontal.3"), children: qualityItems))
        return menus
    }
}
#endif
