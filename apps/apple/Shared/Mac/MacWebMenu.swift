#if os(macOS)
import AppKit
import SwiftUI

// Menyene i Mac-appen er webmenyene (`Menu.tsx`, `.menu__popover` i components.css), ikke systemets NSMenu
// (eierens beslutning 9.12.2026: Mac følger web, uten Liquid Glass). Systemmenyen fikk Apple-utseende, uten ikoner,
// med grå seksjonsoverskrift og egen undermenypil; dette er webens flate med samme mål:
//
// - flaten: `--surface-pop`, 1 px `--line-strong`, radius `--r-lg` (16), 6 pt innvendig, minst 240 pt bred, skygge
// - radene: 38 høye, 8 × 12 innvendig, radius `--r-sm` (8), ikon 18 bredt og 12 mellom, `--fill-hover` ved hover
// - seksjoner: strek over og liten mono-etikett med store bokstaver (`.menu__section`); skillestrek (`.menu__sep`)
// - avkrysset valg i aksentfarge med ✓ til høyre (`.is-checked`), farlige valg i rødt, undermeny med › til høyre
//
// Menyen vises i et eget vindu (uten pil) rett under knappen, eller ved pekeren ved høyreklikk. Klikk utenfor eller
// Esc lukker den. Valget kjøres etter at menyen er lukket, så ark og dialoger åpnes rent.

// MARK: - Innhold

/// Et valg i menyen (`.menu__item`).
struct MacMenuItem {
    let title: String
    var systemImage: String?
    var hint: String?
    var checked = false
    var danger = false
    var disabled = false
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, hint: String? = nil, checked: Bool = false,
         danger: Bool = false, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.hint = hint
        self.checked = checked
        self.danger = danger
        self.disabled = disabled
        self.action = action
    }
}

/// Skillestrek (`.menu__sep`).
struct MacMenuDivider {}

/// Gruppeoverskrift med strek over (`.menu__section`), f.eks. «Administrer». Valgene etter den hører til gruppen.
struct MacMenuSection {
    let title: String
    init(_ title: String) { self.title = title }
}

/// Overskrift øverst i menyen (`.menu__heading`), f.eks. navnet i kontomenyen.
struct MacMenuHeading {
    let title: String
    init(_ title: String) { self.title = title }
}

/// Et valg som åpner en undermeny til høyre (`.menu__popover--sub`).
struct MacSubmenu {
    let title: String
    let systemImage: String?
    let children: [MacMenuNode]

    init(_ title: String, systemImage: String? = nil, @MacMenuBuilder _ content: () -> [MacMenuNode]) {
        self.title = title
        self.systemImage = systemImage
        self.children = content()
    }
}

indirect enum MacMenuNode {
    case item(MacMenuItem)
    case separator
    case section(String)
    case heading(String)
    case submenu(String, String?, [MacMenuNode])
}

@resultBuilder
enum MacMenuBuilder {
    static func buildExpression(_ e: MacMenuItem) -> [MacMenuNode] { [.item(e)] }
    static func buildExpression(_ e: MacMenuDivider) -> [MacMenuNode] { [.separator] }
    static func buildExpression(_ e: MacMenuSection) -> [MacMenuNode] { [.section(e.title)] }
    static func buildExpression(_ e: MacMenuHeading) -> [MacMenuNode] { [.heading(e.title)] }
    static func buildExpression(_ e: MacSubmenu) -> [MacMenuNode] { [.submenu(e.title, e.systemImage, e.children)] }
    static func buildExpression(_ e: [MacMenuNode]) -> [MacMenuNode] { e }
    static func buildBlock(_ parts: [MacMenuNode]...) -> [MacMenuNode] { parts.flatMap { $0 } }
    static func buildOptional(_ part: [MacMenuNode]?) -> [MacMenuNode] { part ?? [] }
    static func buildEither(first part: [MacMenuNode]) -> [MacMenuNode] { part }
    static func buildEither(second part: [MacMenuNode]) -> [MacMenuNode] { part }
    static func buildArray(_ parts: [[MacMenuNode]]) -> [MacMenuNode] { parts.flatMap { $0 } }
    static func buildLimitedAvailability(_ part: [MacMenuNode]) -> [MacMenuNode] { part }
}

