import Foundation
import Network
import Combine
import LiquidProtocol

struct DiscoveredMac: Identifiable, Equatable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
    let artworkPort: UInt16
    let preferredIPv4: String?

    static func == (lhs: DiscoveredMac, rhs: DiscoveredMac) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.artworkPort == rhs.artworkPort && lhs.preferredIPv4 == rhs.preferredIPv4
    }
}

struct ResolvedEndpoint: Equatable {
    let macName: String
    let host: String
    let webSocketPort: UInt16
    let artworkPort: UInt16

    var webSocketURL: URL? {
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return URL(string: "ws://\(formattedHost):\(webSocketPort)")
    }

    var fallbackArtworkURL: URL? {
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return URL(string: "http://\(formattedHost):\(artworkPort)/artwork/current.jpg")
    }

    func artworkURL(for trackID: String) -> URL? {
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        var components = URLComponents()
        components.scheme = "http"
        components.host = formattedHost
        components.port = Int(artworkPort)
        components.path = "/artwork/current.jpg"
        components.queryItems = [URLQueryItem(name: "id", value: trackID)]
        return components.url
    }

    func playlistThumbnailURL(for playlistID: String) -> URL? {
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        var components = URLComponents()
        components.scheme = "http"
        components.host = formattedHost
        components.port = Int(artworkPort)
        components.path = "/artwork/playlist.jpg"
        components.queryItems = [URLQueryItem(name: "id", value: playlistID)]
        return components.url
    }
}

final class BonjourBrowser: ObservableObject {
    @Published private(set) var discoveredMacs: [DiscoveredMac] = []
    @Published private(set) var isSearching = false

    private var browser: NWBrowser?
    private var activeResolver: NWConnection?
    private let queue = DispatchQueue(label: "com.dam.metoo.ios.bonjour", qos: .userInitiated)

    func start() {
        guard browser == nil else { return }
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: LiquidServiceConstants.bonjourType,
            domain: LiquidServiceConstants.bonjourDomain
        )
        let parameters = NWParameters.tcp
        let nwBrowser = NWBrowser(for: descriptor, using: parameters)

        nwBrowser.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isSearching = true
                case .failed, .cancelled:
                    self?.isSearching = false
                default:
                    break
                }
            }
        }

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            let mapped: [DiscoveredMac] = results.compactMap { result in
                guard case let .service(name, type, domain, _) = result.endpoint else {
                    return nil
                }
                var artworkPort = LiquidServiceConstants.defaultArtworkPort
                var preferredIPv4: String?
                if case let .bonjour(txtRecord) = result.metadata {
                    if let portString = txtRecord["artworkPort"], let parsed = UInt16(portString) {
                        artworkPort = parsed
                    }
                    if let ip = txtRecord["ipv4"], !ip.isEmpty {
                        preferredIPv4 = ip
                    }
                }
                return DiscoveredMac(
                    id: "\(name).\(type).\(domain)",
                    name: name,
                    endpoint: result.endpoint,
                    artworkPort: artworkPort,
                    preferredIPv4: preferredIPv4
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

            DispatchQueue.main.async {
                self?.discoveredMacs = mapped
            }
        }

        nwBrowser.start(queue: queue)
        browser = nwBrowser
    }

    func stop() {
        activeResolver?.cancel()
        activeResolver = nil
        browser?.cancel()
        browser = nil
        DispatchQueue.main.async {
            self.isSearching = false
        }
    }

    func resolve(_ mac: DiscoveredMac, completion: @escaping (ResolvedEndpoint?) -> Void) {
        activeResolver?.cancel()

        let params = NWParameters.tcp
        let connection = NWConnection(to: mac.endpoint, using: params)
        activeResolver = connection

        var didComplete = false
        let finish: (ResolvedEndpoint?) -> Void = { resolved in
            guard !didComplete else { return }
            didComplete = true
            connection.cancel()
            DispatchQueue.main.async {
                completion(resolved)
            }
        }

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let remote = connection.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remote {
                    let resolvedHost = mac.preferredIPv4 ?? Self.cleanHostString(host)
                    let resolved = ResolvedEndpoint(
                        macName: mac.name,
                        host: resolvedHost,
                        webSocketPort: port.rawValue,
                        artworkPort: mac.artworkPort
                    )
                    finish(resolved)
                } else {
                    finish(nil)
                }
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private static func cleanHostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let addr):
            return "\(addr)"
                .split(separator: "%")
                .first
                .map(String.init) ?? "\(addr)"
        case .ipv6(let addr):
            return "\(addr)"
                .split(separator: "%")
                .first
                .map(String.init) ?? "\(addr)"
        case .name(let name, _):
            return name
        @unknown default:
            return "\(host)"
        }
    }
}
