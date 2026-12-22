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

    // AirPlay, Queue, Playlists, Search
    @Published private(set) var activeDeviceName: String = "Mac"
    @Published private(set) var airPlayDevices: [AirPlayDevicePayload] = []
    @Published private(set) var isStreamingToPhone = false
    @Published private(set) var isConnectingPhoneAudio = false
    @Published private(set) var currentPlaylistName: String?
    @Published private(set) var queueTracks: [QueueTrackPayload] = []
    @Published private(set) var playlists: [PlaylistPayload] = []
    @Published private(set) var librarySearchResults: [QueueTrackPayload] = []
    @Published private(set) var isSearchingLibrary = false

    // Discovery & Connection
    @Published private(set) var connectionStatus: ConnectionStatus = .searching
    @Published private(set) var discoveredMacs: [DiscoveredMac] = []
    @Published private(set) var selectedMacID: String?
    @Published private(set) var savedManualHost: String = ""

    private static let manualHostDefaultsKey = "metoo.manualHost"
    private static let cachedStateDefaultsKey = "metoo.cachedPlayerState"
    private static let cachedPlaylistsDefaultsKey = "metoo.cachedPlaylists"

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
    private let playlistThumbMemoryCache = NSCache<NSString, UIImage>()
    private var missingPlaylistThumbIDs = Set<String>()
    private var inFlightPlaylistThumbIDs = Set<String>()
    @Published private(set) var playlistThumbnails: [String: UIImage] = [:]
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
    private var optimisticVolumeUntil: Date = .distantPast

    // Volume throttling
    private var lastVolumeSentAt: Date = .distantPast
    private var pendingVolumeWork: Task<Void, Never>?

    init() {
        artworkMemoryCache.countLimit = 40
        playlistThumbMemoryCache.countLimit = 80
        savedManualHost = UserDefaults.standard.string(forKey: Self.manualHostDefaultsKey) ?? ""
        restoreCachedSessionState()
        setupBindings()
        browser.start()
        if !savedManualHost.isEmpty {
            connectManual(host: savedManualHost, announce: false)
        }
    }

    // MARK: - Lifecycle

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            browser.start()
            if resolvedEndpoint == nil, !savedManualHost.isEmpty {
                connectManual(host: savedManualHost, announce: false)
            } else {
                client.resumeFromBackground()
            }
        case .background:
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

    // MARK: - Mac Connection

    func selectMac(_ mac: DiscoveredMac) {
        selectedMacID = mac.id
        browser.resolve(mac) { [weak self] resolved in
            guard let self, let resolved else { return }
            self.resolvedEndpoint = resolved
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
        optimisticFavoriteUntil = Date().addingTimeInterval(0.6)
        client.send(.toggleFavorite)
    }

    func sendAction(_ action: RemoteCommand) {
        hapticPulse += 1
        client.send(action)
    }

    func seek(to position: Double) {
        hapticPulse += 1
        basePosition = position
        baseTimestamp = Date().timeIntervalSince1970
        client.send(.seek(position: position))
        syncNowPlayingCenter()
    }

    func updateVolume(_ newVolume: Double) {
        let clamped = max(0, min(100, newVolume))
        volume = clamped
        optimisticVolumeUntil = Date().addingTimeInterval(0.35)

        let now = Date()
        if now.timeIntervalSince(lastVolumeSentAt) >= 0.05 {
            lastVolumeSentAt = now
            client.send(.setVolume(Int(clamped.rounded())))
        } else {
            pendingVolumeWork?.cancel()
            pendingVolumeWork = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self else { return }
                self.lastVolumeSentAt = Date()
                self.client.send(.setVolume(Int(self.volume.rounded())))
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
                available: $0.available
            )
        }
        client.send(.selectAirPlayDevice(named: device.name))
    }

    func loadPlaylists() {
        missingPlaylistThumbIDs.removeAll()
        client.send(.fetchPlaylists)
    }

    // MARK: - Cached Playlist Thumbnails (RAM + Disk + Fast HTTP 160px JPEG)

    private static var playlistThumbCacheDir: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("metoo_playlist_thumbs_v2", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func playlistThumbDiskURL(for playlistID: String) -> URL? {
        let safeName = playlistID.replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
        return playlistThumbCacheDir?.appendingPathComponent("\(safeName).jpg")
    }

    func cachedPlaylistThumbnail(for playlistID: String) -> UIImage? {
        if let img = playlistThumbnails[playlistID] {
            return img
        }
        if let img = playlistThumbMemoryCache.object(forKey: playlistID as NSString) {
            return img
        }
        return nil
    }

    func loadPlaylistThumbnailIfNeeded(for playlistID: String) {
        if playlistThumbnails[playlistID] != nil
            || missingPlaylistThumbIDs.contains(playlistID)
            || inFlightPlaylistThumbIDs.contains(playlistID) {
            return
        }

        if let mem = playlistThumbMemoryCache.object(forKey: playlistID as NSString) {
            playlistThumbnails[playlistID] = mem
            return
        }

        inFlightPlaylistThumbIDs.insert(playlistID)
        let url = resolvedEndpoint?.playlistThumbnailURL(for: playlistID)
        let diskURL = Self.playlistThumbDiskURL(for: playlistID)

        Task { [weak self] in
            guard let self else { return }

            // 1. Try local disk cache immediately
            if let diskURL,
               let data = try? Data(contentsOf: diskURL),
               let diskImg = UIImage(data: data) {
                self.playlistThumbMemoryCache.setObject(diskImg, forKey: playlistID as NSString)
                self.playlistThumbnails[playlistID] = diskImg
                self.inFlightPlaylistThumbIDs.remove(playlistID)
                return
            }

            // 2. Fetch tiny 160px JPEG from Mac HTTP endpoint
            guard let url else {
                self.inFlightPlaylistThumbIDs.remove(playlistID)
                return
            }

            var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4.0)
            req.setValue("close", forHTTPHeaderField: "Connection")

            if let (data, response) = try? await URLSession.shared.data(for: req),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let image = UIImage(data: data) {
                self.playlistThumbMemoryCache.setObject(image, forKey: playlistID as NSString)
                self.playlistThumbnails[playlistID] = image
                if let diskURL {
                    DispatchQueue.global(qos: .utility).async {
                        try? data.write(to: diskURL, options: .atomic)
                    }
                }
            } else {
                self.missingPlaylistThumbIDs.insert(playlistID)
            }
            self.inFlightPlaylistThumbIDs.remove(playlistID)
        }
    }

    func playPlaylist(_ playlist: PlaylistPayload) {
        hapticPulse += 1
        client.send(.playPlaylist(id: playlist.id))
        showPlaylistsSheet = false
    }

    func playTrack(_ track: QueueTrackPayload) {
        hapticPulse += 1
        client.send(.playTrack(id: track.id))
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
                if active {
                    self?.syncNowPlayingCenter()
                }
            }
            .store(in: &cancellables)

        audioReceiver.$isConnecting
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connecting in
                self?.isConnectingPhoneAudio = connecting
            }
            .store(in: &cancellables)

        audioReceiver.onRemoteCommand = { [weak self] action in
            Task { @MainActor in
                guard let self else { return }
                switch action {
                case "playpause":
                    self.togglePlayPause()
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

        if state.playbackState == playbackState {
            optimisticPlaybackUntil = .distantPast
            playbackState = state.playbackState
            basePosition = state.position
            baseTimestamp = state.timestamp
        } else if now >= optimisticPlaybackUntil {
            playbackState = state.playbackState
            basePosition = state.position
            baseTimestamp = state.timestamp
        }

        if now >= optimisticVolumeUntil {
            volume = Double(state.volume)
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
        currentPlaylistName = state.currentPlaylistName
        queueTracks = state.queue ?? []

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
            }
            self.persistArtworkToDisk(image)
            self.syncNowPlayingCenter()
        }
    }

    private nonisolated static func extractAmbientColors(from image: UIImage) async -> (primary: Color, secondary: Color) {
        guard let cgImage = image.cgImage else {
            return (Color(red: 0.22, green: 0.24, blue: 0.36), Color(red: 0.12, green: 0.12, blue: 0.18))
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
            return (Color(red: 0.22, green: 0.24, blue: 0.36), Color(red: 0.12, green: 0.12, blue: 0.18))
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
        return (primary, secondary)
    }
}
