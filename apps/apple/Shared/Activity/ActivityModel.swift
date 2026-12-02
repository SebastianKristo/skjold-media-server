#if !os(macOS)
import SwiftUI

// Aktivitet og skanning på iPhone, iPad og Apple TV (som aktivitetsringen på web, PR 180 og 210).
//  - iPhone og iPad (administratorer): ringen i toppfeltet viser fremdriften fra GET /api/tasks, panelet viser
//    «Skanner Serier», prosent, «Fant: The Blacklist · S11 E3» og resultatet til slutt («Serier: 3 nye (…)»).
//  - Alle (også Apple TV): GET /api/libraries/changes hvert 30. sekund. Når tallet endrer seg, kom det noe nytt,
//    og Hjem og biblioteket lastes på nytt (`AppModel.libraryVersion`).
// Mac-appen har sin egen aktivitetsknapp (Shared/Mac/MacTopBarItems.swift).

/// Én rad fra GET /api/tasks (docs/API.md, «Aktivitet»). Leses romslig, så eldre servere uten de nye feltene virker.
struct ActivityTask: Decodable, Identifiable, Sendable, Equatable {
    var id: String
    var kind: String
    var label: String
    var item: String?
    var title: String
    var progress: Double
    var status: String
    var finishedAt: String?
    var result: String?
    var newItems: Int?
    var source: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, label, item, title, progress, status, finishedAt, result, newItems, source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        kind = c.value(.kind, "")
        title = c.value(.title, "Oppgave")
        label = c.value(.label, "")
        item = c.optional(.item)
        progress = c.value(.progress, 0)
        status = c.value(.status, "")
        finishedAt = c.optional(.finishedAt)
        result = c.optional(.result)
        newItems = c.optional(.newItems)
        source = c.optional(.source)
    }

    /// Raden som vises med en gang «Skann» trykkes, til serveren har sin egen.
    init(localScan label: String) {
        id = "lokal:skann:\(UUID().uuidString)"
        kind = "scan"
        self.label = label
        item = nil
        title = label
        progress = 0
        status = "running"
        finishedAt = nil
        result = nil
        newItems = nil
        source = "manual"
    }

    var isRunning: Bool { status == "running" }
    var isWaiting: Bool { status == "queued" || status == "pending" }
    var isScan: Bool { kind == "scan" }
    var isFinishedScan: Bool { isScan && (status == "done" || status == "failed") && result?.isEmpty == false }
    var isFailed: Bool { status == "failed" }
    /// «Skanner Serier» (eller Jellyfins navn når serveren ikke har en norsk tekst).
    var displayLabel: String { label.isEmpty ? title : label }
    /// 0 betyr ukjent fremdrift (ringen går rundt).
    var knownProgress: Double? { progress > 0 && progress < 1 ? progress : nil }

    var finishedDate: Date? {
        guard let finishedAt else { return nil }
        return ActivityTask.iso.date(from: finishedAt) ?? ActivityTask.isoPlain.date(from: finishedAt)
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()
}

/// GET /api/libraries/changes. `version` sammenlignes bare for likhet.
struct LibraryChangesInfo: Decodable, Sendable {
    var version: Double
    var summary: String?
}

/// Svar fra POST /api/libraries/:id/scan og /api/libraries/scan.
struct ScanStartResponse: Decodable, Sendable {
    var taskId: String?
    var taskIds: [String]?
    var label: String?
}

extension APIClient {
    func activityTasks() async throws -> [ActivityTask] {
        let list: LenientList<ActivityTask> = try await get("/api/tasks")
        return list.values
    }

    func libraryChanges() async throws -> LibraryChangesInfo {
        try await get("/api/libraries/changes")
    }

    func startLibraryScan(_ id: String) async throws -> ScanStartResponse? {
        let data = try await self.data("POST", "/api/libraries/\(APIClient.pathComponent(id))/scan")
        return try? JSONDecoder().decode(ScanStartResponse.self, from: data)
    }

    func startScanAll() async throws -> ScanStartResponse? {
        let data = try await self.data("POST", "/api/libraries/scan")
        return try? JSONDecoder().decode(ScanStartResponse.self, from: data)
    }
}