extension MacMenuNode {
    /// Rydder bort skillestreker først, sist, to på rad og rett før en gruppeoverskrift (den har sin egen strek),
    /// og tomme grupper og undermenyer.
    static func tidy(_ nodes: [MacMenuNode]) -> [MacMenuNode] {
        var out: [MacMenuNode] = []
        for node in nodes {
            switch node {
            case .separator:
                if let last = out.last, !last.isRule { out.append(node) }
            case .section:
                if let last = out.last, case .separator = last { out.removeLast() }
                out.append(node)
            case .submenu(let title, let symbol, let children):
                let kids = tidy(children)
                if !kids.isEmpty { out.append(.submenu(title, symbol, kids)) }
            default:
                out.append(node)
            }
        }
        while let last = out.last, last.isRule { out.removeLast() }
        return out
    }

    fileprivate var isRule: Bool {
        switch self {
        case .separator, .section, .heading: true
        default: false
        }
    }
}

// MARK: - Knappen

/// En knapp som åpner en webmeny under seg. Erstatter `Menu { … } label: { … }` overalt i Mac-appen.
enum MacMenuAlignment { case leading, trailing }

struct MacWebMenu<Label: View>: View {
    var alignment: MacMenuAlignment = .leading
    /// Meldes når menyen åpnes og lukkes (knappen kan lyse mens menyen er åpen, som `aria-expanded` på web).
    var onOpenChange: ((Bool) -> Void)?
    let content: () -> [MacMenuNode]
    let label: Label
    @State private var anchor = MacMenuAnchorBox()
    @State private var owner = UUID()

    init(alignment: MacMenuAlignment = .leading, onOpenChange: ((Bool) -> Void)? = nil,
         @MacMenuBuilder content: @escaping () -> [MacMenuNode], @ViewBuilder label: () -> Label) {
        self.alignment = alignment
        self.onOpenChange = onOpenChange
        self.content = content
        self.label = label()
    }

    var body: some View {
        Button {
            MacMenuPresenter.shared.toggle(owner: owner, nodes: content(), anchor: anchor.view,
                                           alignment: alignment, onOpenChange: onOpenChange)
        } label: {
            label
        }
        .skjoldPlainButton()
        .background(MacMenuAnchorView(box: anchor))
        .onDisappear { MacMenuPresenter.shared.close(owner: owner) }
    }
}

extension View {
    /// Høyreklikk (eller ctrl-klikk) åpner webmenyen ved pekeren. Erstatter `.contextMenu { … }` i Mac-appen.
    func macWebContextMenu(@MacMenuBuilder _ content: @escaping () -> [MacMenuNode]) -> some View {
        overlay(MacRightClickCatcher(content: content))
    }
}

// MARK: - Visning

private struct MacMenuPanelView: View {
    let nodes: [MacMenuNode]
    let level: Int
    let minWidth: CGFloat

    var body: some View {
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                switch node {
                case .item(let item):
                    MacMenuRowView(item: item, submenu: nil, level: level)
                case .submenu(let title, let symbol, let children):
                    MacMenuRowView(item: MacMenuItem(title, systemImage: symbol) {}, submenu: children, level: level)
                case .separator:
                    Rectangle().fill(WebUI.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 6)
                case .section(let title):
                    MacMenuLabel(title: title, first: index == 0)
                case .heading(let title):
                    MacMenuLabel(title: title, first: true)
                }
            }
        }
        .padding(6)
        .frame(minWidth: minWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)

        Group {
            if nodes.count > 14 {
                // Lange lister (aldersgrenser, undertekster) ruller, høyst 480 høye (`.menu__popover--portal`)
                ScrollView(.vertical) { rows }
                    .scrollIndicators(.automatic)
                    .frame(height: min(480, CGFloat(nodes.count) * 38 + 12))
            } else {
                rows
            }
        }
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surfacePop))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.lineStrong, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
        .padding(MacMenuPanelWindow.margin)
        .environment(\.colorScheme, .dark)
    }
}

