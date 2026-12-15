import SwiftUI
import LiquidProtocol

struct SearchSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 12) {
                // Translucent Liquid Glass Header
                HStack {
                    Text("Biblioteca")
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

                // Uniform Liquid Glass Search Bar
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.6))

                    TextField(
                        "",
                        text: $query,
                        prompt: Text("Buscar en tu biblioteca").foregroundStyle(.white.opacity(0.5))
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
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                )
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
                .background(.thinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.black.opacity(0.14))
        .onChange(of: query) { _, newValue in
            viewModel.searchLibraryDebounced(query: newValue)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isSearchFocused = true
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(28)
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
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
                    ProgressView("Buscando en tu Mac…")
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
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .listRowBackground(Color.clear)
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
