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
    /// Mobilnett uten Wi-Fi og kabel: lokal forbindelse (ServerRoutes) hopper over de lokale adressene.
    private(set) var isCellularOnly = false
    /// En VPN (eller et annet tunnel-grensesnitt) bærer trafikken. Brukes bare i forklaringen om lokal forbindelse.
    private(set) var isVPN = false

    /// Called on the main actor when connectivity comes back.
    @ObservationIgnored var onReconnect: (() -> Void)?
    /// Nettet er endret (Wi-Fi eller kabel inn/ut, nytt nett). Samles i et halvt sekund, så en bølge av endringer gir
    /// én ny sjekk av rutene.
    @ObservationIgnored var onPathChange: (() -> Void)?

    private let monitor = NWPathMonitor()
    @ObservationIgnored private var signature: String?
    @ObservationIgnored private var pathChangeTask: Task<Void, Never>?

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let connected = path.status == .satisfied
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            let vpn = path.usesInterfaceType(.other)
            let wifiOrWired = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
                || path.availableInterfaces.contains { $0.type == .wifi || $0.type == .wiredEthernet }
            let cellularOnly = !wifiOrWired && (path.usesInterfaceType(.cellular)
                || path.availableInterfaces.contains { $0.type == .cellular })
            // Hvilket nett vi står på: grensesnittene og gatewayene endres når Wi-Fi byttes eller kabelen trekkes ut.
            let signature = ([String(describing: path.status)]
                + path.availableInterfaces.map { "\($0.type):\($0.name)" }
                + path.gateways.map { "\($0)" }).joined(separator: "|")
            Task { @MainActor in
                self.apply(connected: connected, expensive: expensive, constrained: constrained,
                           cellularOnly: cellularOnly, vpn: vpn, signature: signature)
            }
        }
        monitor.start(queue: DispatchQueue(label: "no.skjold.network-monitor"))
    }

    private func apply(connected: Bool, expensive: Bool, constrained: Bool, cellularOnly: Bool, vpn: Bool, signature: String) {
        let cameBack = connected && !isConnected
        if isConnected != connected { isConnected = connected }
        if isExpensive != expensive { isExpensive = expensive }
        if isConstrained != constrained { isConstrained = constrained }
        if isCellularOnly != cellularOnly { isCellularOnly = cellularOnly }
        if isVPN != vpn { isVPN = vpn }
        if cameBack { onReconnect?() }
        // Første svar ved oppstart er ingen endring (oppstarten sjekker rutene selv).
        let previous = self.signature
        self.signature = signature
        guard let previous, previous != signature, connected else { return }
        pathChangeTask?.cancel()
        pathChangeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.onPathChange?()
        }
    }
}
