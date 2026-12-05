import Foundation
#if canImport(Darwin)
import Darwin
#endif

// Finner serveren på hjemmenettet når serveren selv ikke kjenner sin lokale adresse. Det skjer typisk i Docker på
// Unraid (bridge-modus): containeren ser bare 172.17.x, og lærer LAN-adressen først når noen åpner Skjold på
// http://<lan-ip>:<port>. Brukes alltid domenet, får appen ingen lokal adresse fra `/api/system/endpoints`.
//
// Da spør appen hver adresse i sitt eget /24-nett på serverporten (7979 og portene den kjenner fra før) om
// `/api/system/info`, uten token, og godtar bare et svar med samme `serverId` som serveren den er logget inn på. Når
// appen deretter bruker adressen, lærer serveren den også (Host-headeren, localAddress.ts), så web og de andre
// klientene får den fra serveren.

enum LocalDiscovery {
    struct Subnet: Equatable, Sendable {
        /// Navnet på nettet (for å huske at vi alt har lett her), f.eks. «en0 192.168.1.0/24».
        var key: String
        /// Adressene å spørre (uten vår egen), i rekkefølge.
        var hosts: [String]
    }

    /// Standardporten til Skjold Media.
    static let defaultPort = 7979

    /// Det lokale IPv4-nettet appen står på (Wi-Fi eller kabel, private adresser). Større nett enn /24 begrenses til
    /// vår egen /24, så søket holder seg til et par hundre adresser.
    static func currentSubnet() -> Subnet? {
        #if canImport(Darwin)
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var best: (name: String, address: UInt32, mask: UInt32)?
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(bitPattern: entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let maskPointer = entry.ifa_netmask else { continue }
            let name = String(cString: entry.ifa_name)
            // en0/en1 …: Wi-Fi og kabel. Ikke utun (VPN), bridge (virtuelle maskiner), awdl/llw (AirDrop).
            guard name.hasPrefix("en") else { continue }
            let address = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = maskPointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            guard isPrivate(address) else { continue }
            // en0 først (Wi-Fi på iPhone/iPad, ofte kabel på Mac).
            if best == nil || name < best!.name { best = (name, address, mask) }
        }
        guard let best else { return nil }
        return subnet(name: best.name, address: best.address, mask: best.mask)
        #else
        return nil
        #endif
    }

    /// Ren hjelper (testbar): adressene i nettet til `address`, høyst /24.
    static func subnet(name: String, address: UInt32, mask: UInt32) -> Subnet? {
        let narrow: UInt32 = 0xFFFF_FF00
        let effective = mask.nonzeroBitCount < 24 ? narrow : mask
        let network = address & effective
        let broadcast = network | ~effective
        guard broadcast > network + 1 else { return nil }
        var hosts: [String] = []
        var host = network + 1
        while host < broadcast {
            if host != address { hosts.append(text(host)) }
            host += 1
        }
        return Subnet(key: "\(name) \(text(network))/\(effective.nonzeroBitCount)", hosts: hosts)
    }

    /// Portene å prøve: 7979 og portene i adressene appen kjenner (lokale eller innskrevet med egen port).
    static func ports(for set: ServerAddressSet) -> [Int] {
        var ports = [defaultPort]
        for url in [set.entered] + set.localCandidates {
            guard let port = url.port, port != 80, port != 443, !ports.contains(port) else { continue }
            ports.append(port)
        }
        return Array(ports.prefix(3))
    }

    /// Spør adressene (høyst `width` samtidig) og gir den første som svarer med riktig `serverId`.
    static func scan(hosts: [String], ports: [Int], serverId: String, timeout: Double = 0.8,
                     width: Int = 48) async -> (url: URL, info: SystemInfo)? {
        let targets = ports.flatMap { port in hosts.compactMap { URL(string: "http://\($0):\(port)") } }
        guard !targets.isEmpty else { return nil }
        return await withTaskGroup(of: (URL, SystemInfo?).self, returning: (url: URL, info: SystemInfo)?.self) { group in
            var next = 0
            while next < min(width, targets.count) {
                let url = targets[next]
                group.addTask { (url, await ServerRoutes.probe(url, timeout: timeout)) }
                next += 1
            }
            while let result = await group.next() {
                if let info = result.1, info.serverId == serverId {
                    group.cancelAll()
                    return (url: result.0, info: info)
                }
                if Task.isCancelled { break }
                if next < targets.count {
                    let url = targets[next]
                    group.addTask { (url, await ServerRoutes.probe(url, timeout: timeout)) }
                    next += 1
                }
            }
            group.cancelAll()
            return nil
        }
    }

    /// 10/8, 172.16/12 og 192.168/16.
    static func isPrivate(_ address: UInt32) -> Bool {
        let a = address >> 24, b = (address >> 16) & 0xFF
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
    }

    static func text(_ address: UInt32) -> String {
        "\(address >> 24).\((address >> 16) & 0xFF).\((address >> 8) & 0xFF).\(address & 0xFF)"
    }
}
