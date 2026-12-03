#if os(iOS)
import SwiftUI
import UIKit

// Sveip tilbake fra venstre kant skal alltid virke på iPad og iPhone, unntatt i spilleren (eierens ønske 3.12.2026).
//
// Systemets tilbake-sveip (`interactivePopGestureRecognizer`) slås av av UIKit når en side skjuler tilbakeknappen
// (`.navigationBarBackButtonHidden`, f.eks. detaljsiden og personsiden med den runde ‹) eller hele navigasjonslinjen
// (`.toolbar(.hidden, for: .navigationBar)`, f.eks. detaljsiden på iPhone og biblioteksiden åpnet fra en sjanger).
// Rader som ruller sidelengs helt ut til kanten tar også sveipet før det.
//
// `skjoldSwipeBack()` legger en usynlig UIKit-kontroller i siden. Den finner stakken siden ligger i
// (UINavigationController) og gir tilbake-sveipet en egen delegat: sveipet starter når stakken har mer enn én side og
// ingen overgang pågår, og rullefelt og andre drag venter til det har feilet (det feiler med en gang når fingeren ikke
// starter ved kanten, så rulling merker ingenting).
//
// Sveipet hører til stakken, ikke vinduet (slik den gamle løsningen gjorde): spilleren vises modalt over alt og
// merker ingenting, og sider i faner som ikke vises kan ikke lukkes ved et uhell.
extension View {
    /// Brukes på alle sider som legges på en stakk (RouteDestination i MainView.swift).
    func skjoldSwipeBack() -> some View {
        background {
            SwipeBackEnabler()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.install()
    }

    final class Controller: UIViewController {
        override func loadView() {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            install()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            install()
        }

        // UIKit kan slå sveipet av igjen når navigasjonslinjen endres; det settes på hver gang siden vises.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        func install() {
            SwipeBackDelegate.shared.install(on: navigationController)
        }
    }
}

/// Delegaten til tilbake-sveipet i alle stakkene som har en side med `skjoldSwipeBack()`.
@MainActor
final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()

    func install(on navigation: UINavigationController?) {
        guard let navigation, let pop = navigation.interactivePopGestureRecognizer else { return }
        if pop.delegate !== self { pop.delegate = self }
        if !pop.isEnabled { pop.isEnabled = true }
    }

    private func navigation(of gesture: UIGestureRecognizer) -> UINavigationController? {
        var responder: UIResponder? = gesture.view
        while let current = responder {
            if let navigation = current as? UINavigationController { return navigation }
            responder = current.next
        }
        return nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation = navigation(of: gestureRecognizer) else { return false }
        // Bare når det finnes en side å gå tilbake til, og ikke midt i en overgang (da kan stakken låse seg).
        return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
    }

    // Rullefelt (rader som går ut til kanten) og andre drag venter på at kantsveipet feiler.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other !== gestureRecognizer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}
#endif
