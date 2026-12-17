import Foundation
import Combine
import LiquidProtocol

final class MusicController: ObservableObject {
    static let shared = MusicController()

    @Published private(set) var latestState: PlayerStateData?
    @Published private(set) var isMusicRunning: Bool = false

    private struct IndexedTrack {
        let track: QueueTrackPayload
        let foldedName: String
        let foldedArtist: String
        let foldedAlbum: String
        let searchBlob: String
    }

    private let bridge = MusicBridgeClient()
    private let indexBridge = MusicBridgeClient()
    private let bridgeQueue = DispatchQueue(label: "com.dam.metoo.bridge.scripting", qos: .userInteractive)
    private let indexingQueue = DispatchQueue(label: "com.dam.metoo.bridge.indexing", qos: .utility)
    private let artworkLock = NSLock()
    private let cacheLock = NSLock()

    private var stateCache: PlayerStateData?
    private var libraryIndex: [IndexedTrack] = []
    private var cachedPlaylists: [PlaylistPayload] = []
    private var lastLibraryIndexTime: Date = .distantPast
    private var lastPlaylistsFetchTime: Date = .distantPast
    private var isIndexingLibrary = false
    private var isRefreshingPlaylists = false
    private var indexRefreshTimer: DispatchSourceTimer?

    private var cachedArtworkTrackID: String?
    private var cachedArtworkData: Data?
    private var cachedPlaylistThumbnails: [String: Data] = [:]
    private var missingPlaylistThumbnails: Set<String> = []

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
        schedulePeriodicCacheRefresh()
        indexingQueue.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.rebuildLibraryAndPlaylistsCache(force: true)
        }
    }

    deinit {
        indexRefreshTimer?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    /// Thread-safe instant state for zero-latency WebSocket welcome packets (<1ms, no ScriptingBridge wait).
    func instantCachedState() -> PlayerStateData? {
        cacheLock.lock()
        let cached = stateCache
        cacheLock.unlock()

        guard let cached else { return nil }
        let now = Date().timeIntervalSince1970
        let adjustedPosition: Double
        if cached.playbackState == .playing, cached.duration > 0 {
            let elapsed = max(0, now - cached.timestamp)
            adjustedPosition = min(cached.duration, cached.position + elapsed)
        } else {
            adjustedPosition = cached.position
        }

        return PlayerStateData(
            playbackState: cached.playbackState,
            volume: cached.volume,
            position: adjustedPosition,
            duration: cached.duration,
            timestamp: now,
            track: cached.track,
            currentDevice: cached.currentDevice,
            airPlayDevices: cached.airPlayDevices,
            shuffleEnabled: cached.shuffleEnabled,
            repeatMode: cached.repeatMode,
            currentPlaylistName: cached.currentPlaylistName,
            queue: cached.queue
        )
    }

    private func schedulePeriodicCacheRefresh() {
        let timer = DispatchSource.makeTimerSource(queue: indexingQueue)
        timer.schedule(deadline: .now() + 300, repeating: 300, leeway: .seconds(15))
        timer.setEventHandler { [weak self] in
            self?.rebuildLibraryAndPlaylistsCache(force: false)
        }
        timer.resume()
        indexRefreshTimer = timer
    }

    private static func foldSearchText(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    private func rebuildLibraryAndPlaylistsCache(force: Bool) {
        refreshPlaylistsCache(force: force)
        refreshLibraryIndex(force: force)
    }

    private func refreshPlaylistsCache(force: Bool, completion: (([PlaylistPayload]) -> Void)? = nil) {
        cacheLock.lock()
        let age = Date().timeIntervalSince(lastPlaylistsFetchTime)
        let current = cachedPlaylists
        let alreadyRunning = isRefreshingPlaylists
        if !force && !current.isEmpty && age < 90 {
            cacheLock.unlock()
            completion?(current)
            return
        }
        if alreadyRunning {
            cacheLock.unlock()
            completion?(current)
            return
        }
        isRefreshingPlaylists = true
        cacheLock.unlock()

        indexingQueue.async { [weak self] in
            guard let self else { return }
            let fetched = self.indexBridge.fetchPlaylists().map {
                PlaylistPayload(
                    id: $0.playlistID,
                    name: $0.name,
                    trackCount: $0.trackCount,
                    duration: $0.duration
                )
            }

            self.cacheLock.lock()
            if !fetched.isEmpty || self.cachedPlaylists.isEmpty {
                self.cachedPlaylists = fetched
                self.lastPlaylistsFetchTime = Date()
            }
            let result = self.cachedPlaylists
            self.isRefreshingPlaylists = false
            self.cacheLock.unlock()

            completion?(result)

            // Silently pre-warm tiny 160px thumbnails for top playlists in background
            self.prewarmPlaylistThumbnails(Array(result.prefix(18)))
        }
    }

    private func prewarmPlaylistThumbnails(_ playlists: [PlaylistPayload]) {
        guard !playlists.isEmpty else { return }
        indexingQueue.async { [weak self] in
            guard let self else { return }
            for playlist in playlists {
                self.artworkLock.lock()
                let alreadyHandled = self.cachedPlaylistThumbnails[playlist.id] != nil
                    || self.missingPlaylistThumbnails.contains(playlist.id)
                self.artworkLock.unlock()
                if alreadyHandled { continue }

                if let data = self.indexBridge.playlistThumbnailJPEGData(forPlaylistID: playlist.id), !data.isEmpty {
                    self.artworkLock.lock()
                    self.cachedPlaylistThumbnails[playlist.id] = data
                    self.artworkLock.unlock()
                } else {
                    self.artworkLock.lock()
                    self.missingPlaylistThumbnails.insert(playlist.id)
                    self.artworkLock.unlock()
                }
            }
        }
    }

    func playlistThumbnail(
        forPlaylistID playlistID: String,
        matchingETag clientETag: String?,
        completion: @escaping (ArtworkLookupResult) -> Void
    ) {
        let quotedETag = "\"pl2-\(playlistID)\""
        artworkLock.lock()
        let cached = cachedPlaylistThumbnails[playlistID]
        let isKnownMissing = missingPlaylistThumbnails.contains(playlistID)
        artworkLock.unlock()

        if let cached {
            if let clientETag, clientETag == quotedETag || clientETag == "pl2-\(playlistID)" {
                completion(.notModified(etag: quotedETag))
                return
            }
            completion(.found(data: cached, etag: quotedETag))
            return
        }

        if isKnownMissing {
            completion(.notFound)
            return
        }

        indexingQueue.async { [weak self] in
            guard let self else {
                completion(.notFound)
                return
            }
            if let data = self.indexBridge.playlistThumbnailJPEGData(forPlaylistID: playlistID), !data.isEmpty {
                self.artworkLock.lock()
                self.cachedPlaylistThumbnails[playlistID] = data
                self.artworkLock.unlock()
                completion(.found(data: data, etag: quotedETag))
            } else {
                self.artworkLock.lock()
                self.missingPlaylistThumbnails.insert(playlistID)
                self.artworkLock.unlock()
                completion(.notFound)
            }
        }
    }

    private func refreshLibraryIndex(force: Bool) {
        cacheLock.lock()
        let age = Date().timeIntervalSince(lastLibraryIndexTime)
        if (!force && !libraryIndex.isEmpty && age < 240) || isIndexingLibrary {
            cacheLock.unlock()
            return
        }
        isIndexingLibrary = true
        cacheLock.unlock()

        indexingQueue.async { [weak self] in
            guard let self else { return }
            let rawTracks = self.indexBridge.fetchAllLibraryTracks()
            if !rawTracks.isEmpty {
                var seenIDs = Set<String>()
                seenIDs.reserveCapacity(rawTracks.count)
                var indexed: [IndexedTrack] = []
                indexed.reserveCapacity(rawTracks.count)
                var lookupUpdates: [String: QueueTrackPayload] = [:]
                lookupUpdates.reserveCapacity(rawTracks.count)

                for raw in rawTracks {
                    guard seenIDs.insert(raw.trackID).inserted else { continue }
                    let payload = QueueTrackPayload(
                        id: raw.trackID,
                        name: raw.name,
                        artist: raw.artist,
                        album: raw.album,
                        duration: raw.duration,
                        trackNumber: raw.trackNumber,
                        isCurrent: false
                    )
                    let fName = Self.foldSearchText(raw.name)
                    let fArtist = Self.foldSearchText(raw.artist)
                    let fAlbum = Self.foldSearchText(raw.album)
                    indexed.append(
                        IndexedTrack(
                            track: payload,
                            foldedName: fName,
                            foldedArtist: fArtist,
                            foldedAlbum: fAlbum,
                            searchBlob: "\(fName) \(fArtist) \(fAlbum)"
                        )
                    )
                    lookupUpdates[payload.id] = payload
                }

                self.cacheLock.lock()
                self.libraryIndex = indexed
                self.lastLibraryIndexTime = Date()
                self.isIndexingLibrary = false
                self.cacheLock.unlock()

                self.bridgeQueue.async { [weak self] in
                    guard let self else { return }
                    for (key, value) in lookupUpdates {
                        self.trackLookupCache[key] = value
                    }
                }
            } else {
                self.cacheLock.lock()
                self.isIndexingLibrary = false
                self.cacheLock.unlock()
            }
        }
    }

    private func searchCachedLibrary(query: String, limit: Int) -> [QueueTrackPayload]? {
        cacheLock.lock()
        let index = libraryIndex
        cacheLock.unlock()

        guard !index.isEmpty else { return nil }
        let foldedQuery = Self.foldSearchText(query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !foldedQuery.isEmpty else { return [] }

        let tokens = foldedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var scored: [(score: Int, track: QueueTrackPayload)] = []
        scored.reserveCapacity(min(128, index.count))

        for entry in index {
            // Fast check: all tokens must match somewhere across title/artist/album
            var allMatch = true
            for token in tokens {
                if !entry.searchBlob.contains(token) {
                    allMatch = false
                    break
                }
            }
            guard allMatch else { continue }

            // Rank: exact title > title prefix > title contains > artist prefix/contains > album match
            let score: Int
            if entry.foldedName == foldedQuery {
                score = 100
            } else if entry.foldedName.hasPrefix(foldedQuery) {
                score = 85
            } else if entry.foldedName.contains(foldedQuery) {
                score = 70
            } else if entry.foldedArtist.hasPrefix(foldedQuery) {
                score = 60
            } else if entry.foldedArtist.contains(foldedQuery) {
                score = 50
            } else if entry.foldedAlbum.contains(foldedQuery) {
                score = 35
            } else {
                // Multi-word cross-field match (e.g. "ramona bonita")
                let nameHits = tokens.filter { entry.foldedName.contains($0) }.count
                score = 20 + nameHits * 10
            }
            scored.append((score, entry.track))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.track.name.localizedCaseInsensitiveCompare(rhs.track.name) == .orderedAscending
        }

        return Array(scored.prefix(limit).map(\.track))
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
        // Fast-path RAM cache queries directly without blocking on ScriptingBridge!
        if command.action == "searchLibrary" {
            let query = command.query ?? ""
            if let cachedResults = searchCachedLibrary(query: query, limit: 40) {
                reply(.searchResponse(query: query, results: cachedResults))
                // Quietly refresh index in background if stale
                refreshLibraryIndex(force: false)
                return
            }
            // Index not ready yet: trigger background build & fall back to live bridge search
            refreshLibraryIndex(force: true)
        } else if command.action == "fetchPlaylists" {
            cacheLock.lock()
            let cached = cachedPlaylists
            cacheLock.unlock()
            if !cached.isEmpty {
                reply(.playlistsResponse(cached))
                // Silently refresh in background if stale
                refreshPlaylistsCache(force: false)
                return
            }
            refreshPlaylistsCache(force: true) { fresh in
                reply(.playlistsResponse(fresh))
            }
            return
        }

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
        cacheLock.lock()
        stateCache = fastState
        let needsInitialIndex = snapshot.isRunning && libraryIndex.isEmpty && !isIndexingLibrary
        cacheLock.unlock()

        if needsInitialIndex {
            refreshLibraryIndex(force: true)
            refreshPlaylistsCache(force: true)
        }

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
                self.cacheLock.lock()
                self.stateCache = enrichedState
                self.cacheLock.unlock()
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
