import Foundation
import Combine
import LiquidProtocol

final class MusicController: ObservableObject {
    static let shared = MusicController()

    @Published private(set) var latestState: PlayerStateData?
    @Published private(set) var isMusicRunning: Bool = false

    private let bridge = MusicBridgeClient()
    private let bridgeQueue = DispatchQueue(label: "com.dam.metoo.bridge.scripting", qos: .userInteractive)
    private let artworkLock = NSLock()

    private var cachedArtworkTrackID: String?
    private var cachedArtworkData: Data?

    // Cached slow-changing collections so play/pause/seek never stalls on 300+ AppleEvents
    private var cachedAirPlayDevices: [AirPlayDevicePayload] = []
    private var lastAirPlayFetchTime: Date = .distantPast
    private var cachedQueueContextKey: String?
    private var cachedContextQueue: [QueueTrackPayload] = []
    private var pendingSlowRefreshWork: DispatchWorkItem?
    private var lastCommandTimestamp: Date = .distantPast

    // Managed Up-Next queue (Play Next / Play Last from metoo iOS)
    private var userQueue: [QueueTrackPayload] = []
    private var trackLookupCache: [String: QueueTrackPayload] = [:]
    private var lastKnownTrackID: String?
    private var lastDequeuedTrackID: String?

    var onStateUpdated: ((PlayerStateData) -> Void)?
    var artworkPort: UInt16 = LiquidServiceConstants.defaultArtworkPort