/// Kort melding øverst (som `useToast` på web): «Skanner Serier …», «Serier: 3 nye (…)», «Ingen nye filer».
struct ActivityToast: Identifiable, Equatable {
    enum Tone { case info, success, error }
    let id = UUID()
    let text: String
    let tone: Tone
}

/// En rad vi viser selv fra «Skann» trykkes.
struct LocalScan {
    var task: ActivityTask
    var created: Date
}

/// Delt tilstand for ringen, panelet og meldingene. Én løkke (ActivityWatcher i RootView) henter dataene.
@MainActor
@Observable
final class ActivityCenter {
    static let shared = ActivityCenter()

    /// Siste svar fra /api/tasks (nil = ikke hentet ennå).
    private(set) var serverTasks: [ActivityTask]?
    /// Rader vi viser selv fra «Skann» trykkes til serveren har sin egen.
    private(set) var localScans: [LocalScan] = []
    private(set) var toast: ActivityToast?

    /// Ferdige skanninger vi allerede har sett (nil = første svar, da vises ikke gamle resultater).
    private var seen: Set<String>?
    private var changesVersion: Double?
    private var openPanels = 0
    private var poked = false

    /// Ferdige skanninger vises så lenge i panelet.
    private static let recentScan: TimeInterval = 10 * 60
    /// En lokal rad forsvinner etter så lang tid om serveren aldri viser sin.
    private static let localScanLifetime: TimeInterval = 20

    private init() {}

    // MARK: Det visningene leser

    var hasLoaded: Bool { serverTasks != nil }

    /// Kjører eller venter (serverens rader og de lokale), maks 8.
    var activeTasks: [ActivityTask] {
        let server = serverTasks ?? []
        let running = server.filter(\.isRunning)
        let waiting = server.filter(\.isWaiting)
        return Array((localScans.map(\.task) + running + waiting).prefix(8))
    }

    /// Ferdige skanninger de siste ti minuttene (maks 2): «Serier: 3 nye (…)» / «Ingen nye filer».
    var recentResults: [ActivityTask] {
        let now = Date()
        return Array((serverTasks ?? []).filter { task in
            guard task.isFinishedScan, let date = task.finishedDate else { return false }
            return now.timeIntervalSince(date) < Self.recentScan
        }.prefix(2))
    }

    var runningCount: Int { activeTasks.filter(\.isRunning).count }

    /// Ringen rundt ikonet: snittet av oppgavene med kjent fremdrift, nil når ingen har det (ringen går rundt).
    var ringProgress: Double? {
        let known = activeTasks.filter(\.isRunning).compactMap(\.knownProgress)
        guard !known.isEmpty else { return nil }
        return known.reduce(0, +) / Double(known.count)
    }

    // MARK: Panelet

    func panelOpened() {
        openPanels += 1
        poke()
    }

    func panelClosed() {
        openPanels = max(0, openPanels - 1)
    }

    /// Hent /api/tasks med en gang (neste runde i løkken, innen ett sekund).
    func poke() { poked = true }

    // MARK: Skanning

    /// «Skann bibliotekfiler» (Filmer/Serier): alle bibliotekene av den typen på serveren.
    func scan(_ kind: LibraryKind, model: AppModel) async {
        let local = addLocalScan("Skanner \(kind.title)")
        do {
            let libraries = try await model.api.libraries().filter { $0.type == kind.rawValue }
            guard !libraries.isEmpty else {
                removeLocalScan(local)
                show("Fant ikke noe bibliotek for \(kind.title.lowercased()).", tone: .error)
                return
            }
            var label: String?
            for library in libraries {
                let response = try await model.api.startLibraryScan(library.id)
                label = libraries.count == 1 ? (response?.label ?? "Skanner \(library.name)") : nil
            }
            show("\(label ?? "Skanner \(kind.title)") …", tone: .info)
            poke()
        } catch {
            removeLocalScan(local)
            show(error.localizedDescription, tone: .error)
        }
    }

    /// «Skann alle biblioteker» i panelet.
    func scanAll(model: AppModel) async {
        let local = addLocalScan("Skanner bibliotekene")
        do {
            _ = try await model.api.startScanAll()
            show("Skanner alle biblioteker …", tone: .info)
            poke()
        } catch {
            removeLocalScan(local)
            show(error.localizedDescription, tone: .error)
        }
    }

