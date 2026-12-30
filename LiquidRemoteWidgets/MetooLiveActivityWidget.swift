import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct LiquidRemoteWidgetsBundle: WidgetBundle {
    var body: some Widget {
        MetooNowPlayingLiveActivity()
    }
}

struct MetooNowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MetooNowPlayingAttributes.self) { context in
            lockScreenCard(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.84))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // Keep .leading/.trailing empty so .bottom owns the full width below the camera cutout
                // with an exact 114 pt budget (~150 pt total, safely under Apple's 160 pt third-party cap).
                DynamicIslandExpandedRegion(.leading) {
                    EmptyView()
                }

                DynamicIslandExpandedRegion(.trailing) {
                    EmptyView()
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        // Row 1 (44 pt): Artwork + Title/Artist perfectly aligned on the same baseline
                        HStack(alignment: .center, spacing: 11) {
                            artworkView(state: context.state, size: 44, cornerRadius: 10, isCircle: false)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(context.state.trackName)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)

                                Text(context.state.artistName)
                                    .font(.system(size: 13.5, weight: .regular))
                                    .foregroundStyle(.white.opacity(0.60))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Row 2 (14 pt): Live progress bar + timestamps
                        progressRow(state: context.state, fontSize: 11, barScaleY: 1.35)

                        // Row 3 (32 pt): Mode (left) | Prev / Play-Pause / Next (center) | Favorite (right)
                        transportRow(state: context.state, compact: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                // Inset 19x19 rounded artwork stays strictly inside the 18.33 pt pill end-cap curve
                artworkView(state: context.state, size: 19, cornerRadius: 6, isCircle: false)
                    .padding(.leading, 3)
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.trailing, 4)
            } minimal: {
                // Circular crop matches the circular minimal Dynamic Island bubble (zero clipped corners)
                artworkView(state: context.state, size: 20, cornerRadius: 10, isCircle: true)
            }
            .keylineTint(vividAccentColor(for: context.state))
        }
    }

    // MARK: - Lock Screen / StandBy Banner

    private func lockScreenCard(state: MetooNowPlayingAttributes.ContentState) -> some View {
        VStack(spacing: 13) {
            HStack(alignment: .center, spacing: 13) {
                artworkView(state: state, size: 56, cornerRadius: 12, isCircle: false)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.trackName)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(state.artistName)
                        .font(.system(size: 14.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            progressRow(state: state, fontSize: 12, barScaleY: 1.55)
            transportRow(state: state, compact: false)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
    }

    // MARK: - Shared Subviews

    private func artworkView(
        state: MetooNowPlayingAttributes.ContentState,
        size: CGFloat,
        cornerRadius: CGFloat,
        isCircle: Bool
    ) -> some View {
        let base = Group {
            if let data = state.artworkJPEG, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [vividAccentColor(for: state).opacity(0.75), vividAccentColor(for: state).opacity(0.32)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
        }
        .frame(width: size, height: size)

        return Group {
            if isCircle {
                base
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
            } else {
                base
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
            }
        }
    }

    private func progressRow(
        state: MetooNowPlayingAttributes.ContentState,
        fontSize: CGFloat,
        barScaleY: CGFloat
    ) -> some View {
        HStack(spacing: 8) {
            if state.isPlaying,
               let start = state.progressStartDate,
               let end = state.progressEndDate,
               end > start {
                Text(timerInterval: start...end, pauseTime: nil, countsDown: false, showsHours: false)
                    .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                    .frame(width: 38, alignment: .leading)

                ProgressView(timerInterval: start...end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.linear)
                .tint(.white.opacity(0.76))
                .scaleEffect(x: 1.0, y: barScaleY, anchor: .center)
                .clipShape(Capsule())

                Text("−\(Text(timerInterval: start...end, pauseTime: nil, countsDown: true, showsHours: false))")
                    .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 46, alignment: .trailing)
            } else {
                Text(formatSeconds(state.elapsedSeconds))
                    .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .frame(width: 38, alignment: .leading)

                ProgressView(value: min(1, max(0, state.pausedProgress)))
                    .progressViewStyle(.linear)
                    .tint(.white.opacity(0.58))
                    .scaleEffect(x: 1.0, y: barScaleY, anchor: .center)
                    .clipShape(Capsule())

                Text("−" + formatSeconds(max(0, state.durationSeconds - state.elapsedSeconds)))
                    .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .frame(width: 46, alignment: .trailing)
            }
        }
    }

    private func transportRow(state: MetooNowPlayingAttributes.ContentState, compact: Bool) -> some View {
        HStack(alignment: .center) {
            // Left: Toggle Playlist vs Recommendations (Autoplay)
            Button(intent: MetooLiveToggleModeIntent()) {
                Image(systemName: state.recommendationsMode ? "infinity" : "music.note.list")
                    .font(.system(size: compact ? 17 : 19, weight: .semibold))
                    .foregroundStyle(state.recommendationsMode ? vividAccentColor(for: state) : .white.opacity(0.56))
                    .frame(width: 32, height: 30)
            }
            .buttonStyle(.plain)

            Spacer()

            // Center: Clean white transport controls
            HStack(spacing: compact ? 28 : 34) {
                Button(intent: MetooLivePreviousIntent()) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: compact ? 21 : 25, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 30)
                }
                .buttonStyle(.plain)

                Button(intent: MetooLivePlayPauseIntent()) {
                    Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: compact ? 26 : 32, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 32)
                }
                .buttonStyle(.plain)

                Button(intent: MetooLiveNextIntent()) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: compact ? 21 : 25, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 30)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Right: Toggle Favorite (★)
            Button(intent: MetooLiveToggleFavoriteIntent()) {
                Image(systemName: state.isFavorited ? "star.fill" : "star")
                    .font(.system(size: compact ? 18 : 20, weight: .semibold))
                    .foregroundStyle(state.isFavorited ? Color(red: 0.98, green: 0.24, blue: 0.36) : .white.opacity(0.56))
                    .frame(width: 32, height: 30)
            }
            .buttonStyle(.plain)
        }
    }

    private func vividAccentColor(for state: MetooNowPlayingAttributes.ContentState) -> Color {
        let r = min(1.0, max(0.32, state.accentRed * 1.18))
        let g = min(1.0, max(0.32, state.accentGreen * 1.18))
        let b = min(1.0, max(0.32, state.accentBlue * 1.18))
        return Color(red: r, green: g, blue: b)
    }

    private func formatSeconds(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
