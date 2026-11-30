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
    /// Highest H.264 level (41 = 4.1) – Chromecast. nil = no limit.
    var maxH264Level: Int? = nil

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

    /// Chromecast / Google TV (Default Media Receiver) – the server's `cast` profile: H.264 High ≤ 4.1, 1080p, SDR,
    /// AAC + AC-3/E-AC-3 passthrough. HEVC only when the receiver is known to decode it (Chromecast with Google TV 4K).
    static func chromecast(hevc: Bool = false) -> DeviceProfile {
        DeviceProfile(name: "cast", containers: [], videoCodecs: hevc ? ["h264", "hevc"] : ["h264"],
                      audioCodecs: ["aac", "mp3", "ac3", "eac3"], maxHeight: 1080, supportsHdr: false, maxH264Level: 41)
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
    // Casting (docs/API.md «Casting»). nil fields are left out of the JSON.
    /// "chromecast" | "airplay": the TV fetches the stream itself → HLS with absolute URLs, never a direct file.
    var castTarget: String? = nil
    /// "hls": text subtitles as WebVTT renditions in the master playlist (visible on the TV).
    var subtitleDelivery: String? = nil
    /// The phone reaches the server on the LAN – the TV should use the LAN address too.
    var sameNetwork: Bool? = nil
    /// A queued episode (Chromecast queue) – not playing yet.
    var castQueued: Bool? = nil
    /// Send `subtitleId: null` (= no subtitle) instead of leaving it out (= server picks from the preferences).
    var subtitleOff = false

    enum CodingKeys: String, CodingKey {
        case mediaSourceId, quality, startPosition, audioIndex, subtitleId, burnSubtitles, device,
             castTarget, subtitleDelivery, sameNetwork, castQueued
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(mediaSourceId, forKey: .mediaSourceId)
        try c.encode(quality, forKey: .quality)
        try c.encode(startPosition, forKey: .startPosition)
        try c.encodeIfPresent(audioIndex, forKey: .audioIndex)
        if let subtitleId {
            try c.encode(subtitleId, forKey: .subtitleId)
        } else if subtitleOff {
            try c.encodeNil(forKey: .subtitleId)
        }
        try c.encode(burnSubtitles, forKey: .burnSubtitles)
        try c.encode(device, forKey: .device)
        try c.encodeIfPresent(castTarget, forKey: .castTarget)
        try c.encodeIfPresent(subtitleDelivery, forKey: .subtitleDelivery)
        try c.encodeIfPresent(sameNetwork, forKey: .sameNetwork)
        try c.encodeIfPresent(castQueued, forKey: .castQueued)
    }
}

/// Sidecar WebVTT for a cast receiver (absolute URL, no auth, CORS).
struct CastSubtitle: Decodable, Hashable, Sendable {
    var id: String
    var language: String?
    var title: String?
    var forced: Bool
    var url: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        language = c.optional(.language)
        title = c.optional(.title)
        forced = c.value(.forced, false)
        url = try c.decode(String.self, forKey: .url)
    }

    enum CodingKeys: String, CodingKey { case id, language, title, forced, url }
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
    /// Thumbnail sheets for scrubbing previews (nil until the server has generated them).
    var trickplay: Trickplay?
    // Casting (nil / empty on older servers)
    var castTarget: String?
    /// "hls" when the text subtitles are inside the HLS stream, otherwise "sidecar".
    var subtitleDelivery: String?
    /// Absolute base the receiver should use for relative paths (images), e.g. "http://192.168.1.10:7979".
    var castBaseUrl: String?
    /// Absolute HLS master URL for the receiver.
    var castUrl: String?
    /// "ts" | "fmp4" – Cast `hlsSegmentFormat` / `hlsVideoSegmentFormat`.
    var hlsSegmentFormat: String?
    var castSubtitles: [CastSubtitle]

    enum CodingKeys: String, CodingKey {
        case sessionId, method, url, isHls, duration, startPosition, mediaSourceId, quality, audioTracks,
             subtitleTracks, selectedAudioIndex, selectedSubtitleId, subtitleBurnedIn, segments, nextEpisode,
             transcodeReasons, trickplayUrl, trickplay,
             castTarget, subtitleDelivery, castBaseUrl, castUrl, hlsSegmentFormat, castSubtitles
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
        trickplay = c.optional(.trickplay)
        castTarget = c.optional(.castTarget)
        subtitleDelivery = c.optional(.subtitleDelivery)
        castBaseUrl = c.optional(.castBaseUrl)
        castUrl = c.optional(.castUrl)
        hlsSegmentFormat = c.optional(.hlsSegmentFormat)
        castSubtitles = c.value(.castSubtitles, [])
    }

    /// Subtitles are inside the HLS stream (renditions) – the player selects them, no overlay.
    var hasHlsSubtitles: Bool { isHls && subtitleDelivery == "hls" }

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
    /// Audio track index picked on the detail page (nil = automatic from preferences).
    var audioIndex: Int? = nil
    /// Version (media source) picked on the detail page (nil = the first / best one).
    var mediaSourceId: String? = nil
    /// «Se sammen»: the room whose timeline this player follows (nil = on its own).
    var partyCode: String? = nil
    var nonce = UUID()

    var id: UUID { nonce }
}


/// Trickplay sheet layout (see docs/API.md «Trickplay»).
struct Trickplay: Codable, Hashable, Sendable {
    var interval: Double
    var width: Double
    var height: Double
    var columns: Int
    var rows: Int
    var count: Int
    var sheetUrl: String

    /// Sheet index and the column/row of the thumbnail for a time.
    func position(at seconds: Double) -> (sheet: Int, column: Int, row: Int) {
        let index = min(max(0, Int(seconds / max(interval, 1))), max(0, count - 1))
        let perSheet = max(1, columns * rows)
        let inSheet = index % perSheet
        return (index / perSheet, inSheet % max(columns, 1), inSheet / max(columns, 1))
    }

    func sheetPath(_ sheet: Int) -> String {
        sheetUrl.replacingOccurrences(of: "{index}", with: String(sheet))
    }
}