    private init() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handlePlayerNotification(_:)),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil
        )
        refreshState(forceFullRefresh: true)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func handlePlayerNotification(_ notification: Notification) {
        let info = notification.userInfo
        bridgeQueue.async { [weak self] in
            guard let self else { return }
            let elapsed = Date().timeIntervalSince(self.lastCommandTimestamp)
            let notifState = (info?["Player State"] as? String)?.lowercased()
            let currentStateStr = self.latestState?.playbackState.rawValue
            if elapsed < 0.15, let notifState, notifState == currentStateStr {
                return
            }

            // If a song naturally transitioned while userQueue has tracks, play the next queued track!
            let snap = self.bridge.fetchFastSnapshot()
            if let newID = snap.trackID,
               let oldID = self.lastKnownTrackID,
               newID != oldID,
               newID != self.lastDequeuedTrackID,
               !self.userQueue.isEmpty {
                let nextUp = self.userQueue.removeFirst()
                self.lastDequeuedTrackID = nextUp.id
                self.lastKnownTrackID = nextUp.id
                self.bridge.playTrack(withID: nextUp.id)
                self.performFastBroadcast(forceAirPlayAndQueue: true)
                return
            }

            self.performFastBroadcast(forceAirPlayAndQueue: true)
        }
    }

    func refreshState(forceFullRefresh: Bool = false, completion: ((PlayerStateData) -> Void)? = nil) {
        bridgeQueue.async { [weak self] in
            self?.performFastBroadcast(forceAirPlayAndQueue: forceFullRefresh, completion: completion)
        }
    }

    func currentArtwork(
        requestedTrackID: String?,
        matchingETag clientETag: String?,
        completion: @escaping (ArtworkLookupResult) -> Void
    ) {
        artworkLock.lock()
        let cachedID = cachedArtworkTrackID
        let cachedData = cachedArtworkData
        artworkLock.unlock()

        if let cachedID,
           (requestedTrackID == nil || requestedTrackID == cachedID) {
            let quotedETag = "\"\(cachedID)\""
            if let clientETag, clientETag == quotedETag || clientETag == cachedID {
                completion(.notModified(etag: quotedETag))
                return
            }
            if let cachedData {
                completion(.found(data: cachedData, etag: quotedETag))
                return
            }
        }

        // Fetch fresh compressed artwork asynchronously on bridgeQueue (never blocks networkQueue)
        bridgeQueue.async { [weak self] in
            guard let self else {
                completion(.notFound)
                return
            }
            var nsID: NSString?
            let fetchedData = self.bridge.currentArtworkJPEGData(forTrackID: &nsID)
            let fetchedID = nsID as String?

            guard let trackID = fetchedID, let data = fetchedData, !data.isEmpty else {
                completion(.notFound)
                return
            }

            self.artworkLock.lock()
            self.cachedArtworkTrackID = trackID
            self.cachedArtworkData = data
            self.artworkLock.unlock()

            if let requestedTrackID, requestedTrackID != trackID {
                completion(.notFound)
                return
            }

            let quotedETag = "\"\(trackID)\""
            if let clientETag, clientETag == quotedETag || clientETag == trackID {
                completion(.notModified(etag: quotedETag))
                return
            }
            completion(.found(data: data, etag: quotedETag))
        }
    }

    func handleCommand(_ command: RemoteCommand, reply: @escaping (ServerEnvelope) -> Void) {
        bridgeQueue.async { [weak self] in
            guard let self else { return }
            self.lastCommandTimestamp = Date()

            var refreshDevices = false
            var refreshQueue = false
            var prePlayPauseState: PlaybackState?

            switch command.action {
            case "playpause":
                prePlayPauseState = self.latestState?.playbackState
                self.bridge.playPause()
            case "next":
                if !self.userQueue.isEmpty {
                    let nextUp = self.userQueue.removeFirst()
                    self.lastDequeuedTrackID = nextUp.id
                    self.lastKnownTrackID = nextUp.id
                    self.bridge.playTrack(withID: nextUp.id)
                } else {
                    self.bridge.nextTrack()
                }
                refreshQueue = true
            case "previous":
                self.bridge.previousTrack()
                refreshQueue = true
            case "setVolume":
                if let value = command.value {
                    self.bridge.setVolume(value)
                }
            case "seek":
                if let position = command.position {
                    self.bridge.seek(toPosition: position)
                }
            case "toggleShuffle":
                self.bridge.toggleShuffle()
                refreshQueue = true
            case "cycleRepeat":
                self.bridge.cycleRepeat()
            case "toggleFavorite":
                self.bridge.toggleFavorite()
            case "selectAirPlayDevice":
                if let name = command.deviceName {
                    self.bridge.selectAirPlayDeviceNamed(name)
                    refreshDevices = true
                }
            case "playPlaylist":
                if let playlistId = command.playlistId {
                    self.userQueue.removeAll()
                    self.bridge.playPlaylist(withID: playlistId)
                    refreshQueue = true
                }
            case "playTrack":
                if let trackId = command.trackId {
                    self.userQueue.removeAll { $0.id == trackId }
                    self.lastDequeuedTrackID = trackId
                    self.bridge.playTrack(withID: trackId)
                    refreshQueue = true
                }
            case "enqueueNext":
                if let trackId = command.trackId, let item = self.resolveTrackItem(trackId) {
                    self.userQueue.removeAll { $0.id == item.id }
                    self.userQueue.insert(item, at: 0)
                }
            case "enqueueLast":
                if let trackId = command.trackId, let item = self.resolveTrackItem(trackId) {
                    self.userQueue.removeAll { $0.id == item.id }
                    self.userQueue.append(item)
                }
            case "clearQueue":
                self.userQueue.removeAll()
            case "fetchPlaylists":
                let playlists = self.bridge.fetchPlaylists().map {
                    PlaylistPayload(
                        id: $0.playlistID,
                        name: $0.name,
                        trackCount: $0.trackCount,
                        duration: $0.duration
                    )
                }
                reply(.playlistsResponse(playlists))
                return
            case "searchLibrary":
                let query = command.query ?? ""
                let tracks = self.bridge.searchLibrary(withQuery: query, limit: 35).map {
                    QueueTrackPayload(
                        id: $0.trackID,
                        name: $0.name,
                        artist: $0.artist,
                        album: $0.album,
                        duration: $0.duration,
                        trackNumber: $0.trackNumber,
                        isCurrent: $0.isCurrent
                    )
                }
                for track in tracks {
                    self.trackLookupCache[track.id] = track
                }
                reply(.searchResponse(query: query, results: tracks))
                return
            default:
                break
            }

            if let oldState = prePlayPauseState {
                // Wait briefly (up to 150ms) for Music.app's audio engine to flip playerState
                // so we never broadcast a stale pre-toggle state that causes Play/Pause flicker.
                for _ in 0..<6 {
                    let check = self.bridge.fetchFastSnapshot()
                    if check.playbackState != oldState.rawValue {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.025)
                }
            }

            self.performFastBroadcast(forceAirPlayAndQueue: refreshDevices || refreshQueue)
        }
    }

    // MARK: - Fast Broadcast + Deferred Heavy Refresh

    private func performFastBroadcast(
        forceAirPlayAndQueue: Bool,
        completion: ((PlayerStateData) -> Void)? = nil
    ) {
        let snapshot = bridge.fetchFastSnapshot()
        let trackChanged = (snapshot.trackID != lastKnownTrackID)
        lastKnownTrackID = snapshot.trackID

        // Invalidate stale artwork cache BEFORE broadcasting so iOS never gets the previous song's cover
        if trackChanged {
            artworkLock.lock()
            if cachedArtworkTrackID != snapshot.trackID {
                cachedArtworkTrackID = nil
                cachedArtworkData = nil
            }
            artworkLock.unlock()
        }

        let contextKey = "\(snapshot.trackID ?? "")|\(snapshot.currentPlaylistName ?? "")"
        let needsQueue = forceAirPlayAndQueue || (cachedQueueContextKey != contextKey)
        let needsAirPlay = forceAirPlayAndQueue
            || cachedAirPlayDevices.isEmpty
            || Date().timeIntervalSince(lastAirPlayFetchTime) > 15.0

        let fastState = buildStateData(from: snapshot)
        DispatchQueue.main.async {
            self.isMusicRunning = snapshot.isRunning
            self.latestState = fastState
            self.onStateUpdated?(fastState)
            completion?(fastState)
        }

        if let trackID = snapshot.trackID {
            updateArtworkCacheIfNeeded(for: trackID)
        } else {
            clearArtworkCache()
        }

        if snapshot.isRunning && (needsQueue || needsAirPlay) {
            scheduleDeferredMetadataSync(
                trackID: snapshot.trackID,
                contextKey: contextKey,
                fetchDevices: needsAirPlay,
                fetchQueue: needsQueue
            )
        }
    }

    private func scheduleDeferredMetadataSync(
        trackID: String?,
        contextKey: String,
        fetchDevices: Bool,
        fetchQueue: Bool
    ) {
        pendingSlowRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var updated = false

            if fetchDevices {
                let devices = self.bridge.fetchAirPlayDevices().map {
                    AirPlayDevicePayload(
                        id: $0.deviceID,
                        name: $0.name,
                        selected: $0.selected,
                        kind: $0.kind,
                        available: $0.available
                    )
                }
                if devices != self.cachedAirPlayDevices {
                    self.cachedAirPlayDevices = devices
                    updated = true
                }
                self.lastAirPlayFetchTime = Date()
            }

            if fetchQueue {
                let queue = self.bridge.fetchQueue(forCurrentTrackID: trackID).map {
                    QueueTrackPayload(
                        id: $0.trackID,
                        name: $0.name,
                        artist: $0.artist,
                        album: $0.album,
                        duration: $0.duration,
                        trackNumber: $0.trackNumber,
                        isCurrent: $0.isCurrent
                    )
                }
                for item in queue {
                    self.trackLookupCache[item.id] = item
                }
                self.cachedQueueContextKey = contextKey
                if queue != self.cachedContextQueue {
                    self.cachedContextQueue = queue
                    updated = true
                }
            }

            if updated {
                let latestSnap = self.bridge.fetchFastSnapshot()
                let enrichedState = self.buildStateData(from: latestSnap)
                DispatchQueue.main.async {
                    self.latestState = enrichedState
                    self.onStateUpdated?(enrichedState)
                }
            }
        }
        pendingSlowRefreshWork = work
        bridgeQueue.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    // MARK: - Helpers

    private func resolveTrackItem(_ trackID: String) -> QueueTrackPayload? {
        if let cached = trackLookupCache[trackID] {
            return QueueTrackPayload(
                id: cached.id,
                name: cached.name,
                artist: cached.artist,
                album: cached.album,
                duration: cached.duration,
                trackNumber: cached.trackNumber,
                isCurrent: false
            )
        }
        if let info = bridge.trackInfo(forTrackID: trackID) {
            let item = QueueTrackPayload(
                id: info.trackID,
                name: info.name,
                artist: info.artist,
                album: info.album,
                duration: info.duration,
                trackNumber: info.trackNumber,
                isCurrent: false
            )
            trackLookupCache[item.id] = item
            return item
        }
        return nil
    }

    private func updateArtworkCacheIfNeeded(for trackID: String) {
        artworkLock.lock()
        let needsFetch = (cachedArtworkTrackID != trackID || cachedArtworkData == nil)
        artworkLock.unlock()

        guard needsFetch else { return }
        var nsID: NSString?
        let data = bridge.currentArtworkJPEGData(forTrackID: &nsID)
        if let fetchedID = nsID as String?, fetchedID == trackID, let data, !data.isEmpty {
            artworkLock.lock()
            cachedArtworkTrackID = fetchedID
            cachedArtworkData = data
            artworkLock.unlock()
        }
    }

    private func clearArtworkCache() {
        artworkLock.lock()
        cachedArtworkTrackID = nil
        cachedArtworkData = nil
        artworkLock.unlock()
    }

    private func buildStateData(from snapshot: MusicSnapshot) -> PlayerStateData {
        let playback = PlaybackState(rawValue: snapshot.playbackState) ?? .stopped
        let repeatMode = RepeatMode(rawValue: snapshot.repeatMode) ?? .off

        let currentDevice = cachedAirPlayDevices.first(where: { $0.selected })?.name
            ?? cachedAirPlayDevices.first?.name
            ?? "Mac"

        let trackPayload: TrackPayload?
        if let trackID = snapshot.trackID, let name = snapshot.trackName, !name.isEmpty {
            let artworkURL = makeArtworkURL(trackID: trackID)
            trackPayload = TrackPayload(
                id: trackID,
                name: name,
                artist: snapshot.trackArtist ?? "",
                album: snapshot.trackAlbum ?? "",
                artworkUrl: artworkURL,
                favorited: snapshot.trackFavorited,
                sampleRate: snapshot.trackSampleRate,
                bitRate: snapshot.trackBitRate
            )
        } else {
            trackPayload = nil
        }

        // Merge user Up-Next queue right after the currently playing track
        var combinedQueue: [QueueTrackPayload] = []
        if !userQueue.isEmpty {
            let queuedIDs = Set(userQueue.map(\.id))
            if let current = cachedContextQueue.first(where: { $0.isCurrent }) {
                combinedQueue.append(current)
            }
            combinedQueue.append(contentsOf: userQueue)
            for item in cachedContextQueue where !item.isCurrent && !queuedIDs.contains(item.id) {
                combinedQueue.append(item)
            }
        } else {
            combinedQueue = cachedContextQueue
        }

        return PlayerStateData(
            playbackState: playback,
            volume: snapshot.volume,
            position: snapshot.position,
            duration: snapshot.duration,
            timestamp: Date().timeIntervalSince1970,
            track: trackPayload,
            currentDevice: currentDevice,
            airPlayDevices: cachedAirPlayDevices,
            shuffleEnabled: snapshot.shuffleEnabled,
            repeatMode: repeatMode,
            currentPlaylistName: snapshot.currentPlaylistName,
            queue: combinedQueue
        )
    }

    private func makeArtworkURL(trackID: String) -> String? {
        guard let ip = NetworkAddressHelper.localIPv4Address() else {
            return nil
        }
        let encodedID = trackID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "current"
        return "http://\(ip):\(artworkPort)/artwork/current.jpg?id=\(encodedID)"
    }
}

enum ArtworkLookupResult {
    case found(data: Data, etag: String)
    case notModified(etag: String)
    case notFound
}
