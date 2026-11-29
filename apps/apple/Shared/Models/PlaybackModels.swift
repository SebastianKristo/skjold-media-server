import Foundation
import AVFoundation
import VideoToolbox

struct DeviceProfile: Encodable, Sendable {
    var name: String
    var containers: [String]
    var videoCodecs: [String]
    var audioCodecs: [String]
    var maxHeight: Int?
    var supportsHdr: Bool

    /// Profile describing what AVPlayer on this device can direct-play.
    @MainActor
    static func current() -> DeviceProfile {
        #if os(tvOS)
        let name = "tvos"
        #elseif os(macOS)
        let name = "macos"
        #else
        let name = "ios"
        #endif

        var video = ["h264", "hevc"]
        // 'av01' – spelled out so the code also builds against SDKs without kCMVideoCodecType_AV1.
        let av1: CMVideoCodecType = 0x6176_3031
        if VTIsHardwareDecodeSupported(av1) {
            video.append("av1")
        }
        return DeviceProfile(
            name: name,
            containers: ["mp4", "m4v", "mov"],
            videoCodecs: video,
            audioCodecs: ["aac", "ac3", "eac3", "mp3", "flac", "alac"],
            maxHeight: nil,
            supportsHdr: AVPlayer.eligibleForHDRPlayback
        )
    }
}

struct PlaybackRequest: Encodable, Sendable {
    var mediaSourceId: String?
    var quality: String
    var startPosition: Double
    var audioIndex: Int?
    var subtitleId: String?
    var burnSubtitles: Bool
    var device: DeviceProfile
}

struct PlaybackInfo: Decodable, Sendable {
    var sessionId: String
    var method: String
    var url: String
    var isHls: Bool
    var duration: Double
    var startPosition: Double
    var mediaSourceId: String?
    var quality: String
    var audioTracks: [AudioTrack]
    var subtitleTracks: [SubtitleTrack]
    var selectedAudioIndex: Int?
    var selectedSubtitleId: String?
    /// An image subtitle is burned into the video – don't render an overlay for it.
    var subtitleBurnedIn: Bool
    var segments: [MediaSegment]
    var nextEpisode: ItemSummary?
    /// Human readable (Norwegian) reasons for transcoding.
    var transcodeReasons: [String]
    var trickplayUrl: String?

    enum CodingKeys: String, CodingKey {
        case sessionId, method, url, isHls, duration, startPosition, mediaSourceId, quality, audioTracks,
             subtitleTracks, selectedAudioIndex, selectedSubtitleId, subtitleBurnedIn, segments, nextEpisode,
             transcodeReasons, trickplayUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = c.value(.sessionId, "")
        method = c.value(.method, "direct")
        url = try c.decode(String.self, forKey: .url)
        isHls = c.value(.isHls, url.contains(".m3u8"))
        duration = c.value(.duration, 0)
        startPosition = c.value(.startPosition, 0)
        mediaSourceId = c.optional(.mediaSourceId)
        quality = c.value(.quality, "original")
        audioTracks = c.value(.audioTracks, [])
        subtitleTracks = c.value(.subtitleTracks, [])
        selectedAudioIndex = c.optional(.selectedAudioIndex)
        selectedSubtitleId = c.optional(.selectedSubtitleId)
        subtitleBurnedIn = c.value(.subtitleBurnedIn, false)
        segments = c.value(.segments, [])
        nextEpisode = c.optional(.nextEpisode)
        transcodeReasons = c.value(.transcodeReasons, [])
        trickplayUrl = c.optional(.trickplayUrl)
    }

    var methodLabel: String {
        switch method {
        case "direct": "Direkte avspilling"
        case "remux": "Remux"
        default: "Omkoding"
        }
    }
}

struct ProgressReport: Codable, Hashable, Sendable {
    var itemId: String
    var sessionId: String?
    var position: Double
    var paused: Bool
    var event: String?
}

/// Identifies something to play. Codable + Hashable so it can open a macOS window.
struct PlayRequest: Codable, Hashable, Sendable, Identifiable {
    var itemId: String
    /// nil = resume from the saved position, 0 = from start.
    var startPosition: Double?
    /// Subtitle picked on the detail page: nil = automatic, "" = off, otherwise a subtitle track id.
    var subtitleChoice: String? = nil
    var nonce = UUID()

    var id: UUID { nonce }
}
