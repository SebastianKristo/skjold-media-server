#if os(iOS)
import Foundation
import MediaPlayer
import UIKit

/// Lock screen / Control Center / AirPlay remote for the custom iPhone/iPad player (AVPlayerLayer doesn't publish
/// Now Playing by itself): title, series, artwork, position, play/pause, ±10/30 s, next episode and scrubbing.
@MainActor
final class NowPlayingBridge {
    private weak var controller: PlayerController?
    private var targets: [(MPRemoteCommand, Any)] = []
    private var artworkPath: String?
    private var artwork: MPMediaItemArtwork?

    func attach(_ controller: PlayerController) {
        detach()
        self.controller = controller
        let center = MPRemoteCommandCenter.shared()

        func on(_ command: MPRemoteCommand, _ handler: @escaping @MainActor (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            command.isEnabled = true
            let token = command.addTarget { event in
                MainActor.assumeIsolated { handler(event) }
            }
            targets.append((command, token))
        }

        on(center.playCommand) { [weak self] _ in
            guard let c = self?.controller else { return .noActionableNowPlayingItem }
            c.play()
            return .success
        }
        on(center.pauseCommand) { [weak self] _ in
            guard let c = self?.controller else { return .noActionableNowPlayingItem }
            c.pause()
            return .success
        }
        on(center.togglePlayPauseCommand) { [weak self] _ in
            guard let c = self?.controller else { return .noActionableNowPlayingItem }
            c.togglePlayPause()
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10, 30]
        center.skipForwardCommand.preferredIntervals = [10, 30]
        on(center.skipBackwardCommand) { [weak self] event in
            guard let c = self?.controller else { return .noActionableNowPlayingItem }
            c.skip(by: -((event as? MPSkipIntervalCommandEvent)?.interval ?? 10))
            return .success
        }
        on(center.skipForwardCommand) { [weak self] event in
            guard let c = self?.controller else { return .noActionableNowPlayingItem }
            c.skip(by: (event as? MPSkipIntervalCommandEvent)?.interval ?? 10)
            return .success
        }
        on(center.nextTrackCommand) { [weak self] _ in
            guard let c = self?.controller, c.hasNextEpisode else { return .noSuchContent }
            c.playNextEpisode()
            return .success
        }
        on(center.changePlaybackPositionCommand) { [weak self] event in
            guard let c = self?.controller, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            c.seek(to: event.positionTime)
            return .success
        }
        center.previousTrackCommand.isEnabled = false
    }

    func detach() {
        for (command, token) in targets { command.removeTarget(token) }
        targets.removeAll()
        if controller != nil { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        controller = nil
        artworkPath = nil
        artwork = nil
    }

    func update(_ controller: PlayerController) {
        guard self.controller === controller else { return }
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = controller.hasNextEpisode
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: controller.headline.isEmpty ? controller.title : controller.headline,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: controller.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: controller.isPaused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if let summary = controller.currentItemSummary {
            if summary.type == .episode {
                info[MPMediaItemPropertyArtist] = summary.showTitle ?? controller.title
                info[MPMediaItemPropertyAlbumTitle] = Format.episodeCode(season: summary.seasonNumber, episode: summary.episodeNumber)
            } else if let year = summary.year {
                info[MPMediaItemPropertyArtist] = String(year)
            }
        }
        if controller.totalDuration > 0 { info[MPMediaItemPropertyPlaybackDuration] = controller.totalDuration }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        loadArtworkIfNeeded(controller)
    }

    private func loadArtworkIfNeeded(_ controller: PlayerController) {
        let path = controller.artworkPath
        guard path != artworkPath else { return }
        artworkPath = path
        artwork = nil
        guard let url = controller.model.api.imageURL(path, width: ImageWidth.poster) else { return }
        Task { [weak self] in
            guard let data = await ImagePipeline.shared.data(for: url), let image = UIImage(data: data) else { return }
            guard let self, self.artworkPath == path else { return }
            self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            if let controller = self.controller { self.update(controller) }
        }
    }
}
#endif
