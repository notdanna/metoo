import Foundation
import SwiftUI
import Combine
import LiquidProtocol

private struct ITunesSearchResponse: Decodable {
    let results: [ITunesTrack]
}

private struct ITunesTrack: Decodable {
    let artworkUrl100: String?
}

@MainActor
final class RemoteViewModel: ObservableObject {
    // Playback & Track State
    @Published private(set) var playbackState: PlaybackState = .stopped
    @Published private(set) var trackID: String?
    @Published private(set) var trackName: String = String(localized: "Sin reproducción")
    @Published private(set) var artistName: String = String(localized: "Conecta con tu Mac")
    @Published private(set) var albumName: String = ""
    @Published private(set) var duration: Double = 0
    @Published private(set) var basePosition: Double = 0
    @Published private(set) var baseTimestamp: TimeInterval = Date().timeIntervalSince1970
    @Published var volume: Double = 50
    @Published private(set) var shuffleEnabled: Bool = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var isFavorited: Bool = false
    @Published private(set) var trackSampleRate: Int?
    @Published private(set) var trackBitRate: Int?

    // Artwork & Reactive Colors
    @Published private(set) var currentArtwork: UIImage?
    @Published private(set) var primaryGlowColor: Color = Color(red: 0.22, green: 0.24, blue: 0.36)
    @Published private(set) var secondaryGlowColor: Color = Color(red: 0.12, green: 0.12, blue: 0.18)
    private var primaryGlowRGB: (r: Double, g: Double, b: Double) = (0.98, 0.24, 0.36)

    // AirPlay, Queue, Playlists, Search
    @Published private(set) var activeDeviceName: String = "Mac"
    @Published private(set) var airPlayDevices: [AirPlayDevicePayload] = []
    @Published private(set) var deviceVolumes: [String: Double] = [:]
    @Published private(set) var isStreamingToPhone = false
    @Published private(set) var isConnectingPhoneAudio = false
    @Published private(set) var currentPlaylistName: String?
    @Published private(set) var currentPlaylistId: String?
    @Published private(set) var recommendationsMode: Bool = false
    @Published private(set) var queueTracks: [QueueTrackPayload] = []
    @Published private(set) var playlists: [PlaylistPayload] = []
    @Published private(set) var playlistTracksByID: [String: [QueueTrackPayload]] = [:]
    @Published private(set) var loadingPlaylistID: String?
    @Published private(set) var librarySearchResults: [QueueTrackPayload] = []
    @Published private(set) var isSearchingLibrary = false

    // Sleep Timer
    @Published private(set) var sleepTimerEndTimestamp: TimeInterval?
    @Published private(set) var sleepTimerEndOfTrack: Bool = false

    // User Preferences (Hardware Volume & Live Activity)
    @Published private(set) var hardwareVolumeControlEnabled: Bool = true
    @Published private(set) var liveActivityEnabled: Bool = true
    @Published private(set) var isAppForeground: Bool = true
    let hardwareVolumeController = HardwareVolumeController()

    // Discovery & Connection
    @Published private(set) var connectionStatus: ConnectionStatus = .searching
    @Published private(set) var discoveredMacs: [DiscoveredMac] = []
    @Published private(set) var selectedMacID: String?
    @Published private(set) var savedManualHost: String = ""

    private static let manualHostDefaultsKey = "metoo.manualHost"
    private static let cachedStateDefaultsKey = "metoo.cachedPlayerState"
    private static let cachedPlaylistsDefaultsKey = "metoo.cachedPlaylists"
    private static let recommendationsModeDefaultsKey = "metoo.recommendationsMode"
    private static let hardwareVolumeDefaultsKey = "metoo.hardwareVolumeControlEnabled"
    private static let liveActivityDefaultsKey = "metoo.liveActivityEnabled"

    // UI Sheets & Feedback
    @Published var showDevicePicker = false
    @Published var showPlaylistsSheet = false
    @Published var showSearchSheet = false
    @Published var showMacPicker = false
    @Published var toastMessage: String?
    @Published var hapticPulse: Int = 0

    var isPlaying: Bool { playbackState == .playing }

    var connectedMacName: String? {
        if case .connected(let name) = connectionStatus {
            return name
        }
        return nil
    }

    var isExternalAirPlayActive: Bool {
        isStreamingToPhone || airPlayDevices.contains { $0.selected && $0.kind != "computer" }
    }

    var selectedAirPlayCount: Int {
        airPlayDevices.filter(\.selected).count
    }

    var isHardwareVolumeActive: Bool {
        isAppForeground && hardwareVolumeControlEnabled && !isStreamingToPhone && !isConnectingPhoneAudio && connectedMacName != nil
    }

    var hasActiveSleepTimer: Bool {
        sleepTimerEndOfTrack || (sleepTimerEndTimestamp.map { $0 > Date().timeIntervalSince1970 } ?? false)
    }

    var qualityBadgeText: String? {
        if isStreamingToPhone {
            return String(localized: "Este iPhone")
        }
        if let bitRate = trackBitRate, bitRate >= 700 {
            if let sr = trackSampleRate, sr > 48_000 {
                return "Hi-Res Lossless"
            }
            return "Lossless"
        }
        return connectedMacName
    }

    private let browser = BonjourBrowser()
    private let client = RemoteClient()
    private let audioReceiver = PhoneAudioReceiver()
    private var resolvedEndpoint: ResolvedEndpoint?
    private var cancellables = Set<AnyCancellable>()

    // In-memory LRU artwork cache keyed by track signature
    private let artworkMemoryCache = NSCache<NSString, UIImage>()
    private var displayedArtworkKey: String?
    private var artworkTask: Task<Void, Never>?

    // Search debounce task
    private var librarySearchTask: Task<Void, Never>?
    private var latestSearchQuery: String = ""
    private var toastClearTask: Task<Void, Never>?
    private var hasPreloadedPlaylistsThisSession = false

