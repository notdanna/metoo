import ActivityKit
import Foundation
import UIKit

@MainActor
final class MetooLiveActivityManager {
    static let shared = MetooLiveActivityManager()

    private var currentActivity: Activity<MetooNowPlayingAttributes>?
    private var endingActivityIDs = Set<String>()
    private var lastSignature: String = ""
    private var activeTrackID: String?
    private var latestMacName: String = "Mac"
    private var latestBaseState: MetooNowPlayingAttributes.ContentState?

    private var lastEncodedArtworkSignature: String?
    private var lastEncodedArtworkData: Data?
    private var artworkEncodeTask: Task<Void, Never>?

    private init() {
        currentActivity = Activity<MetooNowPlayingAttributes>.activities.first(where: { $0.activityState == .active })
    }

    func update(
        enabled: Bool,
        isConnected: Bool,
        macName: String,
        trackID: String?,
        trackName: String,
        artistName: String,
        isPlaying: Bool,
        isFavorited: Bool,
        recommendationsMode: Bool,
        position: Double,
        duration: Double,
        deviceName: String,
        accentRGB: (r: Double, g: Double, b: Double),
        artwork: UIImage?
    ) {
        guard enabled, isConnected, let trackID, !trackID.isEmpty else {
            endAll()
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        activeTrackID = trackID
        latestMacName = macName

        let now = Date()
        let clampedPos = duration > 0 ? min(duration, max(0, position)) : max(0, position)
        let startDate: Date?
        let endDate: Date?
        if isPlaying, duration > 0 {
            startDate = now.addingTimeInterval(-clampedPos)
            endDate = now.addingTimeInterval(max(1, duration - clampedPos))
        } else {
            startDate = nil
            endDate = nil
        }

        let pausedProgress = duration > 0 ? min(1, max(0, clampedPos / duration)) : 0

        let incomingArtSig: String? = artwork.map { "\(trackID)|\(ObjectIdentifier($0).hashValue)" }
        let thumbData: Data?
        if let incomingArtSig, lastEncodedArtworkSignature == incomingArtSig {
            // Note: lastEncodedArtworkData may legitimately be nil if image failed cap; never re-encode in a loop
            thumbData = lastEncodedArtworkData
        } else {
            // Cancel any in-flight encode from a previous track or stale artwork
            artworkEncodeTask?.cancel()
            artworkEncodeTask = nil
            thumbData = nil
            if let artwork, let incomingArtSig {
                prepareThumbnailAsync(image: artwork, trackID: trackID, artSignature: incomingArtSig)
            }
        }

        let contentState = MetooNowPlayingAttributes.ContentState(
            trackName: trackName,
            artistName: artistName,
            isPlaying: isPlaying,
            isFavorited: isFavorited,
            recommendationsMode: recommendationsMode,
            progressStartDate: startDate,
            progressEndDate: endDate,
            pausedProgress: pausedProgress,
            elapsedSeconds: clampedPos,
            durationSeconds: duration,
            deviceName: deviceName,
            accentRed: accentRGB.r,
            accentGreen: accentRGB.g,
            accentBlue: accentRGB.b,
            artworkJPEG: thumbData
        )
        latestBaseState = contentState

        let bucketedPos = Int((clampedPos / 4.0).rounded())
        let signature = "\(trackID)|\(trackName)|\(artistName)|\(isPlaying)|\(isFavorited)|\(recommendationsMode)|\(deviceName)|\(isPlaying ? bucketedPos : Int(pausedProgress * 100))|\(thumbData?.count ?? -1)"
        guard signature != lastSignature else { return }
        lastSignature = signature

        pushState(macName: macName, state: contentState)
    }

    func endAll() {
        artworkEncodeTask?.cancel()
        artworkEncodeTask = nil
        lastSignature = ""
        activeTrackID = nil
        latestBaseState = nil
        currentActivity = nil

        let existing = Activity<MetooNowPlayingAttributes>.activities
        guard !existing.isEmpty else { return }
        for activity in existing {
            endingActivityIDs.insert(activity.id)
        }
        Task {
            for activity in existing {
                await activity.end(nil, dismissalPolicy: .immediate)
                self.endingActivityIDs.remove(activity.id)
            }
        }
    }

    private func activeLiveActivity() -> Activity<MetooNowPlayingAttributes>? {
        if let act = currentActivity, act.activityState == .active, !endingActivityIDs.contains(act.id) {
            return act
        }
        currentActivity = nil
        if let found = Activity<MetooNowPlayingAttributes>.activities.first(where: {
            $0.activityState == .active && !endingActivityIDs.contains($0.id)
        }) {
            currentActivity = found
            return found
        }
        return nil
    }

    private func pushState(macName: String, state: MetooNowPlayingAttributes.ContentState) {
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))

        if let activity = activeLiveActivity() {
            Task {
                await activity.update(content)
            }
        } else {
            let attrs = MetooNowPlayingAttributes(macName: macName)
            do {
                currentActivity = try Activity.request(attributes: attrs, content: content, pushType: nil)
            } catch {
                // Live Activities may be disabled or unsupported
            }
        }
    }

    private func prepareThumbnailAsync(image: UIImage, trackID: String, artSignature: String) {
        artworkEncodeTask = Task.detached(priority: .utility) {
            // ActivityKit IPC cap is 4096 bytes for the ENTIRE JSON ContentState.
            // Base64 expands raw bytes by 4/3, so cap raw JPEG at <= 2100 bytes
            // (~2800 B Base64 + ~450 B metadata = ~3250 B, safely under 4096 B).
            let attempts: [(px: CGFloat, quality: CGFloat)] = [
                (84, 0.48),
                (72, 0.42),
                (64, 0.36),
                (56, 0.30),
                (48, 0.25)
            ]

            var bestData: Data?
            for attempt in attempts {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                format.opaque = true
                let size = CGSize(width: attempt.px, height: attempt.px)
                let renderer = UIGraphicsImageRenderer(size: size, format: format)
                let rendered = renderer.image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                if let jpeg = rendered.jpegData(compressionQuality: attempt.quality), jpeg.count <= 2100 {
                    bestData = jpeg
                    break
                }
            }

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.activeTrackID == trackID, var latest = self.latestBaseState else {
                    return
                }
                self.lastEncodedArtworkSignature = artSignature
                self.lastEncodedArtworkData = bestData
                guard let bestData else { return }
                latest.artworkJPEG = bestData
                self.latestBaseState = latest
                self.lastSignature = ""
                self.pushState(macName: self.latestMacName, state: latest)
            }
        }
    }
}
