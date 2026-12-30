import SwiftUI
import LiquidProtocol

private enum SearchCategoryFilter: String, CaseIterable, Identifiable {
    case all
    case songs
    case albums
    case artists
    case playlists

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .all: return "Todo"
        case .songs: return "Canciones"
        case .albums: return "Álbumes"
        case .artists: return "Artistas"
        case .playlists: return "Playlists"
        }
    }
}

private struct AlbumSearchGroup: Identifiable {
    let id: String
    let name: String
    let artist: String
    let tracks: [QueueTrackPayload]
}

private struct ArtistSearchGroup: Identifiable {
    let id: String
    let name: String
    let albumCount: Int
    let tracks: [QueueTrackPayload]
}

struct SearchSheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var selectedFilter: SearchCategoryFilter = .all
    @State private var selectedArtistDetail: ArtistSearchGroup?
    @FocusState private var isSearchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingPlaylists: [PlaylistPayload] {
        guard !trimmedQuery.isEmpty else { return [] }
        let folded = trimmedQuery.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return viewModel.playlists.filter {
            $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(folded)
        }
    }

    private var groupedAlbums: [AlbumSearchGroup] {
        var buckets: [String: [QueueTrackPayload]] = [:]
        var order: [String] = []
        for track in viewModel.librarySearchResults where !track.album.isEmpty {
            let key = track.album.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(track)
        }
        return order.compactMap { key in
            guard let items = buckets[key], let first = items.first else { return nil }
            let sorted = items.sorted { $0.trackNumber < $1.trackNumber }
            return AlbumSearchGroup(id: key, name: first.album, artist: first.artist, tracks: sorted)
        }
    }

    private var groupedArtists: [ArtistSearchGroup] {
        var buckets: [String: [QueueTrackPayload]] = [:]
        var order: [String] = []
        for track in viewModel.librarySearchResults where !track.artist.isEmpty {
            let key = track.artist.lowercased()
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(track)
        }
        return order.compactMap { key in
            guard let items = buckets[key], let first = items.first else { return nil }
            let albumSet = Set(items.map { $0.album.lowercased() }.filter { !$0.isEmpty })
            return ArtistSearchGroup(id: key, name: first.artist, albumCount: albumSet.count, tracks: items)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 12) {
                if let artistDetail = selectedArtistDetail {
                    artistDetailHeader(artistDetail)
                    artistDetailTracksList(artistDetail)
                } else {
                    mainSearchHeader
                    searchBar
                    categoryFilterBar
                    libraryResultsList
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
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(
            LinearGradient(
                colors: [
                    viewModel.primaryGlowColor.opacity(0.24),
                    Color.black.opacity(0.22),
                    viewModel.secondaryGlowColor.opacity(0.26)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .onChange(of: query) { _, newValue in
            viewModel.searchLibraryDebounced(query: newValue)
        }
        .onAppear {
            // Focus immediately so the keyboard and full-height frosted sheet rise together
            // without a two-step partial-to-large detent snap or transparent-to-gray flash.
            isSearchFocused = true
            if query.isEmpty {
                viewModel.searchLibraryDebounced(query: "")
            }
            if viewModel.playlists.isEmpty {
                viewModel.loadPlaylists()
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground(.ultraThinMaterial)
        .preferredColorScheme(.dark)
    }

    // MARK: - Headers & Search Bar

    private var mainSearchHeader: some View {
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
    }

    private func artistDetailHeader(_ artist: ArtistSearchGroup) -> some View {
        HStack(alignment: .center, spacing: 10) {
            LiquidGlassPillButton(title: "", isIconOnly: true, systemImage: "chevron.left") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedArtistDetail = nil
                }
            }
            .accessibilityLabel("Volver")

            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(artist.tracks.count) canciones")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.64))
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
                        viewModel.playArtist(name: artist.name)
                        dismiss()
                    }
                    .accessibilityLabel("Reproducir artista")

                    LiquidGlassPillButton(title: "Listo") {
                        dismiss()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))

            TextField(
                "",
                text: $query,
                prompt: Text("Canciones, artistas, álbumes o playlists").foregroundStyle(.white.opacity(0.46))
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
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchCategoryFilter.allCases) { filter in
                    let active = (selectedFilter == filter)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedFilter = filter
                        }
                    } label: {
                        Text(filter.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(active ? Color.black.opacity(0.90) : Color.white.opacity(0.84))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 7)
                            .background(
                                active ? Color.white.opacity(0.90) : Color.white.opacity(0.12),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(active ? 0.0 : 0.18), lineWidth: 0.7)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Results List

    private var libraryResultsList: some View {
        List {
            if trimmedQuery.isEmpty {
                ContentUnavailableView(
                    "Busca en tu biblioteca",
                    systemImage: "magnifyingglass",
                    description: Text("Filtra por canciones, álbumes, artistas o playlists. Desliza a la derecha para agregar a la cola.")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if selectedFilter != .playlists && viewModel.isSearchingLibrary && viewModel.librarySearchResults.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("Buscando…")
                        .tint(.white)
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if hasNoResultsForCurrentFilter {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                // Playlists section
                if (selectedFilter == .all || selectedFilter == .playlists), !matchingPlaylists.isEmpty {
                    Section {
                        ForEach(matchingPlaylists.prefix(selectedFilter == .all ? 4 : 30)) { playlist in
                            Button {
                                isSearchFocused = false
                                viewModel.playPlaylist(playlist)
                                dismiss()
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

                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.white.opacity(0.76))
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(Color.white.opacity(0.10))
                        }
                    } header: {
                        sectionHeader("Playlists")
                    }
                }

                // Albums section
                if (selectedFilter == .all || selectedFilter == .albums), !groupedAlbums.isEmpty {
                    Section {
                        ForEach(groupedAlbums.prefix(selectedFilter == .all ? 4 : 30)) { album in
                            Button {
                                isSearchFocused = false
                                viewModel.playAlbum(name: album.name, artist: nil)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "square.stack")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.82))
                                        .frame(width: 34, height: 34)
                                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(album.artist)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.62))
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.white.opacity(0.76))
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(Color.white.opacity(0.10))
                        }
                    } header: {
                        sectionHeader("Álbumes")
                    }
                }

                // Artists section
                if (selectedFilter == .all || selectedFilter == .artists), !groupedArtists.isEmpty {
                    Section {
                        ForEach(groupedArtists.prefix(selectedFilter == .all ? 4 : 30)) { artist in
                            HStack(spacing: 12) {
                                Button {
                                    isSearchFocused = false
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        selectedArtistDetail = artist
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "person.wave.2")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white.opacity(0.82))
                                            .frame(width: 34, height: 34)
                                            .background(Color.white.opacity(0.12), in: Circle())

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(artist.name)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text("\(artist.tracks.count) canciones")
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.62))
                                        }

                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    isSearchFocused = false
                                    viewModel.playArtist(name: artist.name)
                                    dismiss()
                                } label: {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.white.opacity(0.76))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(Color.white.opacity(0.10))
                        }
                    } header: {
                        sectionHeader("Artistas")
                    }
                }

                // Songs section
                if (selectedFilter == .all || selectedFilter == .songs), !viewModel.librarySearchResults.isEmpty {
                    Section {
                        ForEach(Array(viewModel.librarySearchResults.enumerated()), id: \.offset) { _, track in
                            trackRow(track)
                        }
                    } header: {
                        if selectedFilter == .all {
                            sectionHeader("Canciones")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private func artistDetailTracksList(_ artist: ArtistSearchGroup) -> some View {
        List {
            ForEach(Array(artist.tracks.enumerated()), id: \.offset) { _, track in
                trackRow(track)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func trackRow(_ track: QueueTrackPayload) -> some View {
        Button {
            isSearchFocused = false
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
                isSearchFocused = false
                viewModel.playTrack(track)
                dismiss()
            } label: {
                Label("Reproducir ahora", systemImage: "play.fill")
            }

            if !track.album.isEmpty {
                Button {
                    isSearchFocused = false
                    viewModel.playAlbum(name: track.album, artist: track.artist)
                    dismiss()
                } label: {
                    Label("Reproducir álbum", systemImage: "square.stack")
                }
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

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white.opacity(0.58))
            .textCase(.uppercase)
    }

    private var hasNoResultsForCurrentFilter: Bool {
        switch selectedFilter {
        case .all:
            return viewModel.librarySearchResults.isEmpty && matchingPlaylists.isEmpty
        case .songs:
            return viewModel.librarySearchResults.isEmpty
        case .albums:
            return groupedAlbums.isEmpty
        case .artists:
            return groupedArtists.isEmpty
        case .playlists:
            return matchingPlaylists.isEmpty
        }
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
