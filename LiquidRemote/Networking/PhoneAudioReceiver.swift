import Foundation
import Network
import AVFoundation
import MediaPlayer
import UIKit

/// Smooth, battery-efficient ADTS/AAC-LC (48 kHz stereo) receiver using AVAudioEngine + AVAudioConverter.
/// Uses a ~512 ms jitter buffer and 4096-sample PCM coalescing for glitch-free Wi-Fi playback.
final class PhoneAudioReceiver: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isConnecting = false

    var onRemoteCommand: ((String) -> Void)?
    var onSeekCommand: ((Double) -> Void)?

    private let networkQueue = DispatchQueue(label: "com.dam.metoo.ios.audio.net", qos: .userInteractive)
    private let decodeQueue = DispatchQueue(label: "com.dam.metoo.ios.audio.decode", qos: .userInteractive)

    private var connection: NWConnection?
    private var headerParsed = false
    private var incomingBuffer = Data()
    private let tokenLock = NSLock()
    private var _sessionToken: UInt64 = 0

    private func nextSessionToken() -> UInt64 {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        _sessionToken &+= 1
        return _sessionToken
    }

    private func isCurrentSession(_ token: UInt64) -> Bool {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        return _sessionToken == token
    }

    // Audio playback engine
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var decoder: AVAudioConverter?
    private var aacFormat: AVAudioFormat?
    private var pcmFormat: AVAudioFormat?

    // Coalesce 4 decoded AAC frames (4 x 1024 = 4096 samples = ~85.3 ms) per scheduled PCM buffer
    private let framesPerScheduledChunk = 4096
    private var pcmLeftAccum: [Float] = []
    private var pcmRightAccum: [Float] = []

    // Jitter buffer tuning (~512 ms pre-buffer absorbs Wi-Fi bursts & slower connections smoothly)
    private let bufferLock = NSLock()
    private var scheduledChunksCount = 0
    private var hasStartedPlayback = false
    private let prebufferChunks = 6   // 6 x 85.3 ms = ~512 ms buffer delay
    private let maxQueuedChunks = 18  // 18 x 85.3 ms = ~1.5 s upper bound

    private var remoteCommandTokens: [Any] = []

    init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        stop()
    }

    func start(host: String, port: UInt16) {
        // Tear down any previous stream cleanly BEFORE registering the new session
        let myToken = nextSessionToken()
        teardownConnectionAndEngine(deactivateSession: false)

        DispatchQueue.main.async {
            guard self.isCurrentSession(myToken) else { return }
            self.isConnecting = true
        }

        do {
            try setupAudioSessionAndEngine()
        } catch {
            DispatchQueue.main.async {
                guard self.isCurrentSession(myToken) else { return }
                self.isConnecting = false
                self.isActive = false
            }
            return
        }

        DispatchQueue.main.async {
            guard self.isCurrentSession(myToken) else { return }
            UIApplication.shared.beginReceivingRemoteControlEvents()
            self.setupRemoteCommandCenter()
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.serviceClass = .interactiveVoice
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            stop()
            return
        }

        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            guard let self, self.isCurrentSession(myToken) else { return }
            switch state {
            case .ready:
                let req = "GET /audio/stream HTTP/1.1\r\nHost: \(host)\r\nConnection: keep-alive\r\n\r\n"
                conn.send(content: Data(req.utf8), completion: .contentProcessed { [weak self] err in
                    guard let self, self.isCurrentSession(myToken) else { return }
                    if err != nil {
                        self.stop()
                        return
                    }
                    DispatchQueue.main.async {
                        guard self.isCurrentSession(myToken) else { return }
                        self.isConnecting = false
                        self.isActive = true
                    }
                    self.receiveNextChunk(on: conn, token: myToken)
                })
            case .failed, .cancelled:
                self.stop()
            default:
                break
            }
        }

        conn.start(queue: networkQueue)
    }

    func stop() {
        let stopToken = nextSessionToken()
        teardownConnectionAndEngine(deactivateSession: true)

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrentSession(stopToken) else { return }
            self.teardownRemoteCommandCenter()
            UIApplication.shared.endReceivingRemoteControlEvents()
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            self.isConnecting = false
            self.isActive = false
        }
    }

    private func teardownConnectionAndEngine(deactivateSession: Bool) {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil

        networkQueue.async { [weak self] in
            self?.headerParsed = false
            self?.incomingBuffer.removeAll(keepingCapacity: false)
        }

        decodeQueue.sync {
            self.playerNode?.stop()
            self.audioEngine?.stop()
            self.playerNode = nil
            self.audioEngine = nil
            self.decoder = nil
            self.pcmLeftAccum.removeAll(keepingCapacity: false)
            self.pcmRightAccum.removeAll(keepingCapacity: false)
            self.bufferLock.lock()
            self.scheduledChunksCount = 0
            self.hasStartedPlayback = false
            self.bufferLock.unlock()
            if deactivateSession {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func setOutputVolume(_ normalized: Float) {
        let clamped = max(0, min(1, normalized))
        decodeQueue.async { [weak self] in
            self?.audioEngine?.mainMixerNode.outputVolume = clamped
        }
    }

    func updateNowPlayingInfo(
        title: String,
        artist: String,
        album: String,
        duration: Double,
        position: Double,
        isPlaying: Bool,
        artwork: UIImage?
    ) {
        let apply = {
            guard self.isActive else { return }
            var info: [String: Any] = [
                MPMediaItemPropertyTitle: title,
                MPMediaItemPropertyArtist: artist,
                MPMediaItemPropertyAlbumTitle: album,
                MPMediaItemPropertyPlaybackDuration: max(0, duration),
                MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, position),
                MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
            ]
            if let artwork {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
            }
            let center = MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo = info
            center.playbackState = isPlaying ? .playing : .paused
        }

        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    // MARK: - Audio Engine & Decoder Setup

    private func setupAudioSessionAndEngine() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(0.021)
        try session.setActive(true)

        var aacASBD = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let inFmt = AVAudioFormat(streamDescription: &aacASBD),
              let outFmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else {
            throw NSError(domain: "PhoneAudioReceiver", code: -1)
        }

        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: outFmt)
        try engine.start()

        decodeQueue.sync {
            self.aacFormat = inFmt
            self.pcmFormat = outFmt
            self.decoder = conv
            self.audioEngine = engine
            self.playerNode = node
            self.pcmLeftAccum.removeAll(keepingCapacity: true)
            self.pcmRightAccum.removeAll(keepingCapacity: true)
            self.pcmLeftAccum.reserveCapacity(8192)
            self.pcmRightAccum.reserveCapacity(8192)
            self.bufferLock.lock()
            self.scheduledChunksCount = 0
            self.hasStartedPlayback = false
            self.bufferLock.unlock()
        }
    }

    // MARK: - Stream Parsing & Decoding

    private func receiveNextChunk(on conn: NWConnection, token: UInt64) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [weak self] data, _, isComplete, error in
            guard let self, self.isCurrentSession(token) else { return }
            if let data, !data.isEmpty {
                self.processIncomingBytes(data)
            }
            if isComplete || error != nil {
                self.stop()
                return
            }
            self.receiveNextChunk(on: conn, token: token)
        }
    }

    private func processIncomingBytes(_ data: Data) {
        incomingBuffer.append(data)

        if !headerParsed {
            let delimiter = Data("\r\n\r\n".utf8)
            guard let range = incomingBuffer.range(of: delimiter) else {
                if incomingBuffer.count > 4096 {
                    stop()
                }
                return
            }
            let headerData = incomingBuffer[incomingBuffer.startIndex..<range.lowerBound]
            if let headerStr = String(data: headerData, encoding: .utf8),
               !headerStr.hasPrefix("HTTP/1.1 200") && !headerStr.hasPrefix("HTTP/1.0 200") {
                stop()
                return
            }
            incomingBuffer.removeSubrange(incomingBuffer.startIndex..<range.upperBound)
            headerParsed = true
        }

        var extractedPackets: [Data] = []

        while incomingBuffer.count >= 7 {
            guard incomingBuffer[incomingBuffer.startIndex] == 0xFF,
                  (incomingBuffer[incomingBuffer.index(after: incomingBuffer.startIndex)] & 0xF0) == 0xF0 else {
                incomingBuffer.removeFirst()
                continue
            }

            let base = incomingBuffer.startIndex
            let b3 = incomingBuffer[incomingBuffer.index(base, offsetBy: 3)]
            let b4 = incomingBuffer[incomingBuffer.index(base, offsetBy: 4)]
            let b5 = incomingBuffer[incomingBuffer.index(base, offsetBy: 5)]

            let frameLength = (Int(b3 & 0x03) << 11) | (Int(b4) << 3) | (Int(b5) >> 5)
            guard frameLength > 7, frameLength <= 8192 else {
                incomingBuffer.removeFirst()
                continue
            }

            guard incomingBuffer.count >= frameLength else {
                break
            }

            let payloadStart = incomingBuffer.index(base, offsetBy: 7)
            let frameEnd = incomingBuffer.index(base, offsetBy: frameLength)
            extractedPackets.append(Data(incomingBuffer[payloadStart..<frameEnd]))
            incomingBuffer.removeSubrange(base..<frameEnd)
        }

        if !extractedPackets.isEmpty {
            decodeQueue.async { [weak self] in
                for packet in extractedPackets {
                    self?.decodeAndCoalesce(aacPayload: packet)
                }
            }
        }
    }

    private func decodeAndCoalesce(aacPayload: Data) {
        guard let aacFormat, let pcmFormat, let decoder else { return }

        // Always decode every AAC packet in order so MDCT overlap state never corrupts or clicks
        let compressed = AVAudioCompressedBuffer(
            format: aacFormat,
            packetCapacity: 1,
            maximumPacketSize: aacPayload.count
        )
        compressed.packetCount = 1
        compressed.byteLength = UInt32(aacPayload.count)
        aacPayload.copyBytes(to: compressed.data.assumingMemoryBound(to: UInt8.self), count: aacPayload.count)
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(aacPayload.count)
        )

        guard let pcmOut = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: 1024) else { return }

        var provided = false
        var error: NSError?
        let status = decoder.convert(to: pcmOut, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return compressed
        }

        guard (status == .haveData || status == .inputRanDry),
              pcmOut.frameLength > 0,
              let ch = pcmOut.floatChannelData else {
            return
        }

        let n = Int(pcmOut.frameLength)
        pcmLeftAccum.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: n))
        pcmRightAccum.append(contentsOf: UnsafeBufferPointer(start: ch[1], count: n))

        while pcmLeftAccum.count >= framesPerScheduledChunk && pcmRightAccum.count >= framesPerScheduledChunk {
            scheduleCoalescedPCMChunk()
        }
    }

    private func scheduleCoalescedPCMChunk() {
        guard let pcmFormat, let playerNode, let audioEngine else { return }

        bufferLock.lock()
        let currentQueued = scheduledChunksCount
        bufferLock.unlock()

        // Drop decoded PCM chunk only if backlog exceeds ~1.5s (keeps AAC decoder state intact)
        if currentQueued >= maxQueuedChunks {
            pcmLeftAccum.removeFirst(framesPerScheduledChunk)
            pcmRightAccum.removeFirst(framesPerScheduledChunk)
            return
        }

        guard let chunkBuffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(framesPerScheduledChunk)),
              let dstCh = chunkBuffer.floatChannelData else {
            return
        }
        chunkBuffer.frameLength = AVAudioFrameCount(framesPerScheduledChunk)
        pcmLeftAccum.withUnsafeBufferPointer { dstCh[0].update(from: $0.baseAddress!, count: framesPerScheduledChunk) }
        pcmRightAccum.withUnsafeBufferPointer { dstCh[1].update(from: $0.baseAddress!, count: framesPerScheduledChunk) }
        pcmLeftAccum.removeFirst(framesPerScheduledChunk)
        pcmRightAccum.removeFirst(framesPerScheduledChunk)

        if !audioEngine.isRunning {
            try? audioEngine.start()
        }

        bufferLock.lock()
        scheduledChunksCount += 1
        let shouldStart = (!hasStartedPlayback && scheduledChunksCount >= prebufferChunks)
        if shouldStart {
            hasStartedPlayback = true
        }
        bufferLock.unlock()

        playerNode.scheduleBuffer(chunkBuffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.bufferLock.lock()
            self.scheduledChunksCount = max(0, self.scheduledChunksCount - 1)
            let underrun = (self.hasStartedPlayback && self.scheduledChunksCount == 0)
            if underrun {
                // Clean re-buffer recovery instead of entering a stutter loop
                self.hasStartedPlayback = false
            }
            self.bufferLock.unlock()

            if underrun {
                self.decodeQueue.async { [weak self] in
                    guard let self else { return }
                    self.bufferLock.lock()
                    let stillUnderrun = !self.hasStartedPlayback && self.scheduledChunksCount == 0
                    self.bufferLock.unlock()
                    if stillUnderrun {
                        self.playerNode?.pause()
                    }
                }
            }
        }

        if shouldStart && !playerNode.isPlaying {
            playerNode.play()
        }
    }

    // MARK: - Lock Screen / Dynamic Island / AirPods Remote Commands

    private func setupRemoteCommandCenter() {
        teardownRemoteCommandCenter()
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        let playToken = center.playCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?("play")
            return .success
        }
        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?("pause")
            return .success
        }
        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?("playpause")
            return .success
        }
        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?("next")
            return .success
        }
        let prevToken = center.previousTrackCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?("previous")
            return .success
        }
        let seekToken = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self?.onSeekCommand?(posEvent.positionTime)
            return .success
        }
        remoteCommandTokens = [playToken, pauseToken, toggleToken, nextToken, prevToken, seekToken]
    }

    private func teardownRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)

        center.playCommand.isEnabled = false
        center.pauseCommand.isEnabled = false
        center.togglePlayPauseCommand.isEnabled = false
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
        remoteCommandTokens.removeAll()
    }

    // MARK: - Audio Session Notifications

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard isActive,
              let info = notification.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
            return
        }
        if type == .ended {
            decodeQueue.async { [weak self] in
                try? AVAudioSession.sharedInstance().setActive(true)
                try? self?.audioEngine?.start()
                self?.playerNode?.play()
            }
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        guard isActive else { return }
        decodeQueue.async { [weak self] in
            guard let self, let engine = self.audioEngine else { return }
            if !engine.isRunning {
                try? engine.start()
                self.playerNode?.play()
            }
        }
    }
}