    // Optimistic state guards so stale in-flight packets never flicker controls
    private var optimisticPlaybackUntil: Date = .distantPast
    private var optimisticShuffleUntil: Date = .distantPast
    private var optimisticRepeatUntil: Date = .distantPast
    private var optimisticFavoriteUntil: Date = .distantPast
    private var optimisticRecommendationsUntil: Date = .distantPast
    private var optimisticSleepTimerUntil: Date = .distantPast
    private var optimisticQueueUntil: Date = .distantPast
    private var optimisticSeekUntil: Date = .distantPast
    private var pendingSeekPosition: Double?

    // Volume settling & throttling (prevents slider bounce-back and stutter)
    private var isUserDraggingVolume = false
    private var pendingConfirmedVolume: Int?
    private var optimisticVolumeUntil: Date = .distantPast
    private var lastVolumeSentAt: Date = .distantPast
    private var pendingVolumeWork: Task<Void, Never>?

    // Per-AirPlay-device independent volume settling & throttling
    private var draggingDeviceNames = Set<String>()
    private var pendingDeviceVolumes: [String: Int] = [:]
    private var optimisticDeviceVolumeUntil: [String: Date] = [:]
    private var lastDeviceVolumeSentAt: [String: Date] = [:]
    private var pendingDeviceVolumeWork: [String: Task<Void, Never>] = [:]
    private var liveActivityObserver: NSObjectProtocol?

    init() {
        artworkMemoryCache.countLimit = 40
        savedManualHost = UserDefaults.standard.string(forKey: Self.manualHostDefaultsKey) ?? ""
        recommendationsMode = UserDefaults.standard.bool(forKey: Self.recommendationsModeDefaultsKey)
        if UserDefaults.standard.object(forKey: Self.hardwareVolumeDefaultsKey) != nil {
            hardwareVolumeControlEnabled = UserDefaults.standard.bool(forKey: Self.hardwareVolumeDefaultsKey)
        }
        if UserDefaults.standard.object(forKey: Self.liveActivityDefaultsKey) != nil {
            liveActivityEnabled = UserDefaults.standard.bool(forKey: Self.liveActivityDefaultsKey)
        }
        restoreCachedSessionState()
        setupBindings()
        setupHardwareVolume()
        setupLiveActivityObserver()
        browser.start()
        if !savedManualHost.isEmpty {
            connectManual(host: savedManualHost, announce: false)
        }
    }

