import Foundation

/// Persists playback progress reports that could not be delivered (offline playback, flaky network)
/// and flushes them when the server is reachable again. Only the latest report per item is kept.
@MainActor
final class ProgressQueue {
    private(set) var pending: [ProgressReport] = []
    private var isFlushing = false

    private static var fileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("progress-queue.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode([ProgressReport].self, from: data) {
            pending = saved
        }
    }

    func enqueue(_ report: ProgressReport) {
        var stored = report
        stored.sessionId = nil // the session is long gone when we flush
        pending.removeAll { $0.itemId == report.itemId }
        pending.append(stored)
        save()
    }

    func flush(using api: APIClient) async {
        guard !isFlushing, !pending.isEmpty else { return }
        isFlushing = true
        defer { isFlushing = false }
        for report in pending {
            do {
                // Send the final position as a stop event so the server updates played state.
                var final = report
                final.event = "stop"
                try await api.reportProgress(final)
                pending.removeAll { $0 == report }
                save()
            } catch {
                break
            }
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(pending) else { return }
        try? data.write(to: Self.fileURL, options: .atomic)
    }
}

/// Well-known on-disk locations.
enum AppPaths {
    /// Application Support/Skjold (created on demand, excluded from backups).
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        var url = base.appendingPathComponent("Skjold", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    static var cachesDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Skjold", isDirectory: true)
    }
}
