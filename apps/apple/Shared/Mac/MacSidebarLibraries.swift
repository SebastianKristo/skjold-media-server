#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Bibliotekene i sidepanelet på Mac, som på web (web/src/components/sidebarPrefs.ts, AppShell.tsx og LibraryMenu.tsx):
// hvilke som er festet og i hvilken rekkefølge, «Endre rekkefølge» og bekreftelsen før et bibliotek slettes.
// Valget lagres per bruker på serveren (preferences.sidebarHidden / sidebarOrder, docs/API.md «Sidepanelet»), så det
// følger brukeren mellom web og Mac. Eldre servere uten nøklene: valget lagres på Macen per bruker i stedet.

// MARK: - Festing og rekkefølge (sidebarPrefs.ts)

@MainActor
@Observable
final class MacSidebarPrefs {
    /// Bibliotek-id-er som er tatt ut av sidepanelet (vises under «Mer»).
    private(set) var hidden: [String] = []
    /// Rekkefølgen brukeren har valgt (id-er; de som mangler kommer sist, i serverens rekkefølge).
    private(set) var order: [String] = []
    /// Serveren har nøklene; ellers lagres valget på Macen.
    @ObservationIgnored private var serverSide = false
    @ObservationIgnored private var userId: String?
    @ObservationIgnored private weak var model: AppModel?

    /// Leser valget fra `GET /api/me` (og den lokale reserven). Kalles når brukeren byttes og når bibliotekene endres.
    func load(_ model: AppModel) async {
        self.model = model
        guard let user = model.user else {
            userId = nil
            serverSide = false
            hidden = []
            order = []
            return
        }
        let id = user.id
        if userId != id {
            userId = id
            serverSide = false
            applyLocal(id)
        }
        let api = model.api
        guard let me = try? await api.get("/api/me", as: MacSidebarMe.self) else { return }
        guard userId == id, model.user?.id == id else { return }
        if let serverHidden = me.sidebarHidden {
            serverSide = true
            hidden = serverHidden
            order = me.sidebarOrder ?? []
        } else {
            serverSide = false
            applyLocal(id)
        }
    }

    /// Bibliotekene sortert etter brukerens rekkefølge (`orderLibraries` på web).
    func sorted(_ libraries: [Library]) -> [Library] {
        var position: [String: Int] = [:]
        for (index, id) in order.enumerated() where position[id] == nil { position[id] = index }
        let count = order.count
        return libraries.enumerated()
            .sorted { (position[$0.element.id] ?? count + $0.offset) < (position[$1.element.id] ?? count + $1.offset) }
            .map(\.element)
    }

    func pinned(_ libraries: [Library]) -> [Library] {
        sorted(libraries).filter { !hidden.contains($0.id) }
    }

    func unpinned(_ libraries: [Library]) -> [Library] {
        sorted(libraries).filter { hidden.contains($0.id) }
    }

    func isPinned(_ id: String) -> Bool { !hidden.contains(id) }

    func setPinned(_ id: String, _ on: Bool) {
        let rest = hidden.filter { $0 != id }
        save(hidden: on ? rest : rest + [id], order: order)
    }

    /// Ny rekkefølge for de festede; de som er tatt ut beholder plassen sin bak.
    func setOrder(_ ids: [String], libraries: [Library]) {
        save(hidden: hidden, order: ids + sorted(libraries).map(\.id).filter { !ids.contains($0) })
    }

    private func save(hidden: [String], order: [String]) {
        self.hidden = hidden
        self.order = order
        guard let model, let id = userId else { return }
        if serverSide {
            let api = model.api
            Task { try? await api.macPatchSidebar(hidden: hidden, order: order) }
        } else {
            let value = MacSidebarLocal(hidden: hidden, order: order)
            if let data = try? JSONEncoder().encode(value) {
                UserDefaults.standard.set(data, forKey: Self.localKey(id))
            }
        }
    }

    private func applyLocal(_ id: String) {
        guard let data = UserDefaults.standard.data(forKey: Self.localKey(id)),
              let value = try? JSONDecoder().decode(MacSidebarLocal.self, from: data) else {
            hidden = []
            order = []
            return
        }
        hidden = value.hidden
        order = value.order
    }

    /// Samme nøkkel som nettleserlagringen på web (`skjold.sidebar.<bruker>`).
    private static func localKey(_ userId: String) -> String { "skjold.sidebar.\(userId)" }
}

