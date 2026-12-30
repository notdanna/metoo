import SwiftUI
import LiquidProtocol

struct NowPlayingLiquidView: View {
    @ObservedObject var viewModel: RemoteViewModel

    @State private var isDraggingScrubber = false
    @State private var dragPosition: Double = 0
    @State private var isDraggingVolume = false
    @State private var localVolume: Double = 50
    @State private var showFavoriteBurst = false
    @State private var favoriteBurstIsFilled = true
    @State private var favoriteBurstHideTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { screen in
            let horizontalInset: CGFloat = 24
            let maxArtworkByWidth = max(180, screen.size.width - (horizontalInset * 2))
            let maxArtworkByHeight = max(180, screen.size.height * 0.45)
            let artworkSize = min(maxArtworkByWidth, maxArtworkByHeight)

            VStack(spacing: 0) {
                topStatusGrabber
                    .padding(.top, 6)

                Spacer(minLength: 10)

                artworkSection(size: artworkSize)

                Spacer(minLength: 22)

                trackInfoRow
                    .padding(.horizontal, horizontalInset)

                Spacer(minLength: 18)

                scrubberSection
                    .padding(.horizontal, horizontalInset)

                Spacer(minLength: 22)

                transportControls
                    .padding(.horizontal, horizontalInset)

                Spacer(minLength: 22)

                volumeSection
                    .padding(.horizontal, horizontalInset)

                Spacer(minLength: 18)

                bottomDock
                    .padding(.horizontal, horizontalInset + 8)
                    .padding(.bottom, 8)
            }
            .frame(width: screen.size.width, height: screen.size.height)
        }
        .background {
            ZStack {
                GeometryReader { fullGeo in
                    ambientBackground(size: fullGeo.size)
                }
                HardwareVolumeHUDBlocker(
                    controller: viewModel.hardwareVolumeController,
                    isActive: viewModel.isHardwareVolumeActive
                )
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.75), trigger: viewModel.hapticPulse)
        .onChange(of: viewModel.volume) { _, newValue in
            if !isDraggingVolume {
                localVolume = newValue
            }
        }
        .onAppear {
            localVolume = viewModel.volume
        }
        .onDisappear {
            isDraggingVolume = false
            viewModel.cancelVolumeDrag()
        }
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage,
               !viewModel.showSearchSheet,
               !viewModel.showPlaylistsSheet,
               !viewModel.showDevicePicker,
               !viewModel.showMacPicker {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .liquidGlassCapsuleSurface(interactive: false)
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .padding(.bottom, 74)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $viewModel.showDevicePicker) {
            AirPlaySheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showPlaylistsSheet) {
            PlaylistsQueueSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showSearchSheet) {
            SearchSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showMacPicker) {
            MacPickerSheetView(viewModel: viewModel)
        }
    }

    // MARK: - Velvety Apple Music Dynamic Backdrop

    private func ambientBackground(size: CGSize) -> some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.08)

            if let artwork = viewModel.currentArtwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .saturation(1.35)
                    .brightness(-0.18)
                    .blur(radius: 95)
                    .scaleEffect(1.35)
                    .opacity(0.70)
                    .clipped()
                    .animation(.easeInOut(duration: 0.65), value: viewModel.trackID)
            }

            RadialGradient(
                colors: [viewModel.primaryGlowColor.opacity(0.42), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: size.width * 1.05
            )

            RadialGradient(
                colors: [viewModel.secondaryGlowColor.opacity(0.45), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: size.width * 1.05
            )

            LinearGradient(
                colors: [
                    Color.black.opacity(0.24),
                    Color.black.opacity(0.36),
                    Color.black.opacity(0.62)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    // MARK: - Top Status Grabber (Color-coded, zero floating text pills)

    private var topStatusGrabber: some View {
        Button {
            viewModel.showMacPicker = true
        } label: {
            Capsule()
                .fill(grabberStatusColor)
                .frame(width: 38, height: 5)
                .padding(.vertical, 8)
                .padding(.horizontal, 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.25), value: viewModel.connectionStatus)
        .accessibilityLabel("Estado de conexión: \(statusAccessibilityText)")
    }

    private var grabberStatusColor: Color {
        switch viewModel.connectionStatus {
        case .connected:
            return Color.white.opacity(0.34) // Gris translúcido: conectado correctamente
        case .connecting, .searching:
            return Color.yellow.opacity(0.92) // Amarillo: conectando / buscando
        case .paused:
            return Color.red.opacity(0.90) // Rojo: en pausa
        case .disconnected:
            return Color.orange.opacity(0.92) // Naranja: error / desconectado
        }
    }

    private var statusAccessibilityText: String {
        switch viewModel.connectionStatus {
        case .connected(let name): return String(localized: "Conectado a \(name)")
        case .connecting(let name): return String(localized: "Conectando a \(name)")
        case .searching: return String(localized: "Buscando Mac")
        case .paused: return String(localized: "En pausa")
        case .disconnected: return String(localized: "Sin conexión")
        }
    }

    // MARK: - Artwork (Exact Apple Music proportions & pause shrink)

    private func artworkSection(size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay {
                    if let artwork = viewModel.currentArtwork {
                        Image(uiImage: artwork)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 54, weight: .light))
                            .foregroundStyle(.white.opacity(0.32))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(
                    color: .black.opacity(viewModel.isPlaying ? 0.55 : 0.25),
                    radius: viewModel.isPlaying ? 30 : 12,
                    x: 0,
                    y: viewModel.isPlaying ? 18 : 6
                )

            if showFavoriteBurst {
                Image(systemName: favoriteBurstIsFilled ? "star.fill" : "star.slash.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(22)
                    .liquidGlassCapsuleSurface(interactive: false)
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(viewModel.isPlaying ? 1.0 : 0.78)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: viewModel.isPlaying)
        .onTapGesture(count: 2) {
            guard viewModel.trackID != nil else { return }
            let willFavorite = !viewModel.isFavorited
            favoriteBurstIsFilled = willFavorite
            viewModel.toggleFavorite()
            favoriteBurstHideTask?.cancel()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.65)) {
                showFavoriteBurst = true
            }
            favoriteBurstHideTask = Task {
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.25)) {
                        showFavoriteBurst = false
                    }
                }
            }
        }
    }

    // MARK: - Title, Artist & Borderless Star / More Icons

    private var trackInfoRow: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.trackName)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(viewModel.artistName)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 18) {
                Button {
                    viewModel.toggleFavorite()
                } label: {
                    Image(systemName: viewModel.isFavorited ? "star.fill" : "star")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(viewModel.isFavorited ? Color(red: 0.98, green: 0.24, blue: 0.36) : Color.white.opacity(0.76))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        viewModel.toggleShuffle()
                    } label: {
                        Label(
                            viewModel.shuffleEnabled ? String(localized: "Desactivar aleatorio") : String(localized: "Activar aleatorio"),
                            systemImage: "shuffle"
                        )
                    }

                    Button {
                        viewModel.cycleRepeat()
                    } label: {
                        Label(repeatMenuLabel, systemImage: viewModel.repeatMode == .one ? "repeat.1" : "repeat")
                    }

                    Button {
                        viewModel.toggleRecommendationsMode()
                    } label: {
                        Label(
                            viewModel.recommendationsMode
                                ? String(localized: "Al elegir canción: Recomendaciones")
                                : String(localized: "Al elegir canción: Seguir playlist"),
                            systemImage: viewModel.recommendationsMode ? "infinity" : "music.note.list"
                        )
                    }

                    Menu {
                        ForEach([5, 15, 30, 45, 60], id: \.self) { mins in
                            Button("\(mins) min") {
                                viewModel.setSleepTimer(minutes: mins)
                            }
                        }

                        Button {
                            viewModel.setSleepTimerEndOfTrack()
                        } label: {
                            Label("Al terminar la canción", systemImage: "music.note")
                        }

                        if viewModel.hasActiveSleepTimer {
                            Divider()
                            Button(role: .destructive) {
                                viewModel.cancelSleepTimer()
                            } label: {
                                Label("Cancelar temporizador", systemImage: "xmark.circle")
                            }
                        }
                    } label: {
                        Label(
                            viewModel.hasActiveSleepTimer
                                ? String(localized: "Temporizador activo")
                                : String(localized: "Temporizador de apagado"),
                            systemImage: "moon.zzz"
                        )
                    }

                    Divider()

                    Button {
                        viewModel.toggleHardwareVolumeControl()
                    } label: {
                        Label(
                            viewModel.hardwareVolumeControlEnabled
                                ? String(localized: "Botones de volumen: Activados")
                                : String(localized: "Botones de volumen: Desactivados"),
                            systemImage: viewModel.hardwareVolumeControlEnabled ? "speaker.wave.2.fill" : "speaker.slash"
                        )
                    }

                    Button {
                        viewModel.toggleLiveActivity()
                    } label: {
                        Label(
                            viewModel.liveActivityEnabled
                                ? String(localized: "Live Activity: Activada")
                                : String(localized: "Live Activity: Desactivada"),
                            systemImage: "platter.filled.top.and.arrow.up.iphone"
                        )
                    }

                    Divider()

                    Button {
                        viewModel.loadPlaylists()
                        viewModel.showPlaylistsSheet = true
                    } label: {
                        Label("Playlists", systemImage: "music.note.list")
                    }

                    Button {
                        viewModel.showMacPicker = true
                    } label: {
                        Label("Macs en red (\(viewModel.discoveredMacs.count))", systemImage: "desktopcomputer")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 32, height: 32)
                }
            }
        }
    }

    // MARK: - Battery-Efficient Scrubber (4 Hz when playing, paused completely otherwise)

    private var scrubberSection: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: (!viewModel.isPlaying && !viewModel.hasActiveSleepTimer) || isDraggingScrubber)) { context in
            let currentPos = isDraggingScrubber
                ? dragPosition
                : viewModel.interpolatedPosition(at: context.date)
            let safeDuration = max(viewModel.duration, 1)
            let progress = min(1, max(0, currentPos / safeDuration))

            VStack(spacing: 7) {
                AppleMusicPillSlider(
                    progress: progress,
                    isDragging: $isDraggingScrubber,
                    fillOpacity: 0.65,
                    onDragChanged: { newProgress in
                        dragPosition = newProgress * safeDuration
                    },
                    onDragEnded: { finalProgress in
                        let target = finalProgress * safeDuration
                        dragPosition = target
                        viewModel.seek(to: target)
                    }
                )

                HStack {
                    Text(formatSeconds(currentPos))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))

                    Spacer()

                    HStack(spacing: 6) {
                        if let badge = viewModel.qualityBadgeText {
                            Button {
                                if viewModel.isStreamingToPhone {
                                    viewModel.showDevicePicker = true
                                } else {
                                    viewModel.showMacPicker = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: viewModel.isStreamingToPhone ? "iphone" : (badge.contains("Lossless") ? "waveform" : "desktopcomputer"))
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(badge)
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(.white.opacity(0.58))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if viewModel.hasActiveSleepTimer {
                            Button {
                                viewModel.cancelSleepTimer()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "moon.zzz.fill")
                                        .font(.system(size: 9, weight: .semibold))
                                    if viewModel.sleepTimerEndOfTrack {
                                        Text("Fin")
                                            .font(.system(size: 10, weight: .semibold))
                                    } else if let endTS = viewModel.sleepTimerEndTimestamp {
                                        let remaining = max(0, endTS - context.date.timeIntervalSince1970)
                                        Text(formatSeconds(remaining))
                                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    }
                                }
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cancelar temporizador")
                        }
                    }

                    Spacer()

                    Text("−" + formatSeconds(max(0, viewModel.duration - currentPos)))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
    }

    // MARK: - Transport Controls

    private var transportControls: some View {
        HStack(spacing: 52) {
            Button {
                viewModel.sendAction(.previous)
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 33, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
            }
            .buttonStyle(AppleMusicTransportButtonStyle())

            Button {
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 46, weight: .regular))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 68, height: 68)
            }
            .buttonStyle(AppleMusicTransportButtonStyle())

            Button {
                viewModel.sendAction(.next)
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 33, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
            }
            .buttonStyle(AppleMusicTransportButtonStyle())
        }
    }

    // MARK: - Volume Bar

    private var volumeSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.48))

            AppleMusicPillSlider(
                progress: min(1, max(0, localVolume / 100.0)),
                isDragging: $isDraggingVolume,
                fillOpacity: 0.78,
                onDragStarted: {
                    viewModel.beginVolumeDrag()
                },
                onDragChanged: { newProgress in
                    let vol = newProgress * 100.0
                    localVolume = vol
                    viewModel.updateVolume(vol, isFinal: false)
                },
                onDragEnded: { finalProgress in
                    let vol = finalProgress * 100.0
                    localVolume = vol
                    viewModel.updateVolume(vol, isFinal: true)
                }
            )

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.48))
        }
    }

    // MARK: - Bottom 3-Icon Dock

    private var bottomDock: some View {
        HStack {
            Button {
                viewModel.showSearchSheet = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(width: 48, height: 42)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                viewModel.showDevicePicker = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(viewModel.isExternalAirPlayActive ? Color.white : Color.white.opacity(0.58))
                    if viewModel.isExternalAirPlayActive {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 4, height: 4)
                    }
                }
                .frame(width: 64, height: 42)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                viewModel.loadPlaylists()
                viewModel.showPlaylistsSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                        .frame(width: 48, height: 42)

                    if viewModel.shuffleEnabled || viewModel.repeatMode != .off {
                        Image(systemName: viewModel.shuffleEnabled ? "shuffle" : (viewModel.repeatMode == .one ? "repeat.1" : "repeat"))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.white.opacity(0.24), in: Circle())
                            .offset(x: -1, y: 1)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Helpers

    private var repeatMenuLabel: String {
        switch viewModel.repeatMode {
        case .off: return String(localized: "Repetir: Desactivado")
        case .all: return String(localized: "Repetir: Todo")
        case .one: return String(localized: "Repetir: Una canción")
        }
    }

    private func formatSeconds(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}

// MARK: - Custom Apple Music Thin Pill Slider

private struct AppleMusicPillSlider: View {
    let progress: Double
    @Binding var isDragging: Bool
    var fillOpacity: Double = 0.75
    var onDragStarted: (() -> Void)? = nil
    let onDragChanged: (Double) -> Void
    let onDragEnded: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let clamped = min(1, max(0, progress))
            let barHeight: CGFloat = isDragging ? 11 : 7

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.20))
                    .frame(height: barHeight)

                Capsule()
                    .fill(isDragging ? Color.white : Color.white.opacity(fillOpacity))
                    .frame(width: max(barHeight, width * clamped), height: barHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging {
                            onDragStarted?()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                                isDragging = true
                            }
                        }
                        let ratio = min(1, max(0, value.location.x / width))
                        onDragChanged(ratio)
                    }
                    .onEnded { value in
                        let ratio = min(1, max(0, value.location.x / width))
                        onDragEnded(ratio)
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            isDragging = false
                        }
                    }
            )
        }
        .frame(height: 22)
    }
}