    private func addLocalScan(_ label: String) -> String {
        let task = ActivityTask(localScan: label)
        withAnimation(.spring(duration: 0.3)) { localScans.append(LocalScan(task: task, created: Date())) }
        return task.id
    }

    private func removeLocalScan(_ id: String) {
        localScans.removeAll { $0.task.id == id }
    }

    // MARK: Meldinger

    func show(_ text: String, tone: ActivityToast.Tone) {
        let toast = ActivityToast(text: text, tone: tone)
        withAnimation(.spring(duration: 0.35)) { self.toast = toast }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(tone == .error ? 6 : 4.5))
            if self.toast?.id == toast.id { self.dismissToast() }
        }
    }

    func dismissToast() {
        withAnimation(.easeOut(duration: 0.25)) { toast = nil }
    }

    // MARK: Løkken

    /// Kjører så lenge appen er i forgrunnen (ActivityWatcher). Administratorer på iPhone og iPad: /api/tasks hvert
    /// 3. sekund mens panelet er åpent eller noe kjører, ellers hvert 30. Alle: /api/libraries/changes hvert 30. sekund.
    func run(model: AppModel) async {
        serverTasks = nil
        localScans = []
        seen = nil
        changesVersion = nil
        guard !model.isDemo else { return }

        var nextTasks = Date.distantPast
        var nextChanges = Date.distantPast
        while !Task.isCancelled {
            if watchesTasks(model), poked || Date() >= nextTasks {
                poked = false
                await pollTasks(model)
                nextTasks = Date().addingTimeInterval(isBusy ? 3 : 30)
            }
            if Date() >= nextChanges {
                await pollChanges(model)
                nextChanges = Date().addingTimeInterval(30)
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func watchesTasks(_ model: AppModel) -> Bool {
        #if os(iOS)
        model.isAdmin
        #else
        false
        #endif
    }

    private var isBusy: Bool {
        openPanels > 0 || !localScans.isEmpty || activeTasks.contains { $0.isRunning || $0.isWaiting }
    }

    private func pollTasks(_ model: AppModel) async {
        guard let list = try? await model.api.activityTasks() else {
            if serverTasks == nil { serverTasks = [] }
            return
        }
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            serverTasks = list
            // Serverens egen skanneradrad har tatt over (eller den er allerede ferdig)
            let now = Date()
            let serverScan = list.contains { $0.isScan && ($0.isRunning || $0.isWaiting) }
            localScans.removeAll { serverScan || now.timeIntervalSince($0.created) > Self.localScanLifetime }
        }

        let finished = list.filter(\.isFinishedScan)
        guard var known = seen else {
            seen = Set(finished.map(\.id))
            return
        }
        var foundNew = false
        for task in finished where !known.contains(task.id) {
            known.insert(task.id)
            let added = (task.newItems ?? 0) > 0
            show(task.result ?? "Skanning ferdig", tone: task.isFailed ? .error : added ? .success : .info)
            if added { foundNew = true }
            // Ferdig: den lokale raden trengs ikke lenger
            localScans.removeAll()
        }
        seen = known
        if foundNew {
            // Hjem og biblioteket lastes på nytt med en gang; endringstelleren blir nytt utgangspunkt
            model.libraryVersion += 1
            if let changes = try? await model.api.libraryChanges() { changesVersion = changes.version }
        }
    }

    private func pollChanges(_ model: AppModel) async {
        guard let changes = try? await model.api.libraryChanges(), !Task.isCancelled else { return }
        defer { changesVersion = changes.version }
        // Første svar er bare utgangspunktet
        if let previous = changesVersion, previous != changes.version {
            model.libraryVersion += 1
        }
    }
}

/// Starter løkken når appen er klar og i forgrunnen, og viser meldingene øverst på iPhone og iPad.
struct ActivityWatcher: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    private struct Key: Hashable {
        var active: Bool
        var admin: Bool
        var demo: Bool
        var server: String?
        var user: String?
    }

    private var key: Key {
        Key(active: scenePhase != .background, admin: model.isAdmin, demo: model.isDemo,
            server: model.serverURL?.absoluteString, user: model.user?.id)
    }

    func body(content: Content) -> some View {
        content
            .task(id: key) {
                guard key.active else { return }
                await ActivityCenter.shared.run(model: model)
            }
            #if os(iOS)
            .overlay(alignment: .top) { ActivityToastView() }
            #endif
    }
}
#endif