    deinit {
        if let observer = liveActivityObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupHardwareVolume() {
        hardwareVolumeController.onVolumeStep = { [weak self] delta in
            guard let self else { return }
            let target = max(0, min(100, (self.volume + delta).rounded()))
            self.hapticPulse += 1
            self.updateVolume(target, isFinal: true)
        }
    }

    private func setupLiveActivityObserver() {
        LiveActivityCommandDispatcher.inProcessHandler = { [weak self] action in
            guard let self, case .connected = self.connectionStatus else { return false }
            switch action {
            case .playPause:
                self.togglePlayPause()
            case .next:
                self.sendAction(.next)
            case .previous:
                self.sendAction(.previous)
            case .toggleFavorite:
                self.toggleFavorite()
            case .togglePlaybackMode:
                self.toggleRecommendationsMode()
            }
            return true
        }
    }

    // MARK: - Lifecycle

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isAppForeground = true
            browser.start()
            if connectionStatus == .disconnected {
                reconnect()
            } else if resolvedEndpoint == nil, !savedManualHost.isEmpty {
                connectManual(host: savedManualHost, announce: false)
            } else {
                client.resumeFromBackground()
            }
        case .background:
            isAppForeground = false
            // Keep socket warm for 15s on quick app switches; keep indefinitely if streaming audio to iPhone
            if !isStreamingToPhone && !isConnectingPhoneAudio {
                client.pauseForBackground(graceDelay: 15.0)
                browser.stop()
            }
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    // MARK: - Time Interpolation

    func interpolatedPosition(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        if playbackState == .playing {
            let elapsed = max(0, date.timeIntervalSince1970 - baseTimestamp)
            return min(duration, max(0, basePosition + elapsed))
        }
        return min(duration, max(0, basePosition))
    }

    private func persistLiveActivityEndpoint(_ endpoint: ResolvedEndpoint) {
        UserDefaults.standard.set(endpoint.host, forKey: MetooLiveActivityDefaults.lastHostKey)
        UserDefaults.standard.set(Int(endpoint.artworkPort), forKey: MetooLiveActivityDefaults.lastArtworkPortKey)
    }

    // MARK: - Mac Connection

    func selectMac(_ mac: DiscoveredMac) {
        selectedMacID = mac.id
        browser.resolve(mac) { [weak self] resolved in
            guard let self, let resolved else { return }
            self.resolvedEndpoint = resolved
            self.persistLiveActivityEndpoint(resolved)
            self.client.connect(to: resolved)
        }
    }

    func connectManual(host rawInput: String, announce: Bool = true) {
        guard let parsed = Self.parseManualHost(rawInput) else { return }
        let savedString = parsed.wsPort == LiquidServiceConstants.defaultWebSocketPort
            ? parsed.host
            : "\(parsed.host):\(parsed.wsPort)"

        savedManualHost = savedString
        UserDefaults.standard.set(savedString, forKey: Self.manualHostDefaultsKey)
        selectedMacID = "manual:\(savedString)"

        let endpoint = ResolvedEndpoint(
            macName: parsed.host,
            host: parsed.host,
            webSocketPort: parsed.wsPort,
            artworkPort: LiquidServiceConstants.defaultArtworkPort
        )
        resolvedEndpoint = endpoint
        persistLiveActivityEndpoint(endpoint)
        client.connect(to: endpoint)

        if announce {
            hapticPulse += 1
            showToast(String(localized: "Conectando a \(parsed.host)…"))
        }
    }

    func clearManualHost() {
        savedManualHost = ""
        UserDefaults.standard.removeObject(forKey: Self.manualHostDefaultsKey)
        if let selectedMacID, selectedMacID.hasPrefix("manual:") {
            self.selectedMacID = nil
            resolvedEndpoint = nil
            client.disconnect()
            if let first = discoveredMacs.first {
                selectMac(first)
            } else {
                browser.stop()
                browser.start()
            }
        }
    }

    func reconnect() {
        if let selectedMacID, selectedMacID.hasPrefix("manual:"), !savedManualHost.isEmpty {
            connectManual(host: savedManualHost, announce: false)
        } else if let mac = discoveredMacs.first(where: { $0.id == selectedMacID }) ?? discoveredMacs.first {
            selectMac(mac)
        } else if !savedManualHost.isEmpty {
            connectManual(host: savedManualHost, announce: false)
        } else {
            browser.stop()
            browser.start()
        }
    }

    private static func parseManualHost(_ input: String) -> (host: String, wsPort: UInt16)? {
        var cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        for scheme in ["ws://", "wss://", "http://", "https://"] {
            if cleaned.lowercased().hasPrefix(scheme) {
                cleaned = String(cleaned.dropFirst(scheme.count))
                break
            }
        }
        if let slashIdx = cleaned.firstIndex(of: "/") {
            cleaned = String(cleaned[..<slashIdx])
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // Support optional host:port (ignoring raw IPv6 literals with multiple colons)
        let colonCount = cleaned.filter { $0 == ":" }.count
        if colonCount == 1, let colonIdx = cleaned.lastIndex(of: ":") {
            let hostPart = String(cleaned[..<colonIdx])
            let portPart = String(cleaned[cleaned.index(after: colonIdx)...])
            if !hostPart.isEmpty, let port = UInt16(portPart) {
                return (hostPart, port)
            }
        }

        return (cleaned, LiquidServiceConstants.defaultWebSocketPort)
    }

    // MARK: - Optimistic Playback Commands

    func togglePlayPause() {
        hapticPulse += 1
        let now = Date()
        let pos = interpolatedPosition(at: now)
        basePosition = pos
        baseTimestamp = now.timeIntervalSince1970
        playbackState = (playbackState == .playing) ? .paused : .playing
        // Hold optimistic state for up to 950ms until Mac confirms matching state (clears immediately on match)
        optimisticPlaybackUntil = now.addingTimeInterval(0.95)
        client.send(.playpause)
        syncNowPlayingCenter()
    }

    func playExplicit() {
        guard !isPlaying else { return }
        hapticPulse += 1
        let now = Date()
        basePosition = interpolatedPosition(at: now)
        baseTimestamp = now.timeIntervalSince1970
        playbackState = .playing
        optimisticPlaybackUntil = now.addingTimeInterval(0.95)
        client.send(.play)
        syncNowPlayingCenter()
    }

    func pauseExplicit() {
        guard isPlaying else { return }
        hapticPulse += 1
        let now = Date()
        basePosition = interpolatedPosition(at: now)
        baseTimestamp = now.timeIntervalSince1970
        playbackState = .paused
        optimisticPlaybackUntil = now.addingTimeInterval(0.95)
        client.send(.pause)
        syncNowPlayingCenter()
    }

    func toggleRecommendationsMode() {
        setRecommendationsMode(!recommendationsMode)
    }

    func setRecommendationsMode(_ enabled: Bool) {
        hapticPulse += 1
        recommendationsMode = enabled
        UserDefaults.standard.set(enabled, forKey: Self.recommendationsModeDefaultsKey)
        optimisticRecommendationsUntil = Date().addingTimeInterval(1.0)
        client.send(.setPlaybackMode(enabled ? .recommendations : .playlist))
        syncLiveActivity()
        showToast(
            enabled
                ? String(localized: "Al elegir canción: Recomendaciones")
                : String(localized: "Al elegir canción: Seguir playlist")
        )
    }

    func toggleHardwareVolumeControl() {
        hapticPulse += 1
        hardwareVolumeControlEnabled.toggle()
        UserDefaults.standard.set(hardwareVolumeControlEnabled, forKey: Self.hardwareVolumeDefaultsKey)
        showToast(
            hardwareVolumeControlEnabled
                ? String(localized: "Botones de volumen: Activados")
                : String(localized: "Botones de volumen: Desactivados")
        )
    }

    func toggleLiveActivity() {
        hapticPulse += 1
        liveActivityEnabled.toggle()
        UserDefaults.standard.set(liveActivityEnabled, forKey: Self.liveActivityDefaultsKey)
        syncLiveActivity()
        showToast(
            liveActivityEnabled
                ? String(localized: "Live Activity: Activada")
                : String(localized: "Live Activity: Desactivada")
        )
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int) {
        hapticPulse += 1
        sleepTimerEndOfTrack = false
        sleepTimerEndTimestamp = Date().timeIntervalSince1970 + TimeInterval(minutes * 60)
        optimisticSleepTimerUntil = Date().addingTimeInterval(1.2)
        client.send(.setSleepTimer(minutes: minutes, endOfTrack: false))
        showToast(String(localized: "Temporizador: \(minutes) min"))
    }

    func setSleepTimerEndOfTrack() {
        hapticPulse += 1
        sleepTimerEndTimestamp = nil
        sleepTimerEndOfTrack = true
        optimisticSleepTimerUntil = Date().addingTimeInterval(1.2)
        client.send(.setSleepTimer(minutes: nil, endOfTrack: true))
        showToast(String(localized: "Se pausará al terminar la canción"))
    }

    func cancelSleepTimer() {
        hapticPulse += 1
        sleepTimerEndTimestamp = nil
        sleepTimerEndOfTrack = false
        optimisticSleepTimerUntil = Date().addingTimeInterval(1.2)
        client.send(.setSleepTimer(minutes: 0, endOfTrack: false))
        showToast(String(localized: "Temporizador cancelado"))
    }

    func toggleShuffle() {
        hapticPulse += 1
        shuffleEnabled.toggle()
        optimisticShuffleUntil = Date().addingTimeInterval(0.6)
        client.send(.toggleShuffle)
    }

    func cycleRepeat() {
        hapticPulse += 1
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        optimisticRepeatUntil = Date().addingTimeInterval(0.6)
        client.send(.cycleRepeat)
    }

    func toggleFavorite() {
        hapticPulse += 1
        isFavorited.toggle()
        optimisticFavoriteUntil = Date().addingTimeInterval(1.2)
        client.send(.setFavorite(isFavorited))
        syncLiveActivity()
    }

    func sendAction(_ action: RemoteCommand) {
        hapticPulse += 1
        client.send(action)
    }

    func seek(to position: Double) {
        hapticPulse += 1
        let now = Date()
        basePosition = position
        baseTimestamp = now.timeIntervalSince1970
        pendingSeekPosition = position
        optimisticSeekUntil = now.addingTimeInterval(0.9)
        client.send(.seek(position: position))
        syncNowPlayingCenter()
    }

    func beginVolumeDrag() {
        isUserDraggingVolume = true
        pendingVolumeWork?.cancel()
        pendingVolumeWork = nil
    }

    func cancelVolumeDrag() {
        isUserDraggingVolume = false
        pendingVolumeWork?.cancel()
        pendingVolumeWork = nil
    }

    func updateVolume(_ newVolume: Double, isFinal: Bool = false) {
        let clamped = max(0, min(100, newVolume))
        let roundedTarget = Int(clamped.rounded())
        volume = clamped
        pendingConfirmedVolume = roundedTarget
        optimisticVolumeUntil = Date().addingTimeInterval(1.6)

        if isFinal {
            isUserDraggingVolume = false
            pendingVolumeWork?.cancel()
            pendingVolumeWork = nil
            lastVolumeSentAt = Date()
            client.send(.setVolume(roundedTarget))
            return
        }

        isUserDraggingVolume = true
        let now = Date()
        if now.timeIntervalSince(lastVolumeSentAt) >= 0.085 {
            pendingVolumeWork?.cancel()
            pendingVolumeWork = nil
            lastVolumeSentAt = now
            client.send(.setVolume(roundedTarget))
        } else {
            pendingVolumeWork?.cancel()
            pendingVolumeWork = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 85_000_000)
                guard !Task.isCancelled, let self else { return }
                let latest = Int(self.volume.rounded())
                self.pendingConfirmedVolume = latest
                self.optimisticVolumeUntil = Date().addingTimeInterval(1.6)
                self.lastVolumeSentAt = Date()
                self.client.send(.setVolume(latest))
            }
        }
    }

