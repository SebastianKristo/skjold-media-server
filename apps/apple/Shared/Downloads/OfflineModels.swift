#if !os(tvOS)
import Foundation

/// A locally stored (or in-progress) offline download. One entry per server download job.
struct OfflineEntry: Codable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        /// Server is converting / preparing the file (job queued or processing).
        case preparing
        /// File is being transferred to the device.
        case downloading
        case completed
        case failed
    }

    var id: String              // server job id
    var itemId: String
    var quality: String
    var item: ItemSummary
    var detail: ItemDetail?
    var state: State
    /// Server-side conversion progress 0...1.
    var serverProgress: Double = 0
    var bytesWritten: Int64 = 0
    var bytesExpected: Int64 = 0
    var subtitles: [OfflineSubtitle] = []
    var errorMessage: String?
    var addedAt = Date()
    var completedAt: Date?
    /// «Slett etter sett»: den lokale kopien slettes når tittelen er sett ferdig (nil i eldre lagrede lister).
    var deleteWatched: Bool?

    /// Combined progress for UI: preparation counts as the first 10 %.
    var overallProgress: Double {
        switch state {
        case .preparing: return serverProgress * 0.1
        case .downloading:
            guard bytesExpected > 0 else { return 0.1 }
            return 0.1 + 0.9 * Double(bytesWritten) / Double(bytesExpected)
        case .completed: return 1
        case .failed: return 0
        }
    }

    var directory: URL { DownloadPaths.directory(for: id) }
    var mediaURL: URL { DownloadPaths.mediaURL(for: id) }
    var localFileURL: URL? {
        state == .completed && FileManager.default.fileExists(atPath: mediaURL.path) ? mediaURL : nil
    }

    func localImageURL(_ kind: String) -> URL? {
        let url = directory.appendingPathComponent("\(kind).img")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var sizeOnDisk: Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: mediaURL.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    var statusText: String {
        switch state {
        case .preparing:
            return serverProgress > 0 ? "Forberedes på serveren · \(Int(serverProgress * 100)) %" : "I kø på serveren"
        case .downloading:
            if bytesExpected > 0 {
                return "Laster ned · \(Format.bytes(bytesWritten)) av \(Format.bytes(bytesExpected))"
            }
            return "Laster ned …"
        case .completed:
            return [QualityProfile.label(for: quality), Format.bytes(sizeOnDisk)].joined(separator: " · ")
        case .failed:
            return errorMessage ?? "Nedlastingen feilet"
        }
    }
}

struct OfflineSubtitle: Codable, Hashable, Sendable {
    var track: SubtitleTrack
    var fileName: String
}

enum DownloadPaths {
    static var root: URL {
        let url = AppPaths.supportDirectory.appendingPathComponent("Downloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static var indexURL: URL { root.appendingPathComponent("downloads.json") }

    static func directory(for jobId: String) -> URL {
        root.appendingPathComponent(safe(jobId), isDirectory: true)
    }

    static func mediaURL(for jobId: String) -> URL {
        directory(for: jobId).appendingPathComponent("media.mp4")
    }

    static func safe(_ id: String) -> String {
        id.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined()
    }
}
#endif

/// «Last ned for reise» (fly eller hytte): de fire kvalitetsvalgene, likt på web og Android (GET /api/downloads/presets).
/// Mindre kvaliteter konverteres av Jellyfin på serveren.
struct TravelPreset: Identifiable, Hashable, Sendable {
    var id: String
    var label: String
    var quality: String

    static let all: [TravelPreset] = [
        TravelPreset(id: "original", label: "Original", quality: "original"),
        TravelPreset(id: "high", label: "Høy (1080p)", quality: "1080p-8"),
        TravelPreset(id: "medium", label: "Middels (720p)", quality: "720p-3"),
        TravelPreset(id: "small", label: "Liten (480p)", quality: "480p-1"),
    ]

    /// Kvalitetene fra serveren som ikke er et reisevalg (vises under «Andre kvaliteter»).
    static func others(_ qualities: [QualityProfile]) -> [QualityProfile] {
        let preset = Set(all.map(\.quality))
        return qualities.filter { !preset.contains($0.id) }
    }
}
