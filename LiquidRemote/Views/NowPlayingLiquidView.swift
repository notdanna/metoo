import SwiftUI
import LiquidProtocol

struct NowPlayingLiquidView: View {
    @ObservedObject var viewModel: RemoteViewModel

    @State private var isDraggingScrubber = false
    @State private var dragPosition: Double = 0
    @State private var isDraggingVolume = false
    @State private var localVolume: Double = 50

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
            GeometryReader { fullGeo in
                ambientBackground(size: fullGeo.size)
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
        case .connected(let name): return "Conectado a \(name)"
        case .connecting(let name): return "Conectando a \(name)"
        case .searching: return "Buscando Mac"
        case .paused: return "En pausa"
        case .disconnected: return "Sin conexión"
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
        }
        .frame(width: size, height: size)
        .scaleEffect(viewModel.isPlaying ? 1.0 : 0.78)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: viewModel.isPlaying)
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
                        .foregroundStyle(.white.opacity(viewModel.isFavorited ? 1.0 : 0.9))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        viewModel.toggleShuffle()
                    } label: {
                        Label(
                            viewModel.shuffleEnabled ? "Desactivar aleatorio" : "Activar aleatorio",
                            systemImage: "shuffle"
                        )
                    }

                    Button {
                        viewModel.cycleRepeat()
                    } label: {
                        Label(repeatMenuLabel, systemImage: viewModel.repeatMode == .one ? "repeat.1" : "repeat")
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
        TimelineView(.animation(minimumInterval: 0.25, paused: !viewModel.isPlaying || isDraggingScrubber)) { context in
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

                    if let badge = viewModel.qualityBadgeText {
                        Button {
                            viewModel.showMacPicker = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: badge.contains("Lossless") ? "waveform" : "desktopcomputer")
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
                onDragChanged: { newProgress in
                    let vol = newProgress * 100.0
                    localVolume = vol
                    viewModel.updateVolume(vol)
                },
                onDragEnded: { finalProgress in
                    let vol = finalProgress * 100.0
                    localVolume = vol
                    viewModel.updateVolume(vol)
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
        case .off: return "Repetir: Desactivado"
        case .all: return "Repetir: Todo"
        case .one: return "Repetir: Una canción"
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

// MARK: - Translucent Glass Mac Picker Sheet (Consistent with Search, Queue & AirPlay)

private struct MacPickerSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Reconectar") {
                    viewModel.reconnect()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))

                Spacer()

                Text("Conexión")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)

                Spacer()

                Button("Listo") {
                    dismiss()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)

            List {
                HStack(spacing: 10) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                    Text(statusSummary)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Color.white.opacity(0.12))

                if viewModel.discoveredMacs.isEmpty {
                    ContentUnavailableView(
                        "Buscando Macs en la red",
                        systemImage: "bonjour",
                        description: Text("Asegúrate de que metoo esté abierto en tu Mac en la misma red Wi-Fi.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(viewModel.discoveredMacs) { mac in
                        Button {
                            viewModel.selectMac(mac)
                            dismiss()
                        } label: {
                            HStack {
                                Label(mac.name, systemImage: "desktopcomputer")
                                    .foregroundStyle(.white)
                                Spacer()
                                if viewModel.selectedMacID == mac.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.white)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .listRowBackground(viewModel.selectedMacID == mac.id ? Color.white.opacity(0.10) : Color.clear)
                        .listRowSeparatorTint(Color.white.opacity(0.12))
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(Color.black.opacity(0.14))
        .presentationDetents([.medium])
        .presentationCornerRadius(28)
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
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
        case .connected(let name): return "Conectado a \(name)"
        case .connecting(let name): return "Conectando a \(name)…"
        case .searching: return "Buscando tu Mac en Wi-Fi…"
        case .paused: return "Conexión en pausa"
        case .disconnected: return "Desconectado — toca Reconectar"
        }
    }
}
