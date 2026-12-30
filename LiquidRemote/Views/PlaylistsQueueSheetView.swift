import SwiftUI
import LiquidProtocol

struct PlaylistsQueueSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0
    @State private var browsedPlaylist: PlaylistPayload?
    @State private var isReorderingQueue = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 12) {
                // Header
                if let playlist = browsedPlaylist, selectedTab == 1 {
                    playlistDetailHeader(playlist)
                } else {
                    mainHeader
                }

                if browsedPlaylist == nil || selectedTab == 0 {
                    Picker("Vista", selection: $selectedTab) {
                        Text("A continuación").tag(0)
                        Text("Playlists").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20)
                }

                if selectedTab == 0 {
                    queueList
                    bottomGlassControls
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                } else if let playlist = browsedPlaylist {
                    playlistModeStrip
                        .padding(.horizontal, 20)
                    playlistDetailTracksList(playlist)
                } else {
                    playlistsList
                }
            }

            if let toast = viewModel.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .font(.footnote.weight(.semibold))
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .liquidGlassCapsuleSurface(interactive: false)
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .padding(.bottom, selectedTab == 0 ? 84 : 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .liquidGlassSheet(detents: [.fraction(0.74), .large])
        .onAppear {
            if viewModel.playlists.isEmpty {
                viewModel.loadPlaylists()
            }
        }
    }

    private var mainHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedTab == 0 ? LocalizedStringKey("Cola") : LocalizedStringKey("Playlists"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(headerSubtitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer()

            LiquidGlassContainerView(spacing: 8) {
                HStack(spacing: 8) {
                    if selectedTab == 0 && viewModel.queueTracks.count > 1 {
                        LiquidGlassPillButton(
                            title: "",
                            isIconOnly: true,
                            systemImage: isReorderingQueue ? "checkmark" : "arrow.up.arrow.down",
                            tint: isReorderingQueue ? Color.white.opacity(0.24) : nil
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isReorderingQueue.toggle()
                            }
                        }
                        .accessibilityLabel(isReorderingQueue ? "Terminar de ordenar" : "Ordenar cola")
                    }

                    LiquidGlassPillButton(title: "Listo") {
                        dismiss()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
    }

    private func playlistDetailHeader(_ playlist: PlaylistPayload) -> some View {
        HStack(alignment: .center, spacing: 10) {
            LiquidGlassPillButton(title: "", isIconOnly: true, systemImage: "chevron.left") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    browsedPlaylist = nil
                }
            }
            .accessibilityLabel("Volver a playlists")

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(playlist.trackCount) canciones")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer()

            LiquidGlassContainerView(spacing: 8) {
                HStack(spacing: 8) {
                    LiquidGlassPillButton(
                        title: "",
                        isIconOnly: true,
                        systemImage: "play.fill",
                        tint: Color.white.opacity(0.18)
                    ) {
                        viewModel.playPlaylist(playlist)
                    }
                    .accessibilityLabel("Reproducir playlist")

                    LiquidGlassPillButton(title: "Listo") {
                        dismiss()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
    }

    private var playlistModeStrip: some View {
        Button {
            viewModel.toggleRecommendationsMode()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: viewModel.recommendationsMode ? "infinity" : "music.note.list")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 1) {
                    Text(
                        viewModel.recommendationsMode
                            ? LocalizedStringKey("Al elegir canción: Recomendaciones")
                            : LocalizedStringKey("Al elegir canción: Seguir playlist")
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                    Text(
                        viewModel.recommendationsMode
                            ? LocalizedStringKey("Inicia una estación similar al terminar")
                            : LocalizedStringKey("Continúa con las canciones de esta playlist")
                    )
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                }

                Spacer()

                Text("Cambiar")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .liquidGlassTile(cornerRadius: 16, active: viewModel.recommendationsMode)
    }

    private var headerSubtitle: String {
        if selectedTab == 0 {
            if viewModel.recommendationsMode {
                return String(localized: "Autoplay · Recomendaciones")
            }
            if let playlistName = viewModel.currentPlaylistName, !playlistName.isEmpty {
                return String(localized: "Reproduciendo · \(playlistName)")
            }
            return String(localized: "A continuación en tu Mac")
        } else {
            return viewModel.playlists.isEmpty
                ? String(localized: "Tu biblioteca de Apple Music")
                : String(localized: "\(viewModel.playlists.count) playlists")
        }
    }

    // MARK: - Bottom Liquid Glass Quick Actions (Shuffle, Repeat, Autoplay, Clear)

    private var bottomGlassControls: some View {
        LiquidGlassContainerView(spacing: 8) {
            HStack(spacing: 8) {
                glassActionTile(
                    title: "Aleatorio",
                    systemImage: "shuffle",
                    active: viewModel.shuffleEnabled
                ) {
                    viewModel.toggleShuffle()
                }

                glassActionTile(
                    title: repeatLabel,
                    systemImage: viewModel.repeatMode == .one ? "repeat.1" : "repeat",
                    active: viewModel.repeatMode != .off
                ) {
                    viewModel.cycleRepeat()
                }

                glassActionTile(
                    title: "Autoplay",
                    systemImage: "infinity",
                    active: viewModel.recommendationsMode
                ) {
                    viewModel.toggleRecommendationsMode()
                }

                glassActionTile(
                    title: "Limpiar",
                    systemImage: "trash",
                    active: false
                ) {
                    viewModel.clearQueue()
                }
            }
        }
    }

    private var repeatLabel: LocalizedStringKey {
        switch viewModel.repeatMode {
        case .off: return "Repetir"
        case .all: return "Todo"
        case .one: return "Una"
        }
    }

    private func glassActionTile(
        title: LocalizedStringKey,
        systemImage: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? .white : .white.opacity(0.84))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .liquidGlassTile(cornerRadius: 18, active: active)
    }

    // MARK: - Queue List

    private var queueList: some View {
        List {
            if viewModel.queueTracks.isEmpty {
                ContentUnavailableView(
                    "Cola no disponible",
                    systemImage: "music.note.list",
                    description: Text("La cola muestra las pistas del álbum o playlist en reproducción.")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                let tracks = viewModel.queueTracks
                let currentIdx = tracks.firstIndex(where: { $0.isCurrent }) ?? -1
                let indexedRows = Self.makeStableRows(tracks)
                ForEach(indexedRows) { row in
                    let index = row.index
                    let track = row.track
                    let isUpcoming = (index > currentIdx)
                    let nextIsCurrent = (index + 1 < tracks.count) && tracks[index + 1].isCurrent
                    Button {
                        if track.isCurrent {
                            viewModel.togglePlayPause()
                        } else {
                            viewModel.playTrack(track, fromPlaylistID: viewModel.currentPlaylistId)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.name)
                                    .font(.body.weight(track.isCurrent ? .semibold : .medium))
                                    .foregroundStyle(track.isCurrent ? Color(red: 1.0, green: 0.44, blue: 0.54) : .white)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.64))
                                    .lineLimit(1)
                            }

                            Spacer()

                            if track.isCurrent {
                                Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.white.opacity(0.92))
                            } else {
                                Text(formatDuration(track.duration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background {
                            if track.isCurrent {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
                    .listRowBackground(Color.clear)
                    .listRowSeparator((track.isCurrent || nextIsCurrent) ? .hidden : .visible)
                    .listRowSeparatorTint(Color.white.opacity(0.10))
                    .moveDisabled(!isUpcoming)
                    .deleteDisabled(!isUpcoming)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            viewModel.enqueueNext(track)
                        } label: {
                            Label("A continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        .tint(.indigo)

                        Button {
                            viewModel.enqueueLast(track)
                        } label: {
                            Label("Al final", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                        .tint(.orange)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if isUpcoming {
                            Button(role: .destructive) {
                                viewModel.removeQueueItem(at: index)
                            } label: {
                                Label("Quitar", systemImage: "trash")
                            }
                        }
                    }
                    .contextMenu {
                        Button {
                            viewModel.playTrack(track, fromPlaylistID: viewModel.currentPlaylistId)
                        } label: {
                            Label("Reproducir ahora", systemImage: "play.fill")
                        }
                        Button {
                            viewModel.enqueueNext(track)
                        } label: {
                            Label("Reproducir a continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        Button {
                            viewModel.enqueueLast(track)
                        } label: {
                            Label("Agregar al final", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                        if isUpcoming {
                            Divider()
                            Button(role: .destructive) {
                                viewModel.removeQueueItem(at: index)
                            } label: {
                                Label("Quitar de la cola", systemImage: "trash")
                            }
                        }
                    }
                }
                .onMove { source, destination in
                    viewModel.moveQueueItem(fromOffsets: source, toOffset: destination)
                }
            }
        }
        .environment(\.editMode, .constant(isReorderingQueue ? .active : .inactive))
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Playlists List

    private var playlistsList: some View {
        List {
            if viewModel.playlists.isEmpty {
                ContentUnavailableView(
                    "Sin playlists",
                    systemImage: "music.note.house",
                    description: Text("Verifica que Apple Music esté abierto en tu Mac.")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(viewModel.playlists) { playlist in
                    HStack(spacing: 12) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                browsedPlaylist = playlist
                            }
                            viewModel.loadPlaylistTracks(for: playlist.id)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(playlist.trackCount) canciones")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.62))
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            viewModel.playPlaylist(playlist)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.82))
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Reproducir \(playlist.name)")
                    }
                    .padding(.vertical, 3)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.10))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            viewModel.loadPlaylists()
        }
    }

    // MARK: - Playlist Detail Track List

    private func playlistDetailTracksList(_ playlist: PlaylistPayload) -> some View {
        let tracks = viewModel.playlistTracksByID[playlist.id] ?? []
        let isLoading = viewModel.loadingPlaylistID == playlist.id && tracks.isEmpty

        return List {
            if isLoading {
                HStack {
                    Spacer()
                    ProgressView("Cargando canciones…")
                        .tint(.white)
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if tracks.isEmpty {
                ContentUnavailableView(
                    "Playlist vacía",
                    systemImage: "music.note.list",
                    description: Text("No se encontraron canciones en esta playlist.")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(Self.makeStableRows(tracks)) { row in
                    let track = row.track
                    let isCurrent = (track.id == viewModel.trackID)
                    Button {
                        if isCurrent {
                            viewModel.togglePlayPause()
                        } else {
                            viewModel.playTrack(track, fromPlaylistID: playlist.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.name)
                                    .font(.body.weight(isCurrent ? .semibold : .medium))
                                    .foregroundStyle(isCurrent ? Color(red: 1.0, green: 0.44, blue: 0.54) : .white)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.64))
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isCurrent {
                                Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.white.opacity(0.92))
                            } else {
                                Text(formatDuration(track.duration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.10))
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            viewModel.enqueueNext(track)
                        } label: {
                            Label("A continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        .tint(.indigo)

                        Button {
                            viewModel.enqueueLast(track)
                        } label: {
                            Label("Al final", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                        .tint(.orange)
                    }
                    .contextMenu {
                        Button {
                            viewModel.playTrack(track, fromPlaylistID: playlist.id)
                        } label: {
                            Label("Reproducir ahora", systemImage: "play.fill")
                        }
                        Button {
                            viewModel.enqueueNext(track)
                        } label: {
                            Label("Reproducir a continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        Button {
                            viewModel.enqueueLast(track)
                        } label: {
                            Label("Agregar al final", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            viewModel.loadPlaylistTracks(for: playlist.id, force: true)
        }
    }

    private struct StableTrackRow: Identifiable {
        let id: String
        let index: Int
        let track: QueueTrackPayload
    }

    private static func makeStableRows(_ tracks: [QueueTrackPayload]) -> [StableTrackRow] {
        var counts: [String: Int] = [:]
        return tracks.enumerated().map { idx, track in
            let occ = counts[track.id, default: 0]
            counts[track.id] = occ + 1
            return StableTrackRow(id: "\(track.id)#\(occ)", index: idx, track: track)
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
