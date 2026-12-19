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
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 6
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private var currentEndpoint: ResolvedEndpoint?
    private var isPausedForBackground = false
    private var reconnectWorkItem: DispatchWorkItem?
    private var backgroundPauseWorkItem: DispatchWorkItem?
    private var reconnectAttempt = 0

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func connect(to endpoint: ResolvedEndpoint) {
        backgroundPauseWorkItem?.cancel()
        backgroundPauseWorkItem = nil
        reconnectWorkItem?.cancel()
        currentEndpoint = endpoint
        isPausedForBackground = false
        reconnectAttempt = 0
        openSocket(for: endpoint)
    }

    func pauseForBackground(graceDelay: TimeInterval = 15.0) {
        backgroundPauseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isPausedForBackground = true
            self.reconnectWorkItem?.cancel()
            self.webSocketTask?.cancel(with: .goingAway, reason: nil)
            self.webSocketTask = nil
            self.status = .paused
        }
        backgroundPauseWorkItem = work
        if graceDelay <= 0 {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + graceDelay, execute: work)
        }
    }

    func resumeFromBackground() {
        backgroundPauseWorkItem?.cancel()
        backgroundPauseWorkItem = nil

        if isPausedForBackground {
            isPausedForBackground = false
            if let endpoint = currentEndpoint {
                reconnectAttempt = 0
                openSocket(for: endpoint)
            } else {
                status = .searching
            }
            return
        }

        // Socket stayed warm during short backgrounding; verify it's alive with a lightweight ping
        if let task = webSocketTask, case .connected = status {
            task.sendPing { [weak self] error in
                guard error != nil else { return }
                DispatchQueue.main.async {
                    guard let self, let endpoint = self.currentEndpoint else { return }
                    self.reconnectAttempt = 0
                    self.openSocket(for: endpoint)
                }
            }
        } else if let endpoint = currentEndpoint, webSocketTask == nil {
            reconnectAttempt = 0
            openSocket(for: endpoint)
        }
    }

    func disconnect() {
        backgroundPauseWorkItem?.cancel()
        backgroundPauseWorkItem = nil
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
            status = .disconnected
            onConnectionDropped?()
            return
        }

        status = .connecting(endpoint.macName)
        let delays: [TimeInterval] = [0.35, 0.8, 1.6, 3.0]
        let delay = delays[min(max(0, reconnectAttempt - 1), delays.count - 1)]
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
