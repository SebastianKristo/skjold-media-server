import Foundation
import Network
import Observation

/// Observes connectivity. `isExpensive` (cellular / personal hotspot) selects `qualityCellular`.
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isConnected = true
    private(set) var isExpensive = false
    private(set) var isConstrained = false

    /// Called on the main actor when connectivity comes back.
    @ObservationIgnored var onReconnect: (() -> Void)?

    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let connected = path.status == .satisfied
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            Task { @MainActor in
                self.apply(connected: connected, expensive: expensive, constrained: constrained)
            }
        }
        monitor.start(queue: DispatchQueue(label: "no.skjold.network-monitor"))
    }

    private func apply(connected: Bool, expensive: Bool, constrained: Bool) {
        let cameBack = connected && !isConnected
        if isConnected != connected { isConnected = connected }
        if isExpensive != expensive { isExpensive = expensive }
        if isConstrained != constrained { isConstrained = constrained }
        if cameBack { onReconnect?() }
    }
}
