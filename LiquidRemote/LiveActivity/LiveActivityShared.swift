import ActivityKit
import AppIntents
import Foundation

public extension Notification.Name {
    static let metooLiveActivityAction = Notification.Name("com.dam.metoo.liveActivityAction")
}

public enum MetooLiveActivityDefaults {
    public static let lastHostKey = "metoo.liveActivity.lastHost"
    public static let lastArtworkPortKey = "metoo.liveActivity.lastArtworkPort"
}

public enum MetooLiveActivityAction: String, Sendable {
    case playPause
    case next
    case previous
    case toggleFavorite
    case togglePlaybackMode
}

public struct MetooNowPlayingAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var trackName: String
        public var artistName: String
        public var isPlaying: Bool
        public var isFavorited: Bool
        public var recommendationsMode: Bool
        public var progressStartDate: Date?
        public var progressEndDate: Date?
        public var pausedProgress: Double
        public var elapsedSeconds: Double
        public var durationSeconds: Double
        public var deviceName: String
        public var accentRed: Double
        public var accentGreen: Double
        public var accentBlue: Double
        public var artworkJPEG: Data?

        public init(
            trackName: String,
            artistName: String,
            isPlaying: Bool,
            isFavorited: Bool = false,
            recommendationsMode: Bool = false,
            progressStartDate: Date? = nil,
            progressEndDate: Date? = nil,
            pausedProgress: Double = 0,
            elapsedSeconds: Double = 0,
            durationSeconds: Double = 0,
            deviceName: String = "Mac",
            accentRed: Double = 0.98,
            accentGreen: Double = 0.24,
            accentBlue: Double = 0.36,
            artworkJPEG: Data? = nil
        ) {
            self.trackName = trackName
            self.artistName = artistName
            self.isPlaying = isPlaying
            self.isFavorited = isFavorited
            self.recommendationsMode = recommendationsMode
            self.progressStartDate = progressStartDate
            self.progressEndDate = progressEndDate
            self.pausedProgress = pausedProgress
            self.elapsedSeconds = elapsedSeconds
            self.durationSeconds = durationSeconds
            self.deviceName = deviceName
            self.accentRed = accentRed
            self.accentGreen = accentGreen
            self.accentBlue = accentBlue
            self.artworkJPEG = artworkJPEG
        }
    }

    public var macName: String

    public init(macName: String) {
        self.macName = macName
    }
}

// MARK: - Background-Safe HTTP Command Dispatcher for Live Activity Intents

private struct LiveActivityHTTPTrack: Decodable {
    let name: String
    let artist: String
    let favorited: Bool?
}

private struct LiveActivityHTTPState: Decodable {
    let playbackState: String
    let position: Double
    let duration: Double
    let currentDevice: String
    let recommendationsMode: Bool?
    let track: LiveActivityHTTPTrack?
}

public enum LiveActivityCommandDispatcher {
    @MainActor
    public static var inProcessHandler: (@MainActor (MetooLiveActivityAction) -> Bool)?

