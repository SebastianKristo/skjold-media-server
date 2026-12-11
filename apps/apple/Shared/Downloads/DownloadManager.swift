#if !os(tvOS)
import Foundation
import Observation

/// Holds the completion handler iOS passes when it relaunches the app for background URLSession events.
@MainActor
enum BackgroundSessionCompletion {
    private static var handlers: [String: () -> Void] = [:]

    static func store(_ handler: @escaping () -> Void, for identifier: String) {
        handlers[identifier] = handler
    }

    static func complete(_ identifier: String) {
        handlers.removeValue(forKey: identifier)?()
    }
}

/// Offline downloads: asks the server to prepare a file (POST /api/downloads), polls the job until it is
/// ready, then fetches `/api/downloads/:id/file` with a background URLSession. Artwork, item JSON and
/// WebVTT subtitles are stored next to the media file in Application Support/Skjold/Downloads/<job>.
@MainActor
@Observable
final class DownloadManager {
    nonisolated static let sessionIdentifier = "no.skjold.downloads"

    private(set) var entries: [OfflineEntry] = []

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    private let delegate: DownloadSessionDelegate
    private let session: URLSession
    @ObservationIgnored private var lastSave = Date.distantPast

    init() {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        #if os(iOS)
        config.sessionSendsLaunchEvents = true
        #endif
        config.isDiscretionary = false
        config.timeoutIntervalForRequest = 120
        // Creating the session with the same identifier reconnects to transfers started in earlier launches.
        let sessionDelegate = DownloadSessionDelegate()
        delegate = sessionDelegate
        session = URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
        if let data = try? Data(contentsOf: DownloadPaths.indexURL),
           let saved = try? JSONDecoder().decode([OfflineEntry].self, from: data) {
            entries = saved
        }
        delegate.manager = self
    }

    func attach(to model: AppModel) {
        self.model = model
    }

    // MARK: Queries

    func entry(forItem itemId: String) -> OfflineEntry? {
        entries.first { $0.itemId == itemId }
    }

    func completedEntry(forItem itemId: String) -> OfflineEntry? {
        entries.first { $0.itemId == itemId && $0.localFileURL != nil }
    }

    var totalBytesOnDisk: Int64 {
        entries.reduce(0) { $0 + $1.sizeOnDisk }
    }

    static var availableCapacity: Int64? {
        let values = try? DownloadPaths.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// The next downloaded episode after `item` in the same show (used for offline autoplay).
    func nextOfflineEpisode(after item: ItemSummary) -> OfflineEntry? {
        guard item.type == .episode, let showId = item.showId else { return nil }
        let season = item.seasonNumber ?? 0, episode = item.episodeNumber ?? 0
        return entries
            .filter { $0.localFileURL != nil && $0.item.showId == showId }
            .filter { ($0.item.seasonNumber ?? 0, $0.item.episodeNumber ?? 0) > (season, episode) }
            .min { ($0.item.seasonNumber ?? 0, $0.item.episodeNumber ?? 0) < ($1.item.seasonNumber ?? 0, $1.item.episodeNumber ?? 0) }
    }

    // MARK: Commands

    /// Starts a download for a movie / episode, or every episode of a season / show.
    /// `deleteWatched` nil = brukerens standard («Slett etter sett» i innstillingene).
    func download(_ item: ItemSummary, quality: String, audioIndex: Int? = nil, deleteWatched: Bool? = nil) async throws {
        // Demoen («Prøv uten server») har ingen server å laste ned fra.
        if DemoMode.isActive { throw DemoMode.unavailableError }
        guard let api = model?.api else { return }
        let wantsDelete = deleteWatched ?? model?.preferences.downloadsDeleteWatched ?? false
        let jobs = try await api.createDownload(itemId: item.id, quality: quality, audioIndex: audioIndex, deleteWatched: wantsDelete)
        for job in jobs where !entries.contains(where: { $0.id == job.id }) {
            let summary = job.item ?? item
            var entry = OfflineEntry(id: job.id, itemId: job.itemId.isEmpty ? summary.id : job.itemId,
                                     quality: job.quality, item: summary, detail: nil, state: .preparing)
            entry.deleteWatched = job.deleteWatched ?? wantsDelete
            entry.serverProgress = job.progress
            entry.subtitles = []
            entries.append(entry)
            try? FileManager.default.createDirectory(at: entry.directory, withIntermediateDirectories: true)
            if job.status == .ready {
                startTransfer(entryId: job.id, job: job)
            }
        }
        save()
        startPolling()
    }

    func delete(_ entry: OfflineEntry) {
        let id = entry.id
        session.getAllTasks { tasks in
            tasks.filter { $0.taskDescription == id }.forEach { $0.cancel() }
        }
        try? FileManager.default.removeItem(at: entry.directory)
        entries.removeAll { $0.id == id }
        save()
        if let api = model?.api {
            Task { try? await api.deleteDownload(id) }
        }
    }

    func deleteAll() {
        for entry in entries { delete(entry) }
    }

    /// «Slett etter sett»: tittelen er sett ferdig – lokale kopier merket for det slettes (serveren rydder sin egen).
    /// Returnerer true når noe ble slettet.
    @discardableResult
    func watchedToEnd(itemId: String) -> Bool {
        let done = entries.filter { $0.itemId == itemId && $0.deleteWatched == true }
        for entry in done { delete(entry) }
        return !done.isEmpty
    }

    /// «Slett etter sett» av / på for én nedlasting (lokalt; serveren får beskjed når den kan nås).
    func setDeleteWatched(_ entry: OfflineEntry, _ on: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].deleteWatched = on
        save()
        if let api = model?.api {
            let id = entry.id
            Task { try? await api.setDownloadDeleteWatched(id, on) }
        }
    }

