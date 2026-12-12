#if os(iOS)
import SwiftUI
import UIKit

// iPhone-detaljsiden er et kort rett under statuslinjen, med sin egen ✕/‹ og uten navigasjonslinje.
// Rullefeltet i kortet ligger aldri under en systemlinje, så det skal aldri få innfelling fra UIKit.
//
// Etter at en side lenger inn ble lukket (f.eks. «S1» → sesongen → tilbake), kunne UIKit veksle mellom å regne med
// den skjulte navigasjonslinjen og ikke. Da hoppet innholdet rundt 50 pt opp og ned flere ganger i sekundet, mens
// kortet og knappene sto stille (eierens opptak 12.12.2026). `skjoldLockScrollInsets()` slår av UIKit sin
// automatiske innfelling for akkurat dette rullefeltet, så bare SwiftUI bestemmer hvor innholdet står.
extension View {
    /// Legges på innholdet i rullefeltet (inne i `ScrollView`), så den finner rullefeltet over seg.
    func skjoldLockScrollInsets() -> some View {
        background {
            ScrollInsetLock()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct ScrollInsetLock: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.lock()
    }

    final class Probe: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            lock()
        }

        /// Det nærmeste rullefeltet over sonden er sidens eget (radene som ruller sidelengs ligger under den).
        func lock() {
            var current = superview
            while let view = current {
                if let scroll = view as? UIScrollView {
                    if scroll.contentInsetAdjustmentBehavior != .never {
                        scroll.contentInsetAdjustmentBehavior = .never
                    }
                    return
                }
                current = view.superview
            }
        }
    }
}
#endif
