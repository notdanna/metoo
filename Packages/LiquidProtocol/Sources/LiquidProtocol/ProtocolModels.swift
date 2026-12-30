import Foundation

public enum LiquidServiceConstants {
    public static let bonjourType = "_liquidremote._tcp"
    public static let bonjourDomain = "local."
    public static let defaultWebSocketPort: UInt16 = 8443
    public static let defaultArtworkPort: UInt16 = 8444
}

// MARK: - Server -> Client Messages

public enum PlaybackState: String, Codable, Sendable, Equatable {
    case playing
    case paused
    case stopped
    case fastForwarding
    case rewinding
}

public enum RepeatMode: String, Codable, Sendable, Equatable {
    case off
    case one
    case all
}

public struct TrackPayload: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let artist: String
    public let album: String
    public let artworkUrl: String?
    public let favorited: Bool?
    public let sampleRate: Int?
    public let bitRate: Int?

    public init(
        id: String,
        name: String,
        artist: String,
        album: String,
        artworkUrl: String?,
        favorited: Bool? = nil,
        sampleRate: Int? = nil,
        bitRate: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.artist = artist
        self.album = album
        self.artworkUrl = artworkUrl
        self.favorited = favorited
        self.sampleRate = sampleRate
        self.bitRate = bitRate
    }
}

public struct AirPlayDevicePayload: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let selected: Bool
    public let kind: String?
    public let available: Bool?
    public let volume: Int?

    public init(
        id: String,
        name: String,
        selected: Bool,
        kind: String? = nil,
        available: Bool? = true,
        volume: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.selected = selected
        self.kind = kind
        self.available = available
        self.volume = volume
    }
}

public struct QueueTrackPayload: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let artist: String
    public let album: String
    public let duration: Double
    public let trackNumber: Int
    public let isCurrent: Bool

    public init(
        id: String,
        name: String,
        artist: String,
        album: String,
        duration: Double,
        trackNumber: Int,
        isCurrent: Bool
    ) {
        self.id = id
        self.name = name
        self.artist = artist
        self.album = album
        self.duration = duration
        self.trackNumber = trackNumber
        self.isCurrent = isCurrent
    }
}

public struct PlaylistPayload: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let trackCount: Int
    public let duration: Int

    public init(id: String, name: String, trackCount: Int, duration: Int) {
        self.id = id
        self.name = name
        self.trackCount = trackCount
        self.duration = duration
    }
}

public enum TrackPlaybackMode: String, Codable, Sendable, Equatable {
    case playlist
    case recommendations
}

public struct PlayerStateData: Codable, Sendable, Equatable {
    public let playbackState: PlaybackState
    public let volume: Int
    public let position: Double
    public let duration: Double
    public let timestamp: TimeInterval
    public let track: TrackPayload?
    public let currentDevice: String
    public let airPlayDevices: [AirPlayDevicePayload]
    public let shuffleEnabled: Bool?
    public let repeatMode: RepeatMode?
    public let currentPlaylistName: String?
    public let currentPlaylistId: String?
    public let queue: [QueueTrackPayload]?
    public let recommendationsMode: Bool?
    public let sleepTimerEndTimestamp: TimeInterval?
    public let sleepTimerEndOfTrack: Bool?

    public init(
        playbackState: PlaybackState,
        volume: Int,
        position: Double,
        duration: Double,
        timestamp: TimeInterval,
        track: TrackPayload?,
        currentDevice: String,
        airPlayDevices: [AirPlayDevicePayload],
        shuffleEnabled: Bool? = nil,
        repeatMode: RepeatMode? = nil,
        currentPlaylistName: String? = nil,
        currentPlaylistId: String? = nil,
        queue: [QueueTrackPayload]? = nil,
        recommendationsMode: Bool? = nil,
        sleepTimerEndTimestamp: TimeInterval? = nil,
        sleepTimerEndOfTrack: Bool? = nil
    ) {
        self.playbackState = playbackState
        self.volume = volume
        self.position = position
        self.duration = duration
        self.timestamp = timestamp
        self.track = track
        self.currentDevice = currentDevice
        self.airPlayDevices = airPlayDevices
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.currentPlaylistName = currentPlaylistName
        self.currentPlaylistId = currentPlaylistId
        self.queue = queue
        self.recommendationsMode = recommendationsMode
        self.sleepTimerEndTimestamp = sleepTimerEndTimestamp
        self.sleepTimerEndOfTrack = sleepTimerEndOfTrack
    }
}