    func togglePhoneAudioStreaming() {
        if isStreamingToPhone || isConnectingPhoneAudio {
            disablePhoneAudio()
        } else {
            enablePhoneAudio()
        }
    }

    func enablePhoneAudio() {
        guard let endpoint = resolvedEndpoint else { return }
        hapticPulse += 1
        // Synchronously suspend hardware-volume interception before AVAudioSession switches to .playback
        hardwareVolumeController.setActive(false, restoreSystemVolume: false)
        audioReceiver.start(host: endpoint.host, port: endpoint.artworkPort)
    }

    func disablePhoneAudio() {
        hapticPulse += 1
        audioReceiver.stop()
    }

    func selectAirPlayDevice(_ device: AirPlayDevicePayload) {
        hapticPulse += 1
        if isStreamingToPhone || isConnectingPhoneAudio {
            audioReceiver.stop()
        }
        activeDeviceName = device.name
        airPlayDevices = airPlayDevices.map {
            AirPlayDevicePayload(
                id: $0.id,
                name: $0.name,
                selected: $0.name == device.name,
                kind: $0.kind,
                available: $0.available,
                volume: $0.volume
            )
        }
        client.send(.selectAirPlayDevice(named: device.name))
    }

    func toggleAirPlayDevice(_ device: AirPlayDevicePayload) {
        hapticPulse += 1
        if isStreamingToPhone || isConnectingPhoneAudio {
            audioReceiver.stop()
            selectAirPlayDevice(device)
            return
        }

        let currentSelectedCount = airPlayDevices.filter(\.selected).count
        if device.selected && currentSelectedCount <= 1 {
            // Keep at least one output active
            return
        }

        let nextSelected = !device.selected
        airPlayDevices = airPlayDevices.map {
            guard $0.name == device.name else { return $0 }
            return AirPlayDevicePayload(
                id: $0.id,
                name: $0.name,
                selected: nextSelected,
                kind: $0.kind,
                available: $0.available,
                volume: $0.volume
            )
        }
        if let firstSelected = airPlayDevices.first(where: { $0.selected }) {
            activeDeviceName = firstSelected.name
        }
        client.send(.toggleAirPlayDevice(named: device.name))
    }

    func displayedVolume(for device: AirPlayDevicePayload) -> Double {
        if let local = deviceVolumes[device.name] {
            return local
        }
        if let devVol = device.volume {
            return Double(devVol)
        }
        return volume
    }

    func beginDeviceVolumeDrag(deviceName: String) {
        draggingDeviceNames.insert(deviceName)
        pendingDeviceVolumeWork[deviceName]?.cancel()
        pendingDeviceVolumeWork.removeValue(forKey: deviceName)
    }

    func cancelAllDeviceVolumeDrags() {
        draggingDeviceNames.removeAll()
        for task in pendingDeviceVolumeWork.values {
            task.cancel()
        }
        pendingDeviceVolumeWork.removeAll()
    }

