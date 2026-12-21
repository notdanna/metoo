import SwiftUI
import LiquidProtocol

struct SearchSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 14) {
                // Native iOS 26 Liquid Glass Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Biblioteca")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Búsqueda rápida en tu Mac")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.62))
                    }

                    Spacer()

                    LiquidGlassPillButton(title: "Listo") {
                        dismiss()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)

                // Native Liquid Glass Capsule Search Bar (iOS 26 style)
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.68))

                    TextField(
                        "",
                        text: $query,
                        prompt: Text("Canciones, artistas o álbumes").foregroundStyle(.white.opacity(0.46))
                    )
                    .focused($isSearchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .foregroundStyle(.white)
                    .onSubmit {
                        viewModel.searchLibraryDebounced(query: query)
                    }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            viewModel.searchLibraryDebounced(query: "")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .liquidGlassCapsuleSurface(interactive: true)
                .padding(.horizontal, 20)

                libraryResultsList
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
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: query) { _, newValue in
            viewModel.searchLibraryDebounced(query: newValue)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                isSearchFocused = true
            }
        }
        .liquidGlassSheet(detents: [.fraction(0.84), .large])
    }

    private var libraryResultsList: some View {
        List {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView(
                    "Busca en tu biblioteca",
                    systemImage: "magnifyingglass",
                    description: Text("Desliza a la derecha para reproducir a continuación o mantén pulsado para agregar al final.")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if viewModel.isSearchingLibrary && viewModel.librarySearchResults.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("Buscando…")
                        .tint(.white)
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if viewModel.librarySearchResults.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(viewModel.librarySearchResults) { track in
                    Button {
                        viewModel.playTrack(track)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(trackSubtitle(track))
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.62))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(formatDuration(track.duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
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
                            viewModel.playTrack(track)
                            dismiss()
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

    private func trackSubtitle(_ track: QueueTrackPayload) -> String {
        if track.album.isEmpty {
            return track.artist
        }
        return "\(track.artist) — \(track.album)"
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