public struct ServerEnvelope: Codable, Sendable, Equatable {
    public let type: String
    public let data: PlayerStateData?
    public let playlists: [PlaylistPayload]?
    public let playlistId: String?
    public let playlistTracks: [QueueTrackPayload]?
    public let searchQuery: String?
    public let searchResults: [QueueTrackPayload]?

    public init(
        type: String,
        data: PlayerStateData? = nil,
        playlists: [PlaylistPayload]? = nil,
        playlistId: String? = nil,
        playlistTracks: [QueueTrackPayload]? = nil,
        searchQuery: String? = nil,
        searchResults: [QueueTrackPayload]? = nil
    ) {
        self.type = type
        self.data = data
        self.playlists = playlists
        self.playlistId = playlistId
        self.playlistTracks = playlistTracks
        self.searchQuery = searchQuery
        self.searchResults = searchResults
    }

    public static func stateUpdate(_ data: PlayerStateData) -> ServerEnvelope {
        ServerEnvelope(type: "state_update", data: data)
    }

    public static func playlistsResponse(_ playlists: [PlaylistPayload]) -> ServerEnvelope {
        ServerEnvelope(type: "playlists_response", playlists: playlists)
    }

    public static func playlistTracksResponse(playlistId: String, tracks: [QueueTrackPayload]) -> ServerEnvelope {
        ServerEnvelope(type: "playlist_tracks_response", playlistId: playlistId, playlistTracks: tracks)
    }

    public static func searchResponse(query: String, results: [QueueTrackPayload]) -> ServerEnvelope {
        ServerEnvelope(type: "search_response", searchQuery: query, searchResults: results)
    }
}

// MARK: - Client -> Server Commands

public struct RemoteCommand: Codable, Sendable, Equatable {
    public let action: String
    public let value: Int?
    public let position: Double?
    public let deviceName: String?
    public let playlistId: String?
    public let trackId: String?
    public let query: String?
    public let url: String?
    public let playMode: TrackPlaybackMode?
    public let albumName: String?
    public let artistName: String?
    public let fromIndex: Int?
    public let toIndex: Int?
    public let queueIndex: Int?
    public let minutes: Int?
    public let endOfTrack: Bool?

    public init(
        action: String,
        value: Int? = nil,
        position: Double? = nil,
        deviceName: String? = nil,
        playlistId: String? = nil,
        trackId: String? = nil,
        query: String? = nil,
        url: String? = nil,
        playMode: TrackPlaybackMode? = nil,
        albumName: String? = nil,
        artistName: String? = nil,
        fromIndex: Int? = nil,
        toIndex: Int? = nil,
        queueIndex: Int? = nil,
        minutes: Int? = nil,
        endOfTrack: Bool? = nil
    ) {
        self.action = action
        self.value = value
        self.position = position
        self.deviceName = deviceName
        self.playlistId = playlistId
        self.trackId = trackId
        self.query = query
        self.url = url
        self.playMode = playMode
        self.albumName = albumName
        self.artistName = artistName
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.queueIndex = queueIndex
        self.minutes = minutes
        self.endOfTrack = endOfTrack
    }