    @MainActor
    static func dispatch(action: MetooLiveActivityAction, httpPayload: [String: Any]) async {
        // If the app's WebSocket is currently live and connected, route exclusively through
        // RemoteViewModel so the command is never double-executed (e.g. toggling Play/Pause
        // or Favorite twice).
        if let handler = inProcessHandler, handler(action) {
            return
        }

        // Otherwise (app backgrounded/paused or cold intent launch), send directly over
        // HTTP POST /command so Dynamic Island & Lock Screen controls work reliably.
        guard let host = UserDefaults.standard.string(forKey: MetooLiveActivityDefaults.lastHostKey),
              !host.isEmpty else {
            return
        }
        let port = UserDefaults.standard.integer(forKey: MetooLiveActivityDefaults.lastArtworkPortKey)
        let effectivePort = port > 0 ? port : 8444
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(formattedHost):\(effectivePort)/command"),
              let body = try? JSONSerialization.data(withJSONObject: httpPayload) else {
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2.5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("close", forHTTPHeaderField: "Connection")
        req.httpBody = body

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(LiveActivityHTTPState.self, from: data),
              let activity = Activity<MetooNowPlayingAttributes>.activities.first(where: { $0.activityState == .active }) else {
            return
        }

        let prev = activity.content.state
        let isPlaying = (decoded.playbackState == "playing")
        let now = Date()
        let clampedPos = decoded.duration > 0 ? min(decoded.duration, max(0, decoded.position)) : max(0, decoded.position)
        let startDate = (isPlaying && decoded.duration > 0) ? now.addingTimeInterval(-clampedPos) : nil
        let endDate = (isPlaying && decoded.duration > 0) ? now.addingTimeInterval(max(1, decoded.duration - clampedPos)) : nil
        let pausedProgress = decoded.duration > 0 ? min(1, max(0, clampedPos / decoded.duration)) : 0

        let nextTrackName = decoded.track?.name ?? prev.trackName
        let trackChanged = (nextTrackName != prev.trackName)
        let updated = MetooNowPlayingAttributes.ContentState(
            trackName: nextTrackName,
            artistName: decoded.track?.artist ?? prev.artistName,
            isPlaying: isPlaying,
            isFavorited: decoded.track?.favorited ?? prev.isFavorited,
            recommendationsMode: decoded.recommendationsMode ?? prev.recommendationsMode,
            progressStartDate: startDate,
            progressEndDate: endDate,
            pausedProgress: pausedProgress,
            elapsedSeconds: clampedPos,
            durationSeconds: decoded.duration,
            deviceName: decoded.currentDevice,
            accentRed: prev.accentRed,
            accentGreen: prev.accentGreen,
            accentBlue: prev.accentBlue,
            artworkJPEG: trackChanged ? nil : prev.artworkJPEG
        )
        await activity.update(ActivityContent(state: updated, staleDate: Date().addingTimeInterval(600)))
    }
}

// MARK: - Interactive Lock Screen / Dynamic Island Intents (iOS 17+)

public struct MetooLivePlayPauseIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Play or Pause Mac Music"
    public static var description = IntentDescription("Toggles playback on Apple Music via metoo.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await LiveActivityCommandDispatcher.dispatch(action: .playPause, httpPayload: ["action": "playpause"])
        return .result()
    }
}

public struct MetooLiveNextIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Next Track on Mac"
    public static var description = IntentDescription("Skips to the next song in Apple Music via metoo.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await LiveActivityCommandDispatcher.dispatch(action: .next, httpPayload: ["action": "next"])
        return .result()
    }
}

public struct MetooLivePreviousIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Previous Track on Mac"
    public static var description = IntentDescription("Returns to the previous song in Apple Music via metoo.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await LiveActivityCommandDispatcher.dispatch(action: .previous, httpPayload: ["action": "previous"])
        return .result()
    }
}

public struct MetooLiveToggleFavoriteIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Favorite Track on Mac"
    public static var description = IntentDescription("Toggles favorite on the current Apple Music track via metoo.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        let currentFav = Activity<MetooNowPlayingAttributes>.activities
            .first(where: { $0.activityState == .active })?.content.state.isFavorited ?? false
        await LiveActivityCommandDispatcher.dispatch(
            action: .toggleFavorite,
            httpPayload: ["action": "toggleFavorite", "value": currentFav ? 0 : 1]
        )
        return .result()
    }
}

public struct MetooLiveToggleModeIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Toggle Playlist or Recommendations Mode"
    public static var description = IntentDescription("Switches between following the playlist and Apple Music recommendations.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        let currentRec = Activity<MetooNowPlayingAttributes>.activities
            .first(where: { $0.activityState == .active })?.content.state.recommendationsMode ?? false
        await LiveActivityCommandDispatcher.dispatch(
            action: .togglePlaybackMode,
            httpPayload: ["action": "setPlaybackMode", "playMode": currentRec ? "playlist" : "recommendations"]
        )
        return .result()
    }
}
