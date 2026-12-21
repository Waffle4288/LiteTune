import SwiftUI

struct TrackRow: View {
    let track: STrack
    let isCurrent: Bool
    @EnvironmentObject var theme: ThemeStore

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: track.artURL(large: false), corner: 4)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .foregroundStyle(isCurrent ? theme.accent : Color.primary)
                    .lineLimit(1)
                Text(track.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(formatTime(Double(track.duration_ms)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

struct PlaylistRow: View {
    let playlist: SPlaylist

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: playlist.images?.last?.url, corner: 4)
                .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).lineLimit(1)
                if let owner = playlist.owner?.display_name {
                    Text(owner).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var theme: ThemeStore
    @State private var playlists: [SPlaylist] = []
    @State private var loading = false

    var body: some View {
        NavigationStack {
            List {
                NavigationLink { TrackListView(source: .liked) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "heart.fill")
                            .font(.title3)
                            .frame(width: 50, height: 50)
                            .background(theme.accent.opacity(0.35), in: RoundedRectangle(cornerRadius: 4))
                        Text("Liked Songs")
                    }
                }
                .listRowBackground(Color.clear)

                ForEach(playlists, id: \.id) { playlist in
                    NavigationLink { TrackListView(source: .playlist(playlist)) } label: {
                        PlaylistRow(playlist: playlist)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .liteBackground()
            .navigationTitle("Library")
            .overlay { if loading && playlists.isEmpty { ProgressView() } }
            .task { if playlists.isEmpty { await load() } }
            .refreshable { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { playlists = try await player.api.myPlaylists() }
        catch { player.report(error) }
    }
}

struct TrackListView: View {
    let source: TrackSource
    @EnvironmentObject var player: PlayerModel
    @State private var tracks: [STrack] = []
    @State private var loading = true

    var body: some View {
        List {
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                Button {
                    player.play(source: source, tracks: tracks, index: index)
                } label: {
                    TrackRow(track: track, isCurrent: player.state?.item?.uri == track.uri)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .liteBackground()
        .navigationTitle(source.title)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if loading { ProgressView() }
            else if tracks.isEmpty { Text("No songs here.").foregroundStyle(.secondary) }
        }
        .toolbar {
            if case .playlist(let playlist) = source {
                Button { player.play(playlist: playlist) } label: { Image(systemName: "play.fill") }
            }
        }
        .task { if tracks.isEmpty { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            switch source {
            case .liked: tracks = try await player.api.likedTracks()
            case .playlist(let p): tracks = try await player.api.playlistTracks(p.id)
            }
        } catch {
            player.report(error)
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var player: PlayerModel
    @State private var query = ""
    @State private var tracks: [STrack] = []
    @State private var playlists: [SPlaylist] = []

    var body: some View {
        NavigationStack {
            List {
                if !tracks.isEmpty {
                    Section("Songs") {
                        ForEach(tracks, id: \.uri) { track in
                            Button { player.play(track: track) } label: {
                                TrackRow(track: track, isCurrent: player.state?.item?.uri == track.uri)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    }
                }
                if !playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(playlists, id: \.id) { playlist in
                            NavigationLink { TrackListView(source: .playlist(playlist)) } label: {
                                PlaylistRow(playlist: playlist)
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .liteBackground()
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Songs or playlists")
            .task(id: query) {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                await search()
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { tracks = []; playlists = []; return }
        do {
            let result = try await player.api.search(text)
            guard !Task.isCancelled else { return }   // you've typed more since; a newer search is coming
            tracks = result.tracks
            playlists = result.playlists
        } catch {
            player.report(error)
        }
    }
}
