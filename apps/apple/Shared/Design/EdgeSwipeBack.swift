#if os(iOS)
import SwiftUI
import UIKit

/// iPad: et sveip fra venstre kant på en side lenger inn i stakken (detaljsiden) går tilbake, i stedet for at
/// sidepanelet til TabView (.sidebarAdaptable) glir frem (eierens ønske 1.12.2026).
///
/// Sidepanelets kantsveip vinner ellers over tilbake-sveipet. Vi legger et eget kantsveip på vinduet mens siden
/// vises, og ber alle andre gester vente på at vårt feiler. Et sveip som ikke starter ved kanten feiler med en gang,
/// så rulling og knapper merker ingenting.
extension View {
    func skjoldEdgeSwipeBack(enabled: Bool = true) -> some View {
        modifier(EdgeSwipeBackModifier(enabled: enabled))
    }
}

private struct EdgeSwipeBackModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .background {
                EdgeSwipeInstaller(active: enabled && visible) { dismiss() }
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
            .onAppear { visible = true }
            .onDisappear { visible = false }
    }
}

private struct EdgeSwipeInstaller: UIViewRepresentable {
    let active: Bool
    let onBack: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.onBack = onBack
        context.coordinator.active = active
        view.refresh()
    }

    static func dismantleUIView(_ view: HostView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            refresh()
        }
        func refresh() {
            guard let coordinator else { return }
            if coordinator.active, let window { coordinator.attach(to: window) } else { coordinator.detach() }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onBack: () -> Void = {}
        var active = false
        private var pan: UIScreenEdgePanGestureRecognizer?

        func attach(to window: UIWindow) {
            if let pan, pan.view === window { return }
            detach()
            let g = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
            g.edges = .left
            g.delegate = self
            g.name = "skjold.edgeSwipeBack"
            window.addGestureRecognizer(g)
            pan = g
        }

        func detach() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            pan = nil
        }

        @objc private func handle(_ g: UIScreenEdgePanGestureRecognizer) {
            guard g.state == .ended, let view = g.view else { return }
            let dx = g.translation(in: view).x
            let vx = g.velocity(in: view).x
            // Langt nok eller raskt nok mot høyre: tilbake. Et kort, nølende drag gjør ingenting.
            if dx > 70 || (dx > 24 && vx > 450) { onBack() }
        }

        // Sidepanelet og andre gester venter på at kantsveipet vårt feiler (det feiler straks utenfor kanten)
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }
    }
}
#endif
