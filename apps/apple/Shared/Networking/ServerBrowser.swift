import Foundation
import Network
import Observation

/// Optional Bonjour discovery of Skjold servers advertising `_skjold._tcp` on the local network.
@MainActor
@Observable
final class ServerBrowser {
    struct FoundServer: Identifiable, Hashable {
        let id: String
        let name: String
        var url: URL?
    }

    private(set) var servers: [FoundServer] = []

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolvers: [String: NWConnection] = [:]

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjour(type: "_skjold._tcp", domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let endpoints = results.map(\.endpoint)
            MainActor.assumeIsolated {
                guard let self else { return }
                self.update(endpoints)
            }
        }
        browser.stateUpdateHandler = { state in
            if case .failed = state { browser.cancel() }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolvers.values.forEach { $0.cancel() }
        resolvers.removeAll()
    }

    private func update(_ endpoints: [NWEndpoint]) {
        var next: [FoundServer] = []
        for endpoint in endpoints {
            guard case let .service(name, _, _, _) = endpoint else { continue }
            let id = "\(endpoint)"
            let existing = servers.first { $0.id == id }
            next.append(existing ?? FoundServer(id: id, name: name, url: nil))
            if existing?.url == nil, resolvers[id] == nil {
                resolve(endpoint, id: id)
            }
        }
        servers = next
    }

    private func resolve(_ endpoint: NWEndpoint, id: String) {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        resolvers[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                var resolved: URL?
                if let remote = connection.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remote {
                    resolved = Self.makeURL(host: host, port: port)
                }
                connection.cancel()
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.finishResolve(id: id, url: resolved)
                }
            case .failed, .cancelled:
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.resolvers[id] = nil
                }
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    private func finishResolve(id: String, url: URL?) {
        resolvers[id] = nil
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[index].url = url
    }

    nonisolated private static func makeURL(host: NWEndpoint.Host, port: NWEndpoint.Port) -> URL? {
        let hostString: String
        switch host {
        case .ipv4(let address):
            hostString = String("\(address)".split(separator: "%").first ?? "")
        case .ipv6(let address):
            let raw = String("\(address)".split(separator: "%").first ?? "")
            hostString = "[\(raw)]"
        case .name(let name, _):
            hostString = name
        @unknown default:
            return nil
        }
        return URL(string: "http://\(hostString):\(port.rawValue)")
    }
}
