import SwiftUI

extension View {
    /// `.focusSection()` on tvOS (and macOS 13+), no-op on iOS where it does not exist.
    @ViewBuilder
    func skjoldFocusSection() -> some View {
        #if os(tvOS) || os(macOS)
        self.focusSection()
        #else
        self
        #endif
    }
}
