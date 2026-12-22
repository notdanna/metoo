import SwiftUI
import LiquidProtocol

struct PlaylistsQueueSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 12) {
                // Spotify/iOS 26 inspired Liquid Glass Header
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

                    LiquidGlassPillButton(title: "Listo") {
                        dismiss()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)

                Picker("Vista", selection: $selectedTab) {
                    Text("A continuación").tag(0)
                    Text("Playlists").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)

                if selectedTab == 0 {
                    queueList
                    bottomGlassControls
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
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

    private var headerSubtitle: String {
        if selectedTab == 0 {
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

    // MARK: - Bottom Liquid Glass Quick Actions (Shuffle, Repeat, Clear)

    private var bottomGlassControls: some View {
        LiquidGlassContainerView(spacing: 10) {
            HStack(spacing: 10) {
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
                    .font(.system(size: 17, weight: .semibold))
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
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    let nextIsCurrent = (index + 1 < tracks.count) && tracks[index + 1].isCurrent
                    Button {
                        if track.isCurrent {
                            viewModel.togglePlayPause()
                        } else {
                            viewModel.playTrack(track)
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
                            viewModel.playTrack(track)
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
                    Button {
                        viewModel.playPlaylist(playlist)
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistThumbnailView(playlistID: playlist.id, viewModel: viewModel)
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
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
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

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct PlaylistThumbnailView: View {
    let playlistID: String
    @ObservedObject var viewModel: RemoteViewModel

    var body: some View {
        Group {
            if let image = viewModel.cachedPlaylistThumbnail(for: playlistID) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.10)
                    Image(systemName: "music.note.list")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
        }
        .frame(width: 42, height: 42)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .onAppear {
            viewModel.loadPlaylistThumbnailIfNeeded(for: playlistID)
        }
    }
}
