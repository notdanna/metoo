import Foundation
import Combine
import LiquidProtocol

enum ConnectionStatus: Equatable {
    case disconnected
    case searching
    case connecting(String)
    case connected(String)
    case paused
}

final class RemoteClient: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    @Published private(set) var status: ConnectionStatus = .searching

    var onEnvelopeReceived: ((ServerEnvelope) -> Void)?
    var onConnectionDropped: (() -> Void)?

    private var webSocketTask: URLSessionWebSocketTask?
    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private var currentEndpoint: ResolvedEndpoint?
    private var isPausedForBackground = false
    private var reconnectWorkItem: DispatchWorkItem?
    private var reconnectAttempt = 0

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func connect(to endpoint: ResolvedEndpoint) {
        reconnectWorkItem?.cancel()
        currentEndpoint = endpoint
        isPausedForBackground = false
        reconnectAttempt = 0
        openSocket(for: endpoint)
    }

    func pauseForBackground() {
        isPausedForBackground = true
        reconnectWorkItem?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        status = .paused
    }

    func resumeFromBackground() {
        guard isPausedForBackground else { return }
        isPausedForBackground = false
        if let endpoint = currentEndpoint {
            reconnectAttempt = 0
            openSocket(for: endpoint)
        } else {
            status = .searching
        }
    }

    func disconnect() {
        reconnectWorkItem?.cancel()
        currentEndpoint = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        status = .disconnected
    }

    func send(_ command: RemoteCommand) {
        guard let task = webSocketTask else { return }
        guard let data = try? encoder.encode(command),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { _ in }
    }

    // MARK: - Private Socket Lifecycle

    private func openSocket(for endpoint: ResolvedEndpoint) {
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        guard let url = endpoint.webSocketURL else {
            status = .disconnected
            return
        }

        status = .connecting(endpoint.macName)
        let task = urlSession.webSocketTask(with: url)
        webSocketTask = task
        task.resume()
        receiveLoop(for: task)
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            guard self.webSocketTask === task else { return }

            switch result {
            case .success(let message):
                self.reconnectAttempt = 0
                switch message {
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        self.handleData(data)
                    }
                case .data(let data):
                    self.handleData(data)
                @unknown default:
                    break
                }
                self.receiveLoop(for: task)

            case .failure:
                self.handleSocketClosed()
            }
        }
    }

    private func handleData(_ data: Data) {
        guard let envelope = try? decoder.decode(ServerEnvelope.self, from: data) else {
            return
        }
        DispatchQueue.main.async {
            self.onEnvelopeReceived?(envelope)
        }
    }

    private func handleSocketClosed() {
        webSocketTask = nil
        guard !isPausedForBackground else {
            status = .paused
            return
        }
        guard let endpoint = currentEndpoint else {
            status = .searching
            onConnectionDropped?()
            return
        }

        reconnectAttempt += 1
        if reconnectAttempt > 4 {
            status = .searching
            onConnectionDropped?()
            return
        }

        status = .connecting(endpoint.macName)
        let delay = min(4.0, pow(1.5, Double(reconnectAttempt - 1)))
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isPausedForBackground else { return }
            self.openSocket(for: endpoint)
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        guard self.webSocketTask === webSocketTask else { return }
        reconnectAttempt = 0
        let name = currentEndpoint?.macName ?? "Mac"
        status = .connected(name)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        guard self.webSocketTask === webSocketTask else { return }
        handleSocketClosed()
    }
}
