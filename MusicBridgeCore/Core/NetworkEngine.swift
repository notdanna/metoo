import Foundation
import Network
import Combine
import LiquidProtocol

final class NetworkEngine: ObservableObject {
    static let shared = NetworkEngine()

    @Published private(set) var isRunning = false
    @Published private(set) var connectedClientsCount = 0
    @Published private(set) var localIPAddress: String = NetworkAddressHelper.localIPv4Address() ?? "127.0.0.1"
    @Published private(set) var statusMessage = "Iniciando..."

    let webSocketPort: UInt16 = LiquidServiceConstants.defaultWebSocketPort
    let artworkPort: UInt16 = LiquidServiceConstants.defaultArtworkPort

    private var wsListener: NWListener?
    private var httpListener: NWListener?
    private let networkQueue = DispatchQueue(label: "com.dam.metoo.bridge.network", qos: .userInitiated)
    private var activeClients: [ObjectIdentifier: NWConnection] = [:]

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {}

    func start() {
        guard !isRunning else { return }

        MusicController.shared.artworkPort = artworkPort
        MusicController.shared.onStateUpdated = { [weak self] state in
            self?.broadcast(envelope: .stateUpdate(state))
        }

        startWebSocketListener()
        startArtworkHTTPListener()
        localIPAddress = NetworkAddressHelper.localIPv4Address() ?? "127.0.0.1"
    }

    func stop() {
        AudioStreamServer.shared.stopAll()
        wsListener?.cancel()
        wsListener = nil
        httpListener?.cancel()
        httpListener = nil
        for conn in activeClients.values {
            conn.cancel()
        }
        activeClients.removeAll()
        DispatchQueue.main.async {
            self.connectedClientsCount = 0
            self.isRunning = false
            self.statusMessage = "Detenido"
        }
    }

    // MARK: - WebSocket Listener + Bonjour