/// Den lokale reserven (eldre servere).
private struct MacSidebarLocal: Codable {
    var hidden: [String]
    var order: [String]
}

/// Feltene i `GET /api/me` som sidepanelet trenger.
private struct MacSidebarMe: Decodable {
    var sidebarHidden: [String]?
    var sidebarOrder: [String]?

    enum CodingKeys: String, CodingKey { case preferences }
    enum PrefKeys: String, CodingKey { case sidebarHidden, sidebarOrder }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let prefs = try? c.nestedContainer(keyedBy: PrefKeys.self, forKey: .preferences) else { return }
        sidebarHidden = prefs.optional(.sidebarHidden)
        sidebarOrder = prefs.optional(.sidebarOrder)
    }
}

private struct MacSidebarPatch: Encodable {
    var sidebarHidden: [String]
    var sidebarOrder: [String]
}

private struct MacScanResult: Decodable {
    var label: String?
}

// MARK: - Endepunktene (web/src/api/endpoints.ts og admin.ts)

extension APIClient {
    /// `PATCH /api/me/preferences` med bare sidepanel-nøklene (som `updatePreferences` på web).
    func macPatchSidebar(hidden: [String], order: [String]) async throws {
        try await perform("PATCH", "/api/me/preferences", body: MacSidebarPatch(sidebarHidden: hidden, sidebarOrder: order))
    }

    /// «Skann bibliotekfiler»: `POST /api/libraries/:id/scan`. Svarer med etiketten til oppgaven («Skanner Serier»).
    func macScanLibraryLabel(_ id: String) async throws -> String? {
        let data = try await self.data("POST", "/api/libraries/\(APIClient.pathComponent(id))/scan",
                                       query: [URLQueryItem(name: "full", value: "false")])
        return (try? JSONDecoder().decode(MacScanResult.self, from: data))?.label
    }

    /// «Oppdater all metadata»: `POST /api/admin/libraries/:id/refresh-metadata`.
    func macRefreshLibraryMetadata(_ id: String) async throws {
        try await perform("POST", "/api/admin/libraries/\(APIClient.pathComponent(id))/refresh-metadata")
    }

    /// «Analyser»: `POST /api/admin/libraries/:id/analyze`.
    func macAnalyzeLibrary(_ id: String) async throws {
        try await perform("POST", "/api/admin/libraries/\(APIClient.pathComponent(id))/analyze")
    }

    /// «Tøm papirkurven»: `POST /api/admin/trash/empty?libraryId=`.
    func macEmptyTrash(libraryId: String) async throws {
        try await perform("POST", "/api/admin/trash/empty", query: [URLQueryItem(name: "libraryId", value: libraryId)])
    }

    /// «Slett bibliotek …»: `DELETE /api/libraries/:id` (filene på disken røres ikke).
    func macDeleteLibrary(_ id: String) async throws {
        try await perform("DELETE", "/api/libraries/\(APIClient.pathComponent(id))")
    }
}

// MARK: - En bibliotekrad i sidepanelet (LibraryLink)

/// `.sidebar__row`: raden med «⋮» til høyre. Knappen vises når pekeren er på raden og hele tiden mens menyen er åpen,
/// men aldri i ikonskinnen.
struct MacSidebarLibraryRow: View {
    @Environment(MacRouter.self) private var router
    let library: Library
    var rail: Bool
    var active: Bool
    var isSub = false
    /// «Endre rekkefølge» (bare for de festede, som `onReorder` på web).
    var onReorder: (() -> Void)?
    @State private var hovering = false
    @State private var menuOpen = false

    var body: some View {
        let ref = MacLibraryRef(library)
        MacSidebarRow(title: ref.name, systemImage: ref.kind == .shows ? "tv" : "film", rail: rail, active: active,
                      isSub: isSub, menuSpace: !rail) {
            router.go(.library(ref, tab: .recommended, filters: .none))
        }
        .overlay(alignment: .trailing) {
            if !rail {
                MacLibraryMenu(library: ref, onReorder: onReorder, style: .sidebar, onOpenChange: { menuOpen = $0 })
                    // 16 pt fra høyre kant av raden (12 under «Mer»), midt i høyden
                    .padding(.trailing, isSub ? 12 : 16)
                    .opacity(hovering || menuOpen ? 1 : 0)
                    .allowsHitTesting(hovering || menuOpen)
                    .animation(.easeOut(duration: 0.12), value: hovering || menuOpen)
            }
        }
        .onHover { hovering = $0 }
        .onChange(of: rail) { _, isRail in
            if isRail { menuOpen = false }
        }
    }
}

