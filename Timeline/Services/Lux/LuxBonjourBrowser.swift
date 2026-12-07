import Foundation
import Network
import Observation

struct LuxDiscoveredHost: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
    let protocolVersion: Int
    /// What the user typed, for a Mac reached at an address rather than found
    /// on this Wi-Fi.
    var address: String? = nil

    /// The port the Mac's companion asks for first (`CompanionPreferredPort` in
    /// Lux; the vendored LuxShared is older than it).
    static let companionPort: UInt16 = 47_815

    /// A Mac at "host" or "host:port" (a Tailscale name or IP, say), for when
    /// Bonjour can't see it. Without a port it is the one the Mac asks for first.
    static func at(address: String) -> LuxDiscoveredHost? {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = Substring(typed)
        var port = companionPort
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            let rest = host[host.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":"), let number = UInt16(rest.dropFirst()) else { return nil }
                port = number
            }
            host = host[host.index(after: host.startIndex)..<close]
        } else if host.filter({ $0 == ":" }).count == 1, let colon = host.firstIndex(of: ":") {
            // More than one colon is a bare IPv6 address, which has no port.
            guard let number = UInt16(host[host.index(after: colon)...]) else { return nil }
            port = number
            host = host[..<colon]
        }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace || $0 == "/" }),
              port != 0, let endpointPort = NWEndpoint.Port(rawValue: port)
        else { return nil }
        return LuxDiscoveredHost(
            id: "address:\(typed)",
            name: typed,
            endpoint: .hostPort(host: NWEndpoint.Host(String(host)), port: endpointPort),
            protocolVersion: 1,
            address: typed
        )
    }
}

@Observable
@MainActor
final class LuxBonjourBrowser {
    private(set) var discovered: [LuxDiscoveredHost] = []
    private(set) var isSearching = false
    /// The system is not letting the app look: Local Network is switched off.
    private(set) var isBlocked = false
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        isSearching = true
        let browser = NWBrowser(for: .bonjour(type: "_lux-library._tcp", domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed: self?.isSearching = false
                case .waiting: self?.isBlocked = true
                case .ready: self?.isBlocked = false
                default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.apply(results)
            }
        }
        browser.start(queue: .global(qos: .utility))
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isSearching = false
        isBlocked = false
    }

    /// Looks afresh. `start()` does nothing while a browser exists, even one
    /// that has failed or gone quiet.
    func restart() {
        stop()
        start()
    }

    private func apply(_ results: Set<NWBrowser.Result>) {
        discovered = results.compactMap { result in
            let serviceName: String
            if case .service(let name, _, _, _) = result.endpoint {
                serviceName = name
            } else {
                serviceName = result.endpoint.debugDescription
            }
            if case .bonjour(let txt) = result.metadata {
                let sid = txt.dictionary["sid"] ?? serviceName
                let host = txt.dictionary["host"] ?? serviceName
                let pv = Int(txt.dictionary["pv"] ?? "1") ?? 1
                return LuxDiscoveredHost(id: sid, name: host, endpoint: result.endpoint, protocolVersion: pv)
            }
            return LuxDiscoveredHost(id: serviceName, name: serviceName, endpoint: result.endpoint, protocolVersion: 1)
        }
        .sorted { $0.name < $1.name }
    }
}