    public static var playpause: RemoteCommand { RemoteCommand(action: "playpause") }
    public static var play: RemoteCommand { RemoteCommand(action: "play") }
    public static var pause: RemoteCommand { RemoteCommand(action: "pause") }
    public static var next: RemoteCommand { RemoteCommand(action: "next") }
    public static var previous: RemoteCommand { RemoteCommand(action: "previous") }
    public static var toggleShuffle: RemoteCommand { RemoteCommand(action: "toggleShuffle") }
    public static var cycleRepeat: RemoteCommand { RemoteCommand(action: "cycleRepeat") }
    public static var toggleFavorite: RemoteCommand { RemoteCommand(action: "toggleFavorite") }

    public static func setFavorite(_ favorited: Bool) -> RemoteCommand {
        RemoteCommand(action: "toggleFavorite", value: favorited ? 1 : 0)
    }
    public static var fetchPlaylists: RemoteCommand { RemoteCommand(action: "fetchPlaylists") }

    public static func setVolume(_ value: Int) -> RemoteCommand {
        RemoteCommand(action: "setVolume", value: value)
    }

    public static func seek(position: Double) -> RemoteCommand {
        RemoteCommand(action: "seek", position: position)
    }

    public static func selectAirPlayDevice(named name: String) -> RemoteCommand {
        RemoteCommand(action: "selectAirPlayDevice", deviceName: name)
    }

    public static func toggleAirPlayDevice(named name: String) -> RemoteCommand {
        RemoteCommand(action: "toggleAirPlayDevice", deviceName: name)
    }

    public static func setAirPlayDeviceVolume(named name: String, volume: Int) -> RemoteCommand {
        RemoteCommand(action: "setAirPlayDeviceVolume", value: volume, deviceName: name)
    }

    public static func playPlaylist(id: String) -> RemoteCommand {
        RemoteCommand(action: "playPlaylist", playlistId: id)
    }

    public static func fetchPlaylistTracks(playlistId: String) -> RemoteCommand {
        RemoteCommand(action: "fetchPlaylistTracks", playlistId: playlistId)
    }

    public static func playTrack(
        id: String,
        playlistId: String? = nil,
        playMode: TrackPlaybackMode? = nil
    ) -> RemoteCommand {
        RemoteCommand(action: "playTrack", playlistId: playlistId, trackId: id, playMode: playMode)
    }

    public static func playAlbum(name: String, artist: String? = nil) -> RemoteCommand {
        RemoteCommand(action: "playAlbum", albumName: name, artistName: artist)
    }

    public static func playArtist(name: String) -> RemoteCommand {
        RemoteCommand(action: "playArtist", artistName: name)
    }

    public static func setPlaybackMode(_ mode: TrackPlaybackMode) -> RemoteCommand {
        RemoteCommand(action: "setPlaybackMode", playMode: mode)
    }

    public static func enqueueNext(trackId: String) -> RemoteCommand {
        RemoteCommand(action: "enqueueNext", trackId: trackId)
    }

    public static func enqueueLast(trackId: String) -> RemoteCommand {
        RemoteCommand(action: "enqueueLast", trackId: trackId)
    }

    public static func removeFromQueue(trackId: String, queueIndex: Int? = nil) -> RemoteCommand {
        RemoteCommand(action: "removeFromQueue", trackId: trackId, queueIndex: queueIndex)
    }

    public static func moveQueueItem(fromIndex: Int, toIndex: Int) -> RemoteCommand {
        RemoteCommand(action: "moveQueueItem", fromIndex: fromIndex, toIndex: toIndex)
    }

    public static func setSleepTimer(minutes: Int? = nil, endOfTrack: Bool? = nil) -> RemoteCommand {
        RemoteCommand(action: "setSleepTimer", minutes: minutes, endOfTrack: endOfTrack)
    }

    public static var clearQueue: RemoteCommand {
        RemoteCommand(action: "clearQueue")
    }

    public static func searchLibrary(query: String) -> RemoteCommand {
        RemoteCommand(action: "searchLibrary", query: query)
    }

    public static func playCatalogUrl(_ url: String) -> RemoteCommand {
        RemoteCommand(action: "playCatalogUrl", url: url)
    }
}