// MARK: - «Endre rekkefølge» (ReorderLibraries)

/// Håndtak til å dra, pil opp og ned, «Avbryt» (også Esc) forkaster og «Ferdig» lagrer.
struct MacReorderLibraries: View {
    let libraries: [Library]
    let onDone: ([String]) -> Void
    let onCancel: () -> Void
    @State private var ids: [String]
    @State private var dragging: String?
    @State private var hovered: String?

    init(libraries: [Library], onDone: @escaping ([String]) -> Void, onCancel: @escaping () -> Void) {
        self.libraries = libraries
        self.onDone = onDone
        self.onCancel = onCancel
        _ids = State(initialValue: libraries.map(\.id))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    if let library = libraries.first(where: { $0.id == id }) {
                        row(library, index: index)
                    }
                }
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button("Avbryt", action: onCancel)
                    .buttonStyle(WebButtonStyle(kind: .ghost, height: 32))
                    .keyboardShortcut(.cancelAction)
                Button("Ferdig") { onDone(ids) }
                    .buttonStyle(WebButtonStyle(kind: .primary, height: 32))
            }
            .padding(.top, 6)
            .padding(.horizontal, 2)
            .padding(.bottom, 2)
        }
        .padding(6)
        .background(shape.fill(WebUI.surface2))
        .overlay(shape.strokeBorder(WebUI.line, lineWidth: 1))
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Endre rekkefølge på bibliotekene")
    }

    private func row(_ library: Library, index: Int) -> some View {
        let id = library.id
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WebUI.text3)
                .frame(width: 18)
            Image(systemName: library.type == "shows" ? "tv" : "film")
                .font(.system(size: 16))
                .frame(width: 20)
            Text(library.name)
                .font(.web(WebUI.fsBody))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            MacReorderArrow(systemImage: "chevron.up", label: "Flytt \(library.name) opp", disabled: index == 0) {
                move(index, index - 1)
            }
            MacReorderArrow(systemImage: "chevron.down", label: "Flytt \(library.name) ned", disabled: index == ids.count - 1) {
                move(index, index + 1)
            }
        }
        .foregroundStyle(WebUI.text)
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(hovered == id ? WebUI.fill : .clear))
        .opacity(dragging == id ? 0.5 : 1)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .onDrag {
            dragging = id
            return NSItemProvider(object: id as NSString)
        }
        .onDrop(of: [UTType.text], delegate: MacReorderDropDelegate(target: id, ids: $ids, dragging: $dragging))
    }

    private func move(_ from: Int, _ to: Int) {
        dragging = nil
        guard to >= 0, to < ids.count, from != to else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            let id = ids.remove(at: from)
            ids.insert(id, at: to)
        }
    }
}

/// Mens et bibliotek dras: det flyttes dit pekeren er (som `onDragOver` på web).
private struct MacReorderDropDelegate: DropDelegate {
    let target: String
    @Binding var ids: [String]
    @Binding var dragging: String?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = ids.firstIndex(of: dragging), let to = ids.firstIndex(of: target) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            let id = ids.remove(at: from)
            ids.insert(id, at: to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// `.sidebar__reorder-btn`: rund 28 pt, `--text-2`, `--surface-3` ved hover, 30 % når den ikke kan brukes.
private struct MacReorderArrow: View {
    let systemImage: String
    let label: String
    let disabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovering && !disabled ? WebUI.text : WebUI.text2)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hovering && !disabled ? WebUI.surface3 : .clear))
                .contentShape(Circle())
        }
        .skjoldPlainButton()
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - «Slett bibliotek …»

/// Bekreftelsen før et bibliotek slettes, som webdialog (`window.confirm` på web).
struct MacDeleteLibraryDialog: View {
    let name: String
    let onCancel: () -> Void
    let onDelete: () -> Void

    var body: some View {
        MacDialogShell(title: "Slette biblioteket?", systemImage: "trash", width: 440, onClose: onCancel) {
            Text("Slette biblioteket «\(name)»? Filene på disken røres ikke.")
                .font(.web(WebUI.fsBody))
                .foregroundStyle(WebUI.text2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .macDialogBody()
        } footer: {
            Button("Avbryt", action: onCancel)
                .buttonStyle(.webGhost)
            Button("Slett bibliotek", action: onDelete)
                .buttonStyle(WebButtonStyle(kind: .danger))
        }
    }
}
#endif