private struct AppleMusicTransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.16 : 0.0))
                    .scaleEffect(configuration.isPressed ? 1.06 : 0.8)
            )
            .scaleEffect(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

// MARK: - Native iOS 26 Liquid Glass Shared Components (with iOS 17–18 Fallback)

struct LiquidGlassContainerView<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

struct LiquidGlassPillButton: View {
    let title: LocalizedStringKey
    var isIconOnly: Bool = false
    var systemImage: String? = nil
    var tint: Color? = nil
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                }
                if !isIconOnly {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(.white.opacity(isDisabled ? 0.38 : 0.96))
            .padding(.horizontal, isIconOnly ? 11 : 16)
            .padding(.vertical, 8)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .liquidGlassCapsuleSurface(interactive: !isDisabled, tint: tint)
    }
}

extension View {
    @ViewBuilder
    func liquidGlassSheet(detents: Set<PresentationDetent>) -> some View {
        if #available(iOS 26.0, *) {
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        } else {
            self
                .background(Color.black.opacity(0.14))
                .presentationDetents(detents)
                .presentationCornerRadius(28)
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
                .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder
    func liquidGlassCapsuleSurface(interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            let base = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            self.glassEffect(interactive ? base.interactive() : base, in: .capsule)
        } else {
            self
                .background(
                    (tint ?? Color.white.opacity(0.14)),
                    in: Capsule()
                )
                .overlay(Capsule().stroke(Color.white.opacity(0.20), lineWidth: 0.7))
        }
    }