/// `.menu__section` / `.menu__heading`: liten mono-etikett med store bokstaver, strek over (unntatt øverst).
private struct MacMenuLabel: View {
    let title: String
    let first: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first {
                Rectangle().fill(WebUI.line).frame(height: 1)
            }
            Text(title.uppercased())
                .font(.webMono(WebUI.fsLabel))
                .tracking(1.5)
                .foregroundStyle(WebUI.text3)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.top, first ? 6 : 10)
                .padding(.bottom, 4)
        }
        .padding(.horizontal, 8)
        .padding(.top, first ? 0 : 6)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct MacMenuRowView: View {
    let item: MacMenuItem
    let submenu: [MacMenuNode]?
    let level: Int
    @State private var hovering = false
    @State private var anchor = MacMenuAnchorBox()
    private var presenter: MacMenuPresenter { .shared }

    var body: some View {
        let open = submenu != nil && presenter.isSubmenuOpen(from: anchor.view)
        Button {
            if let submenu {
                presenter.openSubmenu(submenu, from: anchor.view)
            } else {
                presenter.choose(item.action)
            }
        } label: {
            HStack(spacing: 12) {
                if let symbol = item.systemImage {
                    Image(systemName: symbol)
                        .font(.system(size: 15))
                        .frame(width: 18)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.web(WebUI.fsControl))
                        .lineLimit(1)
                    if let hint = item.hint, !hint.isEmpty {
                        Text(hint)
                            .font(.web(WebUI.fsSmall))
                            .foregroundStyle(WebUI.text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 16)
                if item.checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WebUI.accent)
                }
                if submenu != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WebUI.text3)
                }
            }
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 38)
            .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous)
                .fill((hovering && !item.disabled) || open ? WebUI.fillHover : .clear))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .disabled(item.disabled)
        .background(MacMenuAnchorView(box: anchor))
        // Systemets hover virker bare i vinduet med fokus; menyvinduet får aldri fokus, så sporingen er vår egen
        .background(MacHoverTracker { inside in
            hovering = inside
            guard inside else { return }
            if let submenu {
                presenter.openSubmenu(submenu, from: anchor.view)
            } else if level == 0 {
                presenter.closeSubmenu()
            }
        })
        .accessibilityAddTraits(item.checked ? .isSelected : [])
    }

    private var color: Color {
        if item.disabled { return WebUI.text3 }
        if item.danger { return WebUI.danger }
        if item.checked { return WebUI.accent }
        return WebUI.text
    }
}

// MARK: - Vinduet

@MainActor
@Observable
final class MacMenuPresenter {
    static let shared = MacMenuPresenter()

    @ObservationIgnored private var root: MacMenuPanelWindow?
    @ObservationIgnored private var sub: MacMenuPanelWindow?
    @ObservationIgnored private weak var subSource: NSView?
    private(set) var subSourceID: ObjectIdentifier?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var onOpenChange: ((Bool) -> Void)?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var resignObserver: NSObjectProtocol?

    /// Åpner menyen under `anchor`, eller lukker den hvis det er denne knappens meny som er åpen.
    func toggle(owner: UUID, nodes: [MacMenuNode], anchor: NSView?, alignment: MacMenuAlignment,
                onOpenChange: ((Bool) -> Void)?) {
        if self.owner == owner, root != nil {
            close()
            return
        }
        guard let anchor, let window = anchor.window else { return }
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        present(owner: owner, nodes: nodes, parent: window, onOpenChange: onOpenChange) { size, screen in
            MacMenuPanelWindow.below(rect, size: size, alignment: alignment, screen: screen)
        }
    }