    private func startWebSocketListener() {
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true

        let parameters = NWParameters(tls: nil, tcp: tcpOptions)
        parameters.allowLocalEndpointReuse = true
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        do {
            let port = NWEndpoint.Port(rawValue: webSocketPort) ?? .any
            let listener = try NWListener(using: parameters, on: port)

            var txtRecord = NWTXTRecord()
            txtRecord["artworkPort"] = "\(artworkPort)"
            txtRecord["version"] = "1"
            if let ipv4 = NetworkAddressHelper.localIPv4Address() {
                txtRecord["ipv4"] = ipv4
            }
            let hostName = Host.current().localizedName ?? "Mac"
            listener.service = NWListener.Service(
                name: hostName,
                type: LiquidServiceConstants.bonjourType,
                domain: LiquidServiceConstants.bonjourDomain,
                txtRecord: txtRecord.data
            )

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.localIPAddress = NetworkAddressHelper.localIPv4Address() ?? "127.0.0.1"
                        self.statusMessage = "Activo en Bonjour (\(LiquidServiceConstants.bonjourType))"
                    case .failed(let error):
                        self.isRunning = false
                        self.statusMessage = "Error WS: \(error.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.acceptWebSocketClient(connection)
            }

            listener.start(queue: networkQueue)
            wsListener = listener
        } catch {
            DispatchQueue.main.async {
                self.statusMessage = "Error al iniciar WebSocket: \(error.localizedDescription)"
            }
        }
    }

    private func acceptWebSocketClient(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        activeClients[key] = connection
        updateClientCount()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                // Push cached state immediately (<1ms) so iOS renders Now Playing without waiting for ScriptingBridge
                if let instantState = MusicController.shared.instantCachedState() {
                    self.send(envelope: .stateUpdate(instantState), to: connection)
                }
                // Then verify & refresh live state asynchronously
                MusicController.shared.refreshState { stateData in
                    self.send(envelope: .stateUpdate(stateData), to: connection)
                }
                self.receiveNextWebSocketMessage(on: connection)
            case .failed, .cancelled:
                self.activeClients.removeValue(forKey: key)
                self.updateClientCount()
            default:
                break
            }
        }

        connection.start(queue: networkQueue)
    }

    private func receiveNextWebSocketMessage(on connection: NWConnection) {
        connection.receiveMessage { [weak self] content, context, _, error in
            guard let self else { return }
            if let data = content, !data.isEmpty {
                let opcode = (context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata)?.opcode
                if opcode == .text || opcode == .binary || opcode == nil {
                    self.handleIncomingPayload(data, from: connection)
                }
            }

            if error == nil && connection.state == .ready {
                self.receiveNextWebSocketMessage(on: connection)
            } else if error != nil {
                let key = ObjectIdentifier(connection)
                self.activeClients.removeValue(forKey: key)
                self.updateClientCount()
            }
        }
    }

    private func handleIncomingPayload(_ data: Data, from connection: NWConnection) {
        guard let command = try? decoder.decode(RemoteCommand.self, from: data) else {
            return
        }
        MusicController.shared.handleCommand(command) { [weak self] responseEnvelope in
            self?.send(envelope: responseEnvelope, to: connection)
        }
    }

    private func broadcast(envelope: ServerEnvelope) {
        guard !activeClients.isEmpty else { return }
        guard let data = try? encoder.encode(envelope) else { return }

        networkQueue.async { [weak self] in
            guard let self else { return }
            for connection in self.activeClients.values where connection.state == .ready {
                self.sendRawData(data, to: connection)
            }
        }
    }

    private func send(envelope: ServerEnvelope, to connection: NWConnection) {
        guard let data = try? encoder.encode(envelope) else { return }
        networkQueue.async { [weak self] in
            self?.sendRawData(data, to: connection)
        }
    }

    private func sendRawData(_ data: Data, to connection: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "ws-text", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    private func updateClientCount() {
        let count = activeClients.count
        DispatchQueue.main.async {
            self.connectedClientsCount = count
        }
    }

    // MARK: - HTTP Artwork Server (Binary Streaming + ETag)

    private func startArtworkHTTPListener() {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcpOptions)
        parameters.serviceClass = .interactiveVoice
        parameters.allowLocalEndpointReuse = true

        do {
            let port = NWEndpoint.Port(rawValue: artworkPort) ?? .any
            let listener = try NWListener(using: parameters, on: port)

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleHTTPConnection(connection)
            }

            listener.start(queue: networkQueue)
            httpListener = listener
        } catch {
            // Non-fatal: WebSocket metadata still works even if HTTP port is busy
        }
    }

    private func handleHTTPConnection(_ connection: NWConnection) {
        connection.start(queue: networkQueue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, error in
            guard error == nil, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let lines = requestText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                connection.cancel()
                return
            }

            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.sendHTTPResponse(status: "400 Bad Request", headers: [:], body: nil, over: connection)
                return
            }

            let method = String(parts[0])
            let rawPath = String(parts[1])
            let pathComponents = rawPath.split(separator: "?", maxSplits: 1)
            let pathOnly = pathComponents.first.map(String.init) ?? rawPath
            var requestedTrackID: String?
            if pathComponents.count > 1,
               let comps = URLComponents(string: "http://localhost\(rawPath)"),
               let idItem = comps.queryItems?.first(where: { $0.name == "id" })?.value {
                requestedTrackID = idItem.removingPercentEncoding ?? idItem
            }

            guard method == "GET" else {
                self.sendHTTPResponse(status: "405 Method Not Allowed", headers: [:], body: nil, over: connection)
                return
            }

            if pathOnly == "/audio/stream" {
                AudioStreamServer.shared.attachClient(connection)
                return
            }

            var ifNoneMatch: String?
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("if-none-match:") {
                    ifNoneMatch = line.dropFirst("if-none-match:".count).trimmingCharacters(in: .whitespaces)
                    break
                }
            }

            if pathOnly == "/artwork/playlist" || pathOnly == "/artwork/playlist.jpg" {
                guard let playlistID = requestedTrackID, !playlistID.isEmpty else {
                    self.sendHTTPResponse(status: "400 Bad Request", headers: [:], body: nil, over: connection)
                    return
                }
                MusicController.shared.playlistThumbnail(forPlaylistID: playlistID, matchingETag: ifNoneMatch) { result in
                    switch result {
                    case .notModified(let etag):
                        self.sendHTTPResponse(
                            status: "304 Not Modified",
                            headers: [
                                "ETag": etag,
                                "Cache-Control": "public, max-age=3600"
                            ],
                            body: nil,
                            over: connection
                        )
                    case .found(let jpegData, let etag):
                        self.sendHTTPResponse(
                            status: "200 OK",
                            headers: [
                                "Content-Type": "image/jpeg",
                                "Content-Length": "\(jpegData.count)",
                                "ETag": etag,
                                "Cache-Control": "public, max-age=3600"
                            ],
                            body: jpegData,
                            over: connection
                        )
                    case .notFound:
                        self.sendHTTPResponse(
                            status: "404 Not Found",
                            headers: ["Cache-Control": "public, max-age=300"],
                            body: nil,
                            over: connection
                        )
                    }
                }
                return
            }

            guard pathOnly == "/artwork/current" || pathOnly == "/artwork/current.jpg" else {
                self.sendHTTPResponse(status: "404 Not Found", headers: [:], body: nil, over: connection)
                return
            }

            MusicController.shared.currentArtwork(requestedTrackID: requestedTrackID, matchingETag: ifNoneMatch) { result in
                switch result {
                case .notModified(let etag):
                    self.sendHTTPResponse(
                        status: "304 Not Modified",
                        headers: [
                            "ETag": etag,
                            "Cache-Control": "no-cache"
                        ],
                        body: nil,
                        over: connection
                    )
                case .found(let jpegData, let etag):
                    self.sendHTTPResponse(
                        status: "200 OK",
                        headers: [
                            "Content-Type": "image/jpeg",
                            "Content-Length": "\(jpegData.count)",
                            "ETag": etag,
                            "Cache-Control": "no-cache"
                        ],
                        body: jpegData,
                        over: connection
                    )
                case .notFound:
                    self.sendHTTPResponse(
                        status: "404 Not Found",
                        headers: ["Cache-Control": "no-cache"],
                        body: nil,
                        over: connection
                    )
                }
            }
        }
    }

    private func sendHTTPResponse(
        status: String,
        headers: [String: String],
        body: Data?,
        over connection: NWConnection
    ) {
        var headerText = "HTTP/1.1 \(status)\r\n"
        var merged = headers
        merged["Connection"] = "close"
        if body == nil && merged["Content-Length"] == nil {
            merged["Content-Length"] = "0"
        }
        for (key, value) in merged {
            headerText += "\(key): \(value)\r\n"
        }
        headerText += "\r\n"

        var payload = Data(headerText.utf8)
        if let body {
            payload.append(body)
        }

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

enum NetworkAddressHelper {
    static func localIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return nil
        }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            guard addrFamily == UInt8(AF_INET) else { continue }

            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) == IFF_UP
            let isLoopback = (flags & IFF_LOOPBACK) == IFF_LOOPBACK
            guard isUp, !isLoopback else { continue }

            let name = String(cString: interface.ifa_name)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                interface.ifa_addr,
                socklen_t(interface.ifa_addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ip = String(cString: hostname)
            if name == "en0" {
                address = ip
                break
            } else if name.hasPrefix("en") && fallback == nil {
                fallback = ip
            } else if fallback == nil && !ip.hasPrefix("169.254.") {
                fallback = ip
            }
        }
        return address ?? fallback
    }
}
