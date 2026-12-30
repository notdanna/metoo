import XCTest
@testable import LiquidProtocol

final class LiquidProtocolTests: XCTestCase {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func testStateUpdateRoundTrip() throws {
        let track = TrackPayload(
            id: "music:track:ABC123",
            name: "Magic Hour",
            artist: "mamerico",
            album: "Homemade",
            artworkUrl: "http://192.168.1.74:8444/artwork/current.jpg?id=music:track:ABC123",
            favorited: true,
            sampleRate: 96_000,
            bitRate: 1411
        )
        let device = AirPlayDevicePayload(
            id: "dev_1",
            name: "damc",
            selected: true,
            kind: "computer",
            available: true,
            volume: 72
        )
        let queueItem = QueueTrackPayload(
            id: "music:track:ABC123",
            name: "Magic Hour",
            artist: "mamerico",
            album: "Homemade",
            duration: 215.5,
            trackNumber: 1,
            isCurrent: true
        )
        let state = PlayerStateData(
            playbackState: .playing,
            volume: 65,
            position: 42.25,
            duration: 215.5,
            timestamp: 1_740_928_200.123,
            track: track,
            currentDevice: "damc",
            airPlayDevices: [device],
            shuffleEnabled: true,
            repeatMode: .all,
            currentPlaylistName: "Favoritas",
            currentPlaylistId: "music:playlist:1",
            queue: [queueItem],
            recommendationsMode: false,
            sleepTimerEndTimestamp: 1_740_929_100.0,
            sleepTimerEndOfTrack: false
        )

        let envelope = ServerEnvelope.stateUpdate(state)
        let data = try encoder.encode(envelope)
        let decoded = try decoder.decode(ServerEnvelope.self, from: data)

        XCTAssertEqual(decoded.type, "state_update")
        XCTAssertEqual(decoded.data, state)
    }

    func testPlaylistsAndSearchEnvelopesRoundTrip() throws {
        let playlists = [
            PlaylistPayload(id: "music:playlist:1", name: "Favoritas", trackCount: 42, duration: 9200)
        ]
        let plData = try encoder.encode(ServerEnvelope.playlistsResponse(playlists))
        let decodedPL = try decoder.decode(ServerEnvelope.self, from: plData)
        XCTAssertEqual(decodedPL.type, "playlists_response")
        XCTAssertEqual(decodedPL.playlists, playlists)

        let tracks = [
            QueueTrackPayload(
                id: "music:track:XYZ",
                name: "Bonita",
                artist: "Ramona",
                album: "Ceres",
                duration: 198.0,
                trackNumber: 2,
                isCurrent: false
            )
        ]
        let plTracksData = try encoder.encode(ServerEnvelope.playlistTracksResponse(playlistId: "music:playlist:1", tracks: tracks))
        let decodedPLTracks = try decoder.decode(ServerEnvelope.self, from: plTracksData)
        XCTAssertEqual(decodedPLTracks.type, "playlist_tracks_response")
        XCTAssertEqual(decodedPLTracks.playlistId, "music:playlist:1")
        XCTAssertEqual(decodedPLTracks.playlistTracks, tracks)

        let searchData = try encoder.encode(ServerEnvelope.searchResponse(query: "bonita", results: tracks))
        let decodedSearch = try decoder.decode(ServerEnvelope.self, from: searchData)
        XCTAssertEqual(decodedSearch.type, "search_response")
        XCTAssertEqual(decodedSearch.searchQuery, "bonita")
        XCTAssertEqual(decodedSearch.searchResults, tracks)
    }

    func testAllRemoteCommandsEncodeExpectedActions() throws {
        let cases: [(RemoteCommand, String)] = [
            (.playpause, "playpause"),
            (.play, "play"),
            (.pause, "pause"),
            (.next, "next"),
            (.previous, "previous"),
            (.toggleShuffle, "toggleShuffle"),
            (.cycleRepeat, "cycleRepeat"),
            (.toggleFavorite, "toggleFavorite"),
            (.fetchPlaylists, "fetchPlaylists"),
            (.fetchPlaylistTracks(playlistId: "music:playlist:1"), "fetchPlaylistTracks"),
            (.setVolume(80), "setVolume"),
            (.seek(position: 99.5), "seek"),
            (.selectAirPlayDevice(named: "HomePod"), "selectAirPlayDevice"),
            (.toggleAirPlayDevice(named: "HomePod"), "toggleAirPlayDevice"),
            (.setAirPlayDeviceVolume(named: "HomePod", volume: 55), "setAirPlayDeviceVolume"),
            (.playPlaylist(id: "music:playlist:9"), "playPlaylist"),
            (.playTrack(id: "music:track:9", playlistId: "music:playlist:1", playMode: .playlist), "playTrack"),
            (.playAlbum(name: "Homemade", artist: "mamerico"), "playAlbum"),
            (.playArtist(name: "mamerico"), "playArtist"),
            (.setPlaybackMode(.recommendations), "setPlaybackMode"),
            (.enqueueNext(trackId: "music:track:9"), "enqueueNext"),
            (.enqueueLast(trackId: "music:track:9"), "enqueueLast"),
            (.removeFromQueue(trackId: "music:track:9", queueIndex: 1), "removeFromQueue"),
            (.moveQueueItem(fromIndex: 1, toIndex: 3), "moveQueueItem"),
            (.setSleepTimer(minutes: 15), "setSleepTimer"),
            (.setSleepTimer(endOfTrack: true), "setSleepTimer"),
            (.clearQueue, "clearQueue"),
            (.searchLibrary(query: "ivy"), "searchLibrary")
        ]

        for (command, expectedAction) in cases {
            let data = try encoder.encode(command)
            let decoded = try decoder.decode(RemoteCommand.self, from: data)
            XCTAssertEqual(decoded.action, expectedAction)
            XCTAssertEqual(decoded, command)
        }
    }

    func testServiceConstants() {
        XCTAssertEqual(LiquidServiceConstants.bonjourType, "_liquidremote._tcp")
        XCTAssertEqual(LiquidServiceConstants.defaultWebSocketPort, 8443)
        XCTAssertEqual(LiquidServiceConstants.defaultArtworkPort, 8444)
    }
}