    /// Høyreklikk: menyen med øvre venstre hjørne ved pekeren.
    func openAtPointer(nodes: [MacMenuNode], in window: NSWindow?) {
        guard let window else { return }
        let point = NSEvent.mouseLocation
        present(owner: UUID(), nodes: nodes, parent: window, onOpenChange: nil) { size, screen in
            MacMenuPanelWindow.below(NSRect(origin: point, size: .zero), size: size, alignment: .leading, screen: screen, gap: 2)
        }
    }

    func close(owner: UUID) {
        if self.owner == owner { close() }
    }

    func close() {
        closeSubmenu()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        guard let root else { return }
        root.parent?.removeChildWindow(root)
        root.orderOut(nil)
        self.root = nil
        owner = nil
        let callback = onOpenChange
        onOpenChange = nil
        callback?(false)
    }

    /// Et valg: menyen lukkes først, så kjøres valget.
    func choose(_ action: @escaping () -> Void) {
        close()
        DispatchQueue.main.async(execute: action)
    }

    func isSubmenuOpen(from view: NSView?) -> Bool {
        guard let view else { return false }
        return subSourceID == ObjectIdentifier(view)
    }

    func openSubmenu(_ nodes: [MacMenuNode], from source: NSView?) {
        guard let source, let parent = root, let window = source.window else { return }
        if subSourceID == ObjectIdentifier(source), sub != nil { return }
        closeSubmenu()
        let row = window.convertToScreen(source.convert(source.bounds, to: nil))
        let panel = MacMenuPanelWindow(nodes: MacMenuNode.tidy(nodes), level: 1)
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameOrigin(MacMenuPanelWindow.beside(row, parent: parent.visualFrame, size: panel.frame.size, screen: screen))
        parent.parent?.addChildWindow(panel, ordered: .above)
        panel.show()
        sub = panel
        subSource = source
        subSourceID = ObjectIdentifier(source)
    }

    func closeSubmenu() {
        if let sub {
            sub.parent?.removeChildWindow(sub)
            sub.orderOut(nil)
        }
        sub = nil
        subSource = nil
        subSourceID = nil
    }

    private func present(owner: UUID, nodes: [MacMenuNode], parent: NSWindow, onOpenChange: ((Bool) -> Void)?,
                         place: (NSSize, NSRect) -> NSPoint) {
        close()
        let tidy = MacMenuNode.tidy(nodes)
        guard !tidy.isEmpty else { return }
        let panel = MacMenuPanelWindow(nodes: tidy, level: 0)
        let screen = parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameOrigin(place(panel.frame.size, screen))
        parent.addChildWindow(panel, ordered: .above)
        panel.show()
        root = panel
        self.owner = owner
        self.onOpenChange = onOpenChange
        onOpenChange?(true)
        installMonitors()
    }

    private func installMonitors() {
        // Klikk utenfor menyen lukker den og brukes ikke videre (som systemmenyen, så knappen ikke åpner den igjen)
        let click = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            MainActor.assumeIsolated { MacMenuPresenter.shared.handleClick(event) }
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { MacMenuPresenter.shared.handleKey(event) }
        }
        // Ruller siden under menyen, lukkes den (den står fast mens innholdet flytter seg)
        let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { MacMenuPresenter.shared.handleScroll(event) }
        }
        monitors = [click, keys, scroll].compactMap { $0 }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MacMenuPresenter.shared.close() }
        }
    }

    private func isOurs(_ event: NSEvent) -> Bool {
        guard let window = event.window else { return false }
        return window === root || window === sub
    }

    private func handleClick(_ event: NSEvent) -> NSEvent? {
        if isOurs(event) { return event }
        close()
        return nil
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 53 else { return event } // Esc
        if sub != nil { closeSubmenu() } else { close() }
        return nil
    }

    private func handleScroll(_ event: NSEvent) -> NSEvent? {
        if !isOurs(event) { close() }
        return event
    }
}

