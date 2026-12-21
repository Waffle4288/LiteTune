import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var background: BackgroundStore
    @EnvironmentObject var theme: ThemeStore
    @EnvironmentObject var waker: SpotifyWaker
    @State private var scrubbing: Double?
    @State private var volume: Double?
    @State private var showLyrics = false

    var body: some View {
        NavigationStack {
            Group {
                if let item = player.state?.item {
                    content(item)
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .liteBackground()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { player.openDevicePicker() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "hifispeaker.2")
                            Text(player.state?.device?.name ?? "Devices").lineLimit(1)
                        }
                        .font(.subheadline)
                    }
                }
            }
            .fullScreenCover(isPresented: $showLyrics) {
                LyricsView()
                    .environmentObject(player)
                    .environmentObject(background)
                    .environmentObject(theme)
                    .themed(theme)
            }
        }
    }

    private func content(_ item: STrack) -> some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            Artwork(url: item.artURL(large: true), corner: 14)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 340)
                .shadow(color: .black.opacity(0.4), radius: 16, y: 8)

            VStack(spacing: 4) {
                Text(item.name).font(.title2.bold()).lineLimit(1)
                Text(item.subtitle).foregroundStyle(.secondary).lineLimit(1)
            }

            progress(item)
            controls

            if let device = player.state?.device, let percent = device.volume_percent, device.type != "Smartphone" {
                HStack {
                    Image(systemName: "speaker.fill")
                    Slider(
                        value: Binding(get: { volume ?? Double(percent) }, set: { volume = $0 }),
                        in: 0...100,
                        onEditingChanged: { editing in
                            if !editing, let v = volume { player.setVolume(Int(v)); volume = nil }
                        }
                    )
                    Image(systemName: "speaker.wave.3.fill")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Button { showLyrics = true } label: {
                Label("Lyrics", systemImage: "quote.bubble")
            }
            .buttonStyle(.bordered)
            Spacer(minLength: 0)
        }
    }

    private func progress(_ item: STrack) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let current = Double(player.progress(at: context.date))
            let duration = Double(max(item.duration_ms, 1))
            VStack(spacing: 2) {
                Slider(
                    value: Binding(get: { min(scrubbing ?? current, duration) }, set: { scrubbing = $0 }),
                    in: 0...duration,
                    onEditingChanged: { editing in
                        if !editing, let v = scrubbing { player.seek(to: Int(v)); scrubbing = nil }
                    }
                )
                HStack {
                    Text(formatTime(scrubbing ?? current))
                    Spacer()
                    Text(formatTime(duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        let playing = player.state?.is_playing ?? false
        let shuffle = player.state?.shuffle_state ?? false
        let repeatMode = player.state?.repeat_state ?? "off"
        return HStack(spacing: 34) {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(shuffle ? theme.accent : Color.primary)
            }
            Button { player.previous() } label: { Image(systemName: "backward.fill") }
            Button { player.togglePlay() } label: {
                Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 64))
            }
            Button { player.next() } label: { Image(systemName: "forward.fill") }
            Button { player.cycleRepeat() } label: {
                Image(systemName: repeatMode == "track" ? "repeat.1" : "repeat")
                    .foregroundStyle(repeatMode == "off" ? Color.primary : theme.accent)
            }
        }
        .font(.title2)
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "hifispeaker")
                .font(.system(size: 54))
                .foregroundStyle(.secondary)
            Text("Nothing playing").font(.title2.bold())
            Text("Start Spotify on this iPhone or another device, or pick something from your Library.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Choose a device") { player.openDevicePicker() }
                .buttonStyle(.borderedProminent)
            Button("Start Spotify on this iPhone") { player.startSpotifyHere() }
                .buttonStyle(.bordered)
            Text(waker.status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

struct LyricsView: View {
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            BackgroundView()
            VStack(spacing: 0) {
                header
                lyricsBody.frame(maxHeight: .infinity)
                footer
            }
        }
        .statusBarHidden()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Artwork(url: player.state?.item?.artURL(large: false), corner: 6)
                .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.state?.item?.name ?? "").font(.headline).lineLimit(1)
                Text(player.state?.item?.subtitle ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }

    @ViewBuilder
    private var lyricsBody: some View {
        switch player.lyrics {
        case .synced(let lines):
            // Updates only twice a second to stay light.
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let index = LyricsService.currentIndex(lines, at: player.progress(at: context.date) + 300)
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: theme.lyricsCentered ? .center : .leading, spacing: 18) {
                            ForEach(lines.indices, id: \.self) { i in
                                Text(lines[i].text.isEmpty ? "♪" : lines[i].text)
                                    .font(.system(size: theme.lyricSize, weight: .bold, design: theme.design))
                                    .foregroundStyle(i == index ? theme.lyricActive : theme.lyricInactive)
                                    .multilineTextAlignment(theme.lyricsCentered ? .center : .leading)
                                    .frame(maxWidth: .infinity, alignment: theme.lyricsCentered ? .center : .leading)
                                    .id(i)
                                    .onTapGesture { player.seek(to: lines[i].time) }
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 220)
                    }
                    .onChange(of: index) { newIndex in
                        guard newIndex >= 0 else { return }
                        withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(newIndex, anchor: .center) }
                    }
                    .onAppear {
                        if index >= 0 { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            }
        case .plain(let text):
            ScrollView(showsIndicators: false) {
                Text(text)
                    .font(.system(size: theme.lyricSize * 0.75, weight: .bold, design: theme.design))
                    .foregroundStyle(theme.lyricActive)
                    .multilineTextAlignment(theme.lyricsCentered ? .center : .leading)
                    .frame(maxWidth: .infinity, alignment: theme.lyricsCentered ? .center : .leading)
                    .padding(28)
            }
        case .loading:
            ProgressView()
        case .notFound, .none:
            Text("No lyrics found for this song.")
                .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack(spacing: 48) {
            Button { player.previous() } label: { Image(systemName: "backward.fill") }
            Button { player.togglePlay() } label: {
                Image(systemName: (player.state?.is_playing ?? false) ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 52))
            }
            Button { player.next() } label: { Image(systemName: "forward.fill") }
        }
        .font(.title2)
        .buttonStyle(.plain)
        .padding(.bottom, 24)
    }
}