    func retry(_ entry: OfflineEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].state = .preparing
        entries[index].errorMessage = nil
        entries[index].bytesWritten = 0
        save()
        startPolling()
    }

    /// Called at launch / when connectivity returns: resume polling and re-create lost transfers.
    func resumePending() {
        startPolling()
        Task {
            let tasks = await session.allTasks
            let active = Set(tasks.compactMap(\.taskDescription))
            for entry in entries where entry.state == .downloading && !active.contains(entry.id) {
                startTransfer(entryId: entry.id, job: nil)
            }
        }
    }

    // MARK: Polling the server job

    private func startPolling() {
        guard pollTask == nil, entries.contains(where: { $0.state == .preparing }) else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let keepGoing = await self.pollOnce()
                if !keepGoing { break }
                try? await Task.sleep(for: .seconds(3))
            }
            self?.pollTask = nil
        }
    }

    /// Returns true while there are jobs still preparing.
    private func pollOnce() async -> Bool {
        guard let api = model?.api else { return false }
        let preparing = entries.filter { $0.state == .preparing }
        guard !preparing.isEmpty else { return false }
        for entry in preparing {
            do {
                let job = try await api.downloadJob(entry.id)
                guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { continue }
                entries[index].serverProgress = job.progress
                if let item = job.item { entries[index].item = item }
                switch job.status {
                case .ready:
                    startTransfer(entryId: entry.id, job: job)
                case .failed:
                    entries[index].state = .failed
                    entries[index].errorMessage = "Serveren klarte ikke å forberede filen."
                case .queued, .processing:
                    break
                }
            } catch APIError.notFound {
                if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                    entries[index].state = .failed
                    entries[index].errorMessage = "Nedlastingen finnes ikke lenger på serveren."
                }
            } catch {
                return true // offline – try again later
            }
        }
        save()
        return entries.contains { $0.state == .preparing }
    }

    // MARK: Transfer

    private func startTransfer(entryId: String, job: DownloadJob?) {
        guard let api = model?.api, let index = entries.firstIndex(where: { $0.id == entryId }) else { return }
        let path = job?.fileUrl ?? "/api/downloads/\(APIClient.pathComponent(entryId))/file"
        guard let url = api.mediaURL(path) else { return }
        var request = URLRequest(url: url)
        if let token = api.token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        #if os(macOS)
        request.allowsExpensiveNetworkAccess = true
        #else
        request.allowsExpensiveNetworkAccess = UserDefaults.standard.bool(forKey: "downloadsAllowCellular")
        #endif
        let task = session.downloadTask(with: request)
        task.taskDescription = entryId
        if let size = job?.size { entries[index].bytesExpected = size }
        entries[index].state = .downloading
        entries[index].bytesWritten = 0
        task.resume()
        save()

        let entry = entries[index]
        let subtitles = job?.subtitles ?? []
        Task { await fetchSidecars(for: entry, subtitles: subtitles, api: api) }
    }

    /// Item JSON, artwork and WebVTT subtitles stored next to the media file.
    private func fetchSidecars(for entry: OfflineEntry, subtitles: [SubtitleTrack], api: APIClient) async {
        let directory = entry.directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let detail = try? await api.item(entry.itemId)
        if let detail, let data = try? JSONEncoder().encode(detail) {
            try? data.write(to: directory.appendingPathComponent("item.json"), options: .atomic)
        }

        let item = detail?.summary ?? entry.item
        let images: [(String, String?, Int)] = [
            ("poster", item.posterUrl, ImageWidth.poster),
            ("backdrop", item.backdropUrl, ImageWidth.backdrop),
            ("thumb", item.thumbUrl ?? item.backdropUrl, ImageWidth.thumb),
            ("logo", item.logoUrl, ImageWidth.logo),
        ]
        for (kind, path, width) in images {
            guard let url = api.imageURL(path, width: width), let data = await ImagePipeline.shared.data(for: url) else { continue }
            try? data.write(to: directory.appendingPathComponent("\(kind).img"), options: .atomic)
        }

        var tracks = subtitles
        if tracks.isEmpty { tracks = detail?.mediaSources.first?.subtitleTracks ?? [] }
        var stored: [OfflineSubtitle] = []
        for track in tracks where track.textBased {
            let path = track.url ?? "/api/subtitles/\(APIClient.pathComponent(track.id)).vtt"
            guard let text = try? await api.text(path) else { continue }
            let fileName = "sub-\(DownloadPaths.safe(track.id)).vtt"
            do {
                try text.write(to: directory.appendingPathComponent(fileName), atomically: true, encoding: .utf8)
                stored.append(OfflineSubtitle(track: track, fileName: fileName))
            } catch {
                continue
            }
        }

        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        if let detail { entries[index].detail = detail }
        entries[index].subtitles = stored
        save()
    }

    // MARK: Delegate callbacks (main actor)

    fileprivate func transferProgress(id: String, written: Int64, expected: Int64) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].bytesWritten = written
        if expected > 0 { entries[index].bytesExpected = expected }
        if entries[index].state != .downloading { entries[index].state = .downloading }
        if Date().timeIntervalSince(lastSave) > 5 { save() }
    }

    fileprivate func transferFinished(id: String, errorMessage: String?) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        if let errorMessage {
            entries[index].state = .failed
            entries[index].errorMessage = errorMessage
        } else {
            entries[index].state = .completed
            entries[index].completedAt = Date()
            entries[index].bytesWritten = entries[index].sizeOnDisk
            entries[index].bytesExpected = entries[index].sizeOnDisk
        }
        save()
    }

    private func save() {
        lastSave = Date()
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: DownloadPaths.indexURL, options: .atomic)
    }
}

/// URLSession delegate for the background session. Runs on the session's delegate queue and hops to the
/// main actor for state updates. The downloaded file must be moved before `didFinishDownloadingTo` returns.
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: DownloadManager?

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        var failure: String?
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            failure = "Serveren svarte med feil (\(http.statusCode))."
        } else {
            let destination = DownloadPaths.mediaURL(for: id)
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: location, to: destination)
            } catch {
                failure = "Kunne ikke lagre filen: \(error.localizedDescription)"
            }
        }
        let message = failure
        Task { @MainActor [weak self] in
            self?.manager?.transferFinished(id: id, errorMessage: message)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        Task { @MainActor [weak self] in
            self?.manager?.transferProgress(id: id, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        if (error as? URLError)?.code == .cancelled { return }
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.manager?.transferFinished(id: id, errorMessage: "Nedlastingen ble avbrutt: \(message)")
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier ?? DownloadManager.sessionIdentifier
        Task { @MainActor in
            BackgroundSessionCompletion.complete(identifier)
        }
    }
}
#endif