final class MacMenuPanelWindow: NSPanel {
    /// Plass rundt flaten til skyggen (vinduet er gjennomsiktig).
    static let margin: CGFloat = 18

    init(nodes: [MacMenuNode], level: Int) {
        let host = MacMenuHostingView(rootView: AnyView(
            MacMenuPanelView(nodes: nodes, level: level, minWidth: level == 0 ? 240 : 220)
        ))
        let size = host.fittingSize
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = host
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = true
        self.level = .popUpMenu
        collectionBehavior = [.transient, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Selve flaten (uten skyggekanten).
    var visualFrame: NSRect { frame.insetBy(dx: Self.margin, dy: Self.margin) }

    /// Vokser fram fra knappen (`m-pop-in` på web): rask inntoning.
    func show() {
        alphaValue = 0
        orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 1
        }
    }

    /// Under `anchor` (8 pt mellom), venstre- eller høyrestilt; over den hvis det ikke er plass under. Holdes på skjermen.
    static func below(_ anchor: NSRect, size: NSSize, alignment: MacMenuAlignment, screen: NSRect,
                      gap: CGFloat = 8) -> NSPoint {
        let m = margin
        var x = alignment == .leading ? anchor.minX - m : anchor.maxX + m - size.width
        var y = anchor.minY - gap + m - size.height
        if y + m < screen.minY { y = anchor.maxY + gap - m }
        x = min(max(x, screen.minX - m), screen.maxX + m - size.width)
        y = min(max(y, screen.minY - m), screen.maxY + m - size.height)
        return NSPoint(x: x, y: y)
    }

    /// Undermenyen: til høyre for menyen, første rad på høyde med raden den kom fra; til venstre hvis det er trangt.
    static func beside(_ row: NSRect, parent: NSRect, size: NSSize, screen: NSRect) -> NSPoint {
        let m = margin
        var x = parent.maxX + 4 - m
        if x + size.width - m > screen.maxX { x = parent.minX - 4 - size.width + m }
        var y = row.maxY + 6 + m - size.height
        y = min(max(y, screen.minY - m), screen.maxY + m - size.height)
        return NSPoint(x: x, y: y)
    }
}

/// Første klikk i menyvinduet treffer valget (vinduet har aldri fokus).
private final class MacMenuHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Hjelpere

/// Holder NSView-en til en knapp eller rad, så menyen vet hvor den skal stå.
final class MacMenuAnchorBox {
    weak var view: NSView?
}

struct MacMenuAnchorView: NSViewRepresentable {
    let box: MacMenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }

    private final class PassThroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Hover som virker også i vinduer uten fokus (`.activeAlways`).
private struct MacHoverTracker: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackerView {
        let view = TrackerView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: TrackerView, context: Context) {
        view.onChange = onChange
    }

    final class TrackerView: NSView {
        var onChange: ((Bool) -> Void)?
        private var area: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let new = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                     owner: self, userInfo: nil)
            addTrackingArea(new)
            area = new
        }

        override func mouseEntered(with event: NSEvent) { onChange?(true) }
        override func mouseExited(with event: NSEvent) { onChange?(false) }
    }
}

/// Fanger høyreklikk og ctrl-klikk over en visning; alle andre klikk går rett gjennom til SwiftUI.
private struct MacRightClickCatcher: NSViewRepresentable {
    let content: () -> [MacMenuNode]

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.content = content
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.content = content
    }

    final class CatcherView: NSView {
        var content: (() -> [MacMenuNode])?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let secondary = event.type == .rightMouseDown || event.type == .rightMouseUp
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { open() }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { open() } else { super.mouseDown(with: event) }
        }

        // Systemets kontekstmeny skal aldri vises her
        override func menu(for event: NSEvent) -> NSMenu? { nil }

        private func open() {
            guard let content else { return }
            MacMenuPresenter.shared.openAtPointer(nodes: content(), in: window)
        }
    }
}
#endif
