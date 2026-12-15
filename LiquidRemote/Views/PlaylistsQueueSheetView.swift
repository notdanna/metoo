import SwiftUI
import LiquidProtocol

struct PlaylistsQueueSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0

    var body: some View {
        VStack(spacing: 12) {
            // Translucent Liquid Glass Header (No opaque NavigationStack background)
            HStack {
                Text(selectedTab == 0 ? (viewModel.currentPlaylistName ?? "Cola actual") : "Playlists")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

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

            Picker("Vista", selection: $selectedTab) {
                Text("A continuación").tag(0)
                Text("Playlists").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)

            if selectedTab == 0 {
                queueList
            } else {
                playlistsList
            }
        }
        .background(Color.black.opacity(0.14))
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(28)
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
        .onAppear {
            if viewModel.playlists.isEmpty {
                viewModel.loadPlaylists()
            }
        }
    }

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
                ForEach(viewModel.queueTracks) { track in
                    Button {
                        viewModel.playTrack(track)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: track.isCurrent ? "waveform" : "music.note")
                                .foregroundStyle(track.isCurrent ? Color.white : Color.white.opacity(0.55))
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.name)
                                    .font(.body.weight(track.isCurrent ? .bold : .regular))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.62))
                                    .lineLimit(1)
                            }

                            Spacer()

                            Text(formatDuration(track.duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .listRowBackground(track.isCurrent ? Color.white.opacity(0.10) : Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.12))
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
                            Image(systemName: "music.note.list")
                                .foregroundStyle(.white.opacity(0.85))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.white)
                                Text("\(playlist.trackCount) canciones")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            Spacer()
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.12))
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