    @ViewBuilder
    func liquidGlassTile(cornerRadius: CGFloat = 18, active: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            let glass = active
                ? Glass.regular.tint(Color.white.opacity(0.24)).interactive()
                : Glass.regular.interactive()
            self.glassEffect(glass, in: shape)
        } else {
            self
                .background(
                    active ? Color.white.opacity(0.22) : Color.white.opacity(0.10),
                    in: shape
                )
                .overlay(shape.stroke(Color.white.opacity(active ? 0.32 : 0.16), lineWidth: 0.8))
        }
    }
}

// MARK: - Simplified Native Liquid Glass Mac Picker Sheet

private struct MacPickerSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var manualHostInput: String = ""
    @FocusState private var isHostFieldFocused: Bool

    private var trimmedInput: String {
        manualHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 16) {
            // Clean Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Conexión")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 8, height: 8)
                        Text(statusSummary)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }

                Spacer()

                LiquidGlassContainerView(spacing: 8) {
                    HStack(spacing: 8) {
                        LiquidGlassPillButton(title: "", isIconOnly: true, systemImage: "arrow.clockwise") {
                            viewModel.reconnect()
                        }
                        .accessibilityLabel("Reconectar")

                        LiquidGlassPillButton(title: "Listo") {
                            dismiss()
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    // Direct IP / .local capsule bar
                    LiquidGlassContainerView(spacing: 8) {
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "network")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.65))

                                TextField(
                                    "",
                                    text: $manualHostInput,
                                    prompt: Text("IP o tu-mac.local")
                                        .foregroundStyle(.white.opacity(0.42))
                                )
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.white)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .focused($isHostFieldFocused)
                                .onSubmit {
                                    connectManualFromField()
                                }

                                if !manualHostInput.isEmpty {
                                    Button {
                                        manualHostInput = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.subheadline)
                                            .foregroundStyle(.white.opacity(0.5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .liquidGlassCapsuleSurface(interactive: true)

                            LiquidGlassPillButton(
                                title: "Conectar",
                                tint: trimmedInput.isEmpty ? nil : Color.white.opacity(0.18),
                                isDisabled: trimmedInput.isEmpty
                            ) {
                                connectManualFromField()
                            }
                        }
                    }

                    // Saved direct Mac card (if any)
                    if !viewModel.savedManualHost.isEmpty {
                        let isSelected = viewModel.selectedMacID == "manual:\(viewModel.savedManualHost)"
                        HStack(spacing: 12) {
                            Button {
                                viewModel.connectManual(host: viewModel.savedManualHost)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "desktopcomputer")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.9))
                                        .frame(width: 24)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(viewModel.savedManualHost)
                                            .font(.subheadline.monospaced().weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text("Guardada")
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.55))
                                    }

                                    Spacer()

                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                viewModel.clearManualHost()
                                manualHostInput = ""
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .frame(width: 26, height: 26)
                                    .background(Color.white.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Olvidar dirección")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            Color.white.opacity(isSelected ? 0.14 : 0.08),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.6)
                        )
                    }

                    // Automatic Bonjour discovered Macs
                    if !viewModel.discoveredMacs.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(viewModel.discoveredMacs) { mac in
                                let isSelected = viewModel.selectedMacID == mac.id
                                Button {
                                    viewModel.selectMac(mac)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "macbook")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.9))
                                            .frame(width: 24)

                                        Text(mac.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)

                                        Spacer()

                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 13)
                                    .background(
                                        Color.white.opacity(isSelected ? 0.14 : 0.08),
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(Color.white.opacity(0.14), lineWidth: 0.6)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if viewModel.savedManualHost.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(.white.opacity(0.6))
                            Text("Buscando Macs en tu Wi-Fi…")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
            }
        }
        .onAppear {
            if manualHostInput.isEmpty && !viewModel.savedManualHost.isEmpty {
                manualHostInput = viewModel.savedManualHost
            }
        }
        .liquidGlassSheet(detents: [.fraction(0.46), .medium])
    }

    private func connectManualFromField() {
        guard !trimmedInput.isEmpty else { return }
        isHostFieldFocused = false
        viewModel.connectManual(host: trimmedInput)
        dismiss()
    }

    private var statusColor: Color {
        switch viewModel.connectionStatus {
        case .connected: return .green
        case .connecting, .searching: return .yellow
        case .paused: return .red
        case .disconnected: return .orange
        }
    }

    private var statusSummary: String {
        switch viewModel.connectionStatus {
        case .connected(let name): return String(localized: "Conectado · \(name)")
        case .connecting(let name): return String(localized: "Conectando a \(name)…")
        case .searching: return String(localized: "Buscando en Wi-Fi…")
        case .paused: return String(localized: "En pausa")
        case .disconnected: return String(localized: "Sin conexión")
        }
    }
}