    func updateAirPlayDeviceVolume(deviceName: String, volume newVolume: Double, isFinal: Bool = false) {
        let clamped = max(0, min(100, newVolume))
        let roundedTarget = Int(clamped.rounded())
        deviceVolumes[deviceName] = clamped
        pendingDeviceVolumes[deviceName] = roundedTarget
        optimisticDeviceVolumeUntil[deviceName] = Date().addingTimeInterval(1.6)

        if isFinal {
            draggingDeviceNames.remove(deviceName)
            pendingDeviceVolumeWork[deviceName]?.cancel()
            pendingDeviceVolumeWork.removeValue(forKey: deviceName)
            lastDeviceVolumeSentAt[deviceName] = Date()
            client.send(.setAirPlayDeviceVolume(named: deviceName, volume: roundedTarget))
            return
        }

        draggingDeviceNames.insert(deviceName)
        let now = Date()
        let lastSent = lastDeviceVolumeSentAt[deviceName] ?? .distantPast
        if now.timeIntervalSince(lastSent) >= 0.085 {
            pendingDeviceVolumeWork[deviceName]?.cancel()
            pendingDeviceVolumeWork.removeValue(forKey: deviceName)
            lastDeviceVolumeSentAt[deviceName] = now
            client.send(.setAirPlayDeviceVolume(named: deviceName, volume: roundedTarget))
        } else {
            pendingDeviceVolumeWork[deviceName]?.cancel()
            pendingDeviceVolumeWork[deviceName] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 85_000_000)
                guard !Task.isCancelled, let self else { return }
                let latest = Int((self.deviceVolumes[deviceName] ?? clamped).rounded())
                self.pendingDeviceVolumes[deviceName] = latest
                self.optimisticDeviceVolumeUntil[deviceName] = Date().addingTimeInterval(1.6)
                self.lastDeviceVolumeSentAt[deviceName] = Date()
                self.client.send(.setAirPlayDeviceVolume(named: deviceName, volume: latest))
            }
        }
    }

    func loadPlaylists() {
        client.send(.fetchPlaylists)
    }

    func loadPlaylistTracks(for playlistID: String, force: Bool = false) {
        if !force, let cached = playlistTracksByID[playlistID], !cached.isEmpty {
            return
        }
        loadingPlaylistID = playlistID
        client.send(.fetchPlaylistTracks(playlistId: playlistID))
    }

    func playPlaylist(_ playlist: PlaylistPayload) {
        hapticPulse += 1
        client.send(.playPlaylist(id: playlist.id))
        showPlaylistsSheet = false
    }

    func playTrack(_ track: QueueTrackPayload, fromPlaylistID playlistID: String? = nil) {
        hapticPulse += 1
        let mode: TrackPlaybackMode = recommendationsMode ? .recommendations : .playlist
        client.send(.playTrack(id: track.id, playlistId: playlistID, playMode: mode))
    }

    func playAlbum(name: String, artist: String?) {
        hapticPulse += 1
        client.send(.playAlbum(name: name, artist: artist))
        showToast(String(localized: "Reproduciendo álbum · \(name)"))
    }

    func playArtist(name: String) {
        hapticPulse += 1
        client.send(.playArtist(name: name))
        showToast(String(localized: "Reproduciendo · \(name)"))
    }

    func removeQueueItem(at index: Int) {
        guard index >= 0, index < queueTracks.count else { return }
        let minEditable = queueTracks.firstIndex(where: { $0.isCurrent }).map { $0 + 1 } ?? 0
        guard index >= minEditable else { return }
        let target = queueTracks[index]
        hapticPulse += 1
        optimisticQueueUntil = Date().addingTimeInterval(0.9)
        queueTracks.remove(at: index)
        client.send(.removeFromQueue(trackId: target.id, queueIndex: index))
    }

    func moveQueueItem(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let fromIdx = source.first, fromIdx >= 0, fromIdx < queueTracks.count else { return }
        let minAllowedDest = queueTracks.firstIndex(where: { $0.isCurrent }).map { $0 + 1 } ?? 0
        guard fromIdx >= minAllowedDest else { return }

        let rawDest = max(minAllowedDest, min(queueTracks.count, destination))
        let finalIndex = rawDest > fromIdx ? rawDest - 1 : rawDest
        guard finalIndex >= minAllowedDest, finalIndex < queueTracks.count, finalIndex != fromIdx else { return }

        hapticPulse += 1
        optimisticQueueUntil = Date().addingTimeInterval(0.9)
        let item = queueTracks.remove(at: fromIdx)
        queueTracks.insert(item, at: finalIndex)
        client.send(.moveQueueItem(fromIndex: fromIdx, toIndex: finalIndex))
    }

    func enqueueNext(_ track: QueueTrackPayload) {
        hapticPulse += 1
        client.send(.enqueueNext(trackId: track.id))
        showToast(String(localized: "Se reproducirá a continuación"))
    }

    func enqueueLast(_ track: QueueTrackPayload) {
        hapticPulse += 1
        client.send(.enqueueLast(trackId: track.id))
        showToast(String(localized: "Agregada al final de la cola"))
    }

    func clearQueue() {
        hapticPulse += 1
        client.send(.clearQueue)
        showToast(String(localized: "Cola borrada"))
    }

    func showToast(_ message: String) {
        toastClearTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            toastMessage = message
        }
        toastClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toastMessage = nil
            }
        }
    }

    // MARK: - Instant Library Search (RAM-indexed on Mac)

    func searchLibraryDebounced(query: String) {
        librarySearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        latestSearchQuery = trimmed
        guard !trimmed.isEmpty else {
            isSearchingLibrary = false
            librarySearchResults = []
            return
        }
        isSearchingLibrary = true
        librarySearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 55_000_000)
            guard !Task.isCancelled, let self else { return }
            self.client.send(.searchLibrary(query: trimmed))
        }
    }

    // MARK: - Bindings & State Handling

    private func setupBindings() {
        browser.$discoveredMacs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] macs in
                guard let self else { return }
                self.discoveredMacs = macs
                if self.selectedMacID == nil, self.savedManualHost.isEmpty, let first = macs.first {
                    self.selectMac(first)
                } else if let selectedID = self.selectedMacID,
                          !selectedID.hasPrefix("manual:"),
                          let refreshed = macs.first(where: { $0.id == selectedID }),
                          self.resolvedEndpoint == nil {
                    self.selectMac(refreshed)
                }
            }
            .store(in: &cancellables)

        client.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                self.connectionStatus = status
                if case .connected = status, !self.hasPreloadedPlaylistsThisSession {
                    self.hasPreloadedPlaylistsThisSession = true
                    self.loadPlaylists()
                }
            }
            .store(in: &cancellables)

        client.onConnectionDropped = { [weak self] in
            guard let self else { return }
            self.resolvedEndpoint = nil
            if let selectedID = self.selectedMacID, selectedID.hasPrefix("manual:") {
                self.connectionStatus = .disconnected
            } else if let current = self.discoveredMacs.first(where: { $0.id == self.selectedMacID }) ?? self.discoveredMacs.first {
                self.selectMac(current)
            } else if !self.savedManualHost.isEmpty {
                self.connectionStatus = .disconnected
            }
        }

        client.onEnvelopeReceived = { [weak self] envelope in
            self?.handleEnvelope(envelope)
        }

        audioReceiver.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in
                self?.isStreamingToPhone = active
                self?.syncLiveActivity()
                if active {
                    self?.syncNowPlayingCenter()
                }
            }
            .store(in: &cancellables)

        audioReceiver.$isConnecting
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connecting in
                self?.isConnectingPhoneAudio = connecting
                self?.syncLiveActivity()
            }
            .store(in: &cancellables)

        audioReceiver.onRemoteCommand = { [weak self] action in
            Task { @MainActor in
                guard let self else { return }
                switch action {
                case "playpause":
                    self.togglePlayPause()
                case "play":
                    self.playExplicit()
                case "pause":
                    self.pauseExplicit()
                case "next":
                    self.sendAction(.next)
                case "previous":
                    self.sendAction(.previous)
                default:
                    break
                }
            }
        }

        audioReceiver.onSeekCommand = { [weak self] position in
            Task { @MainActor in
                self?.seek(to: position)
            }
        }
    }

    private func handleEnvelope(_ envelope: ServerEnvelope) {
        switch envelope.type {
        case "state_update":
            if let data = envelope.data {
                applyPlayerState(data)
            }
        case "playlists_response":
            let incoming = envelope.playlists ?? []
            playlists = incoming
            persistPlaylistsCache(incoming)
        case "playlist_tracks_response":
            if let plID = envelope.playlistId {
                playlistTracksByID[plID] = envelope.playlistTracks ?? []
                if loadingPlaylistID == plID {
                    loadingPlaylistID = nil
                }
            }
        case "search_response":
            if let q = envelope.searchQuery,
               q.trimmingCharacters(in: .whitespacesAndNewlines) != latestSearchQuery {
                return
            }
            isSearchingLibrary = false
            librarySearchResults = envelope.searchResults ?? []
        default:
            break
        }
    }

    private func applyPlayerState(_ state: PlayerStateData) {
        let now = Date()

        let canApplyPosition: Bool
        if let targetPos = pendingSeekPosition, now < optimisticSeekUntil {
            if abs(state.position - targetPos) <= 2.5 {
                pendingSeekPosition = nil
                optimisticSeekUntil = .distantPast
                canApplyPosition = true
            } else {
                canApplyPosition = false
            }
        } else {
            pendingSeekPosition = nil
            canApplyPosition = true
        }

        if state.playbackState == playbackState {
            optimisticPlaybackUntil = .distantPast
            playbackState = state.playbackState
            if canApplyPosition {
                basePosition = state.position
                baseTimestamp = state.timestamp
            }
        } else if now >= optimisticPlaybackUntil {
            playbackState = state.playbackState
            if canApplyPosition {
                basePosition = state.position
                baseTimestamp = state.timestamp
            }
        }

        // Prevent volume slider bounce-back: ignore intermediate/stale packets while dragging or settling
        if !isUserDraggingVolume {
            if let targetVol = pendingConfirmedVolume {
                if abs(state.volume - targetVol) <= 1 {
                    pendingConfirmedVolume = nil
                    optimisticVolumeUntil = .distantPast
                    volume = Double(state.volume)
                } else if now >= optimisticVolumeUntil {
                    pendingConfirmedVolume = nil
                    volume = Double(state.volume)
                }
            } else {
                volume = Double(state.volume)
            }
        }

        if let incomingRec = state.recommendationsMode {
            if incomingRec == recommendationsMode {
                optimisticRecommendationsUntil = .distantPast
            } else if now >= optimisticRecommendationsUntil {
                recommendationsMode = incomingRec
                UserDefaults.standard.set(incomingRec, forKey: Self.recommendationsModeDefaultsKey)
            }
        }

        if let incomingShuffle = state.shuffleEnabled {
            if incomingShuffle == shuffleEnabled {
                optimisticShuffleUntil = .distantPast
            } else if now >= optimisticShuffleUntil {
                shuffleEnabled = incomingShuffle
            }
        }

        if let incomingRepeat = state.repeatMode {
            if incomingRepeat == repeatMode {
                optimisticRepeatUntil = .distantPast
            } else if now >= optimisticRepeatUntil {
                repeatMode = incomingRepeat
            }
        }

        duration = state.duration
        activeDeviceName = state.currentDevice
        airPlayDevices = state.airPlayDevices
        for device in state.airPlayDevices {
            guard let incomingVol = device.volume else { continue }
            if draggingDeviceNames.contains(device.name) { continue }
            if let pending = pendingDeviceVolumes[device.name] {
                let until = optimisticDeviceVolumeUntil[device.name] ?? .distantPast
                if abs(incomingVol - pending) <= 1 || now >= until {
                    pendingDeviceVolumes.removeValue(forKey: device.name)
                    optimisticDeviceVolumeUntil.removeValue(forKey: device.name)
                    deviceVolumes[device.name] = Double(incomingVol)
                }
            } else {
                deviceVolumes[device.name] = Double(incomingVol)
            }
        }
        currentPlaylistName = state.currentPlaylistName
        currentPlaylistId = state.currentPlaylistId
        let incomingQueue = state.queue ?? []
        if incomingQueue == queueTracks || now >= optimisticQueueUntil {
            optimisticQueueUntil = .distantPast
            queueTracks = incomingQueue
        }
        let incomingSleepEnd = state.sleepTimerEndTimestamp
        let incomingSleepEOT = state.sleepTimerEndOfTrack ?? false
        if (incomingSleepEnd == sleepTimerEndTimestamp && incomingSleepEOT == sleepTimerEndOfTrack) || now >= optimisticSleepTimerUntil {
            optimisticSleepTimerUntil = .distantPast
            sleepTimerEndTimestamp = incomingSleepEnd
            sleepTimerEndOfTrack = incomingSleepEOT
        }

        if let track = state.track {
            let newArtworkKey = artworkKey(for: track)
            let trackChanged = (trackID != track.id || trackName != track.name || artistName != track.artist)
            trackID = track.id
            trackName = track.name
            artistName = track.artist
            albumName = track.album
            trackSampleRate = track.sampleRate
            trackBitRate = track.bitRate

            let incomingFav = track.favorited ?? false
            if incomingFav == isFavorited {
                optimisticFavoriteUntil = .distantPast
            } else if now >= optimisticFavoriteUntil || trackChanged {
                isFavorited = incomingFav
            }

            if trackChanged || displayedArtworkKey != newArtworkKey || currentArtwork == nil {
                fetchArtwork(for: track, key: newArtworkKey)
            }
        } else {
            trackID = nil
            trackName = String(localized: "Sin reproducción")
            artistName = String(localized: "Elige una canción o playlist")
            albumName = ""
            isFavorited = false
            trackSampleRate = nil
            trackBitRate = nil
            currentArtwork = nil
            displayedArtworkKey = nil
        }

        persistPlayerStateCache(state)
        syncNowPlayingCenter()
        syncLiveActivity()
    }

    // MARK: - Instant Launch Disk Cache

    private static var lastArtworkDiskURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("metoo_last_artwork.jpg")
    }

    private func restoreCachedSessionState() {
        if let playlistsData = UserDefaults.standard.data(forKey: Self.cachedPlaylistsDefaultsKey),
           let decodedPlaylists = try? JSONDecoder().decode([PlaylistPayload].self, from: playlistsData) {
            playlists = decodedPlaylists
        }

        guard let data = UserDefaults.standard.data(forKey: Self.cachedStateDefaultsKey),
              let state = try? JSONDecoder().decode(PlayerStateData.self, from: data),
              let track = state.track else {
            return
        }

        trackID = track.id
        trackName = track.name
        artistName = track.artist
        albumName = track.album
        duration = state.duration
        basePosition = state.position
        baseTimestamp = state.timestamp
        playbackState = .paused // Show paused until live WebSocket confirms current state
        volume = Double(state.volume)
        isFavorited = track.favorited ?? false
        trackSampleRate = track.sampleRate
        trackBitRate = track.bitRate
        shuffleEnabled = state.shuffleEnabled ?? false
        repeatMode = state.repeatMode ?? .off
        activeDeviceName = state.currentDevice
        airPlayDevices = state.airPlayDevices
        currentPlaylistName = state.currentPlaylistName
        currentPlaylistId = state.currentPlaylistId
        queueTracks = state.queue ?? []

        if let artURL = Self.lastArtworkDiskURL,
           let artData = try? Data(contentsOf: artURL),
           let image = UIImage(data: artData) {
            let key = artworkKey(for: track)
            artworkMemoryCache.setObject(image, forKey: key as NSString)
            displayedArtworkKey = key
            currentArtwork = image
            Task { [weak self] in
                let colors = await Self.extractAmbientColors(from: image)
                self?.primaryGlowColor = colors.primary
                self?.secondaryGlowColor = colors.secondary
                self?.primaryGlowRGB = colors.primaryRGB
            }
        }
    }

    private func persistPlayerStateCache(_ state: PlayerStateData) {
        if let encoded = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(encoded, forKey: Self.cachedStateDefaultsKey)
        }
    }

    private func persistPlaylistsCache(_ list: [PlaylistPayload]) {
        if let encoded = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(encoded, forKey: Self.cachedPlaylistsDefaultsKey)
        }
    }

    private func persistArtworkToDisk(_ image: UIImage) {
        guard let url = Self.lastArtworkDiskURL else { return }
        DispatchQueue.global(qos: .utility).async {
            if let jpeg = image.jpegData(compressionQuality: 0.78) {
                try? jpeg.write(to: url, options: .atomic)
            }
        }
    }

    private func syncNowPlayingCenter() {
        syncLiveActivity()
        guard isStreamingToPhone else { return }
        audioReceiver.updateNowPlayingInfo(
            title: trackName,
            artist: artistName,
            album: albumName,
            duration: duration,
            position: interpolatedPosition(at: Date()),
            isPlaying: isPlaying,
            artwork: currentArtwork
        )
    }

    private func syncLiveActivity() {
        // When streaming live audio to this iPhone, iOS already displays the native Now Playing
        // Dynamic Island; end our custom Live Activity so the two islands never duplicate.
        let shouldShowCustomActivity = liveActivityEnabled && !isStreamingToPhone && !isConnectingPhoneAudio
        // Keep the Live Activity alive while WebSocket is gracefully paused in background (.paused)
        let connectionAllowsActivity: Bool
        switch connectionStatus {
        case .connected, .paused:
            connectionAllowsActivity = true
        default:
            connectionAllowsActivity = false
        }
        // Only pass artwork when displayedArtworkKey actually belongs to the current trackID
        // so the previous track's cover is never briefly cached under the new track's ID.
        let verifiedArtwork: UIImage?
        if let tid = trackID, let key = displayedArtworkKey, key.hasPrefix("\(tid)|") {
            verifiedArtwork = currentArtwork
        } else {
            verifiedArtwork = nil
        }
        MetooLiveActivityManager.shared.update(
            enabled: shouldShowCustomActivity,
            isConnected: connectionAllowsActivity,
            macName: connectedMacName ?? resolvedEndpoint?.macName ?? "Mac",
            trackID: trackID,
            trackName: trackName,
            artistName: artistName,
            isPlaying: isPlaying,
            isFavorited: isFavorited,
            recommendationsMode: recommendationsMode,
            position: interpolatedPosition(at: Date()),
            duration: duration,
            deviceName: activeDeviceName,
            accentRGB: primaryGlowRGB,
            artwork: verifiedArtwork
        )
    }

    // MARK: - Reliable Artwork Fetching (Connected IP + NSCache + Cover Fallback)

    private func artworkKey(for track: TrackPayload) -> String {
        "\(track.id)|\(track.name)|\(track.artist)|\(track.album)"
    }

    private func fetchArtwork(for track: TrackPayload, key: String) {
        if let cached = artworkMemoryCache.object(forKey: key as NSString) {
            if displayedArtworkKey != key || currentArtwork == nil {
                applyArtworkImage(cached, for: key)
            }
            return
        }

        let primaryURL = resolvedEndpoint?.artworkURL(for: track.id)
            ?? track.artworkUrl.flatMap(URL.init(string:))
            ?? resolvedEndpoint?.fallbackArtworkURL

        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let self else { return }

            if let url = primaryURL {
                let retryDelaysNs: [UInt64] = [0, 300_000_000]
                for delay in retryDelaysNs {
                    if delay > 0 {
                        try? await Task.sleep(nanoseconds: delay)
                    }
                    guard !Task.isCancelled, self.trackID == track.id else { return }

                    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
                    request.setValue("close", forHTTPHeaderField: "Connection")

                    if let (data, response) = try? await URLSession.shared.data(for: request),
                       let http = response as? HTTPURLResponse,
                       (200...299).contains(http.statusCode),
                       let image = UIImage(data: data) {
                        guard !Task.isCancelled, self.trackID == track.id else { return }
                        self.artworkMemoryCache.setObject(image, forKey: key as NSString)
                        self.applyArtworkImage(image, for: key)
                        return
                    }
                }
            }

            if let fallbackImage = await self.fetchCatalogArtworkFallback(for: track) {
                guard !Task.isCancelled, self.trackID == track.id else { return }
                self.artworkMemoryCache.setObject(fallbackImage, forKey: key as NSString)
                self.applyArtworkImage(fallbackImage, for: key)
                return
            }

            guard !Task.isCancelled, self.trackID == track.id else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                self.displayedArtworkKey = key
                self.currentArtwork = nil
            }
        }
    }

    private func fetchCatalogArtworkFallback(for track: TrackPayload) async -> UIImage? {
        let queryParts = [track.artist, track.album.isEmpty ? track.name : track.album]
            .filter { !$0.isEmpty }
        let term = queryParts.joined(separator: " ")
        guard !term.isEmpty else { return nil }

        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "3")
        ]
        guard let searchURL = components?.url else { return nil }

        do {
            let (data, _) = try await URLSession.shared.data(from: searchURL)
            let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
            guard let artStr = decoded.results.first?.artworkUrl100?
                .replacingOccurrences(of: "100x100bb", with: "600x600bb"),
                  let imgURL = URL(string: artStr) else {
                return nil
            }
            let (imgData, _) = try await URLSession.shared.data(from: imgURL)
            return UIImage(data: imgData)
        } catch {
            return nil
        }
    }

    private func applyArtworkImage(_ image: UIImage, for targetKey: String) {
        Task { [weak self] in
            let colors = await Self.extractAmbientColors(from: image)
            guard let self,
                  let currentTrackID = self.trackID,
                  targetKey.hasPrefix("\(currentTrackID)|") else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                self.displayedArtworkKey = targetKey
                self.currentArtwork = image
                self.primaryGlowColor = colors.primary
                self.secondaryGlowColor = colors.secondary
                self.primaryGlowRGB = colors.primaryRGB
            }
            self.persistArtworkToDisk(image)
            self.syncNowPlayingCenter()
        }
    }

    private nonisolated static func extractAmbientColors(from image: UIImage) async -> (primary: Color, secondary: Color, primaryRGB: (Double, Double, Double)) {
        guard let cgImage = image.cgImage else {
            return (Color(red: 0.22, green: 0.24, blue: 0.36), Color(red: 0.12, green: 0.12, blue: 0.18), (0.98, 0.24, 0.36))
        }

        let width = 8
        let height = 8
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        var pixelData = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixelData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (Color(red: 0.22, green: 0.24, blue: 0.36), Color(red: 0.12, green: 0.12, blue: 0.18), (0.98, 0.24, 0.36))
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var topR = 0.0, topG = 0.0, topB = 0.0, topCount = 0.0
        var botR = 0.0, botG = 0.0, botB = 0.0, botCount = 0.0

        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * bytesPerPixel
                let r = Double(pixelData[idx]) / 255.0
                let g = Double(pixelData[idx + 1]) / 255.0
                let b = Double(pixelData[idx + 2]) / 255.0

                if y < height / 2 {
                    topR += r; topG += g; topB += b; topCount += 1
                } else {
                    botR += r; botG += g; botB += b; botCount += 1
                }
            }
        }

        let pR = min(0.75, (topR / max(1, topCount)) * 0.88)
        let pG = min(0.75, (topG / max(1, topCount)) * 0.88)
        let pB = min(0.75, (topB / max(1, topCount)) * 0.88)

        let primary = Color(red: pR, green: pG, blue: pB)
        let secondary = Color(
            red: min(0.65, (botR / max(1, botCount)) * 0.78),
            green: min(0.65, (botG / max(1, botCount)) * 0.78),
            blue: min(0.65, (botB / max(1, botCount)) * 0.78)
        )
        return (primary, secondary, (max(0.25, pR * 1.25), max(0.25, pG * 1.25), max(0.25, pB * 1.25)))
    }
}
