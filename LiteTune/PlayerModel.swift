import Foundation
import SwiftUI

enum TrackSource: Hashable {
    case liked
    case playlist(SPlaylist)

    var title: String {
        switch self {
        case .liked: return "Liked Songs"
        case .playlist(let p): return p.name
        }
    }
}

@MainActor
final class PlayerModel: ObservableObject {
    let api: SpotifyAPI

    @Published private(set) var state: PlaybackState?
    @Published private(set) var fetchedAt = Date()
    @Published private(set) var devices: [SDevice] = []
    @Published private(set) var lyrics: Lyrics = .none
    @Published var showDevicePicker = false
    /// Error popup text. Anything that is just a "cancelled" request is dropped here,
    /// whichever part of the app it came from, so that popup can never appear.
    @Published var errorMessage: String? {
        didSet {
            if let message = errorMessage, message.lowercased().contains("cancel") { errorMessage = nil }
        }
    }

    /// Set by the app: wakes the Spotify app on this iPhone, starting the given URI ("" = last song).
    var wakeSpotify: ((String) -> Void)?
    /// A command that failed because Spotify wasn't running; retried when you come back to LiteTune.
    private var pendingAction: (() async throws -> Void)?
    private var pendingSince = Date.distantPast

    private var pollTask: Task<Void, Never>?
    private var lyricsURI: String?
    private var lyricsTask: Task<Void, Never>?

    init(api: SpotifyAPI) { self.api = api }

    /// Shows an error popup, except for "cancelled" requests. Those happen normally,
    /// e.g. when you keep typing in Search and the previous search is thrown away.
    func report(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        if (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled { return }
        if error.localizedDescription.lowercased().contains("cancel") { return }
        errorMessage = error.localizedDescription
    }

    // MARK: Polling (light: one request every 4 s, only while the app is open)

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refresh() async {
        guard let newState = try? await api.playbackState() else {
            if (try? await api.playbackState()) == nil { state = nil }
            return
        }
        state = newState
        fetchedAt = Date()
        if let item = newState.item, item.uri != lyricsURI { loadLyrics(for: item) }
    }

    /// Current position, moved forward locally between polls so the UI stays smooth.
    func progress(at date: Date) -> Int {
        guard let state else { return 0 }
        let base = state.progress_ms ?? 0
        let value = state.is_playing ? base + Int(date.timeIntervalSince(fetchedAt) * 1000) : base
        return min(value, state.item?.duration_ms ?? value)
    }

    // MARK: Controls

    func togglePlay() {
        guard var s = state else {
            run(wake: "") { try await self.api.resume() }
            return
        }
        let wasPlaying = s.is_playing
        s.progress_ms = progress(at: Date())
        s.is_playing.toggle()
        state = s
        fetchedAt = Date()
        run(wake: wasPlaying ? nil : "") { wasPlaying ? try await self.api.pause() : try await self.api.resume() }
    }

    func next() { run { try await self.api.next() } }
    func previous() { run { try await self.api.previous() } }

    func seek(to ms: Int) {
        if var s = state {
            s.progress_ms = ms
            state = s
            fetchedAt = Date()
        }
        run { try await self.api.seek(to: ms) }
    }

    func toggleShuffle() {
        let on = !(state?.shuffle_state ?? false)
        state?.shuffle_state = on
        run { try await self.api.setShuffle(on) }
    }

    func cycleRepeat() {
        let next: String
        switch state?.repeat_state ?? "off" {
        case "off": next = "context"
        case "context": next = "track"
        default: next = "off"
        }
        state?.repeat_state = next
        run { try await self.api.setRepeat(next) }
    }

    func setVolume(_ percent: Int) { run { try await self.api.setVolume(percent) } }

    func play(source: TrackSource, tracks: [STrack], index: Int) {
        switch source {
        case .playlist(let playlist):
            run(wake: tracks[index].uri) { try await self.api.play(contextURI: playlist.uri, offsetPosition: index) }
        case .liked:
            let uris = Array(tracks[index...].prefix(100)).map(\.uri)
            run(wake: uris.first ?? "") { try await self.api.play(uris: uris) }
        }
    }

    func play(track: STrack) {
        if let albumURI = track.album?.uri {
            run(wake: track.uri) { try await self.api.play(contextURI: albumURI, offsetURI: track.uri) }
        } else {
            run(wake: track.uri) { try await self.api.play(uris: [track.uri]) }
        }
    }

    func play(playlist: SPlaylist) {
        run(wake: playlist.uri) { try await self.api.play(contextURI: playlist.uri) }
    }

    /// After Spotify has been opened, LiteTune keeps running in the background for up to ~25 s,
    /// waits for this iPhone to show up as a Spotify device, and starts the music there by itself,
    /// so you don't have to press play inside Spotify.
    func autoPlayAfterWake() {
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: "StartSpotify") {
            UIApplication.shared.endBackgroundTask(taskID)
            taskID = .invalid
        }
        Task {
            defer {
                if taskID != .invalid { UIApplication.shared.endBackgroundTask(taskID) }
            }
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let devices = try? await api.devices() else { continue }
                guard let phone = devices.first(where: { $0.type == "Smartphone" && $0.id != nil }),
                      let id = phone.id else { continue }
                if let action = pendingAction {
                    pendingAction = nil
                    try? await api.transfer(to: id, play: false)
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    try? await action()
                } else if (try? await api.playbackState())?.is_playing != true {
                    try? await api.transfer(to: id, play: true)
                }
                await refresh()
                return
            }
        }
    }

    /// Called when LiteTune comes back to the front.
    func retryPendingIfNeeded() {
        guard let action = pendingAction, Date().timeIntervalSince(pendingSince) < 90 else { return }
        pendingAction = nil
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)   // give Spotify a moment to appear as a device
            try? await action()
            try? await Task.sleep(nanoseconds: 400_000_000)
            await refresh()
        }
    }

    // MARK: Devices

    func openDevicePicker() {
        showDevicePicker = true
        Task { await loadDevices() }
    }

    func loadDevices() async {
        do { devices = try await api.devices() }
        catch { report(error) }
    }

    func transfer(to device: SDevice) {
        guard let id = device.id else { return }
        run { try await self.api.transfer(to: id) }
    }

    /// Runs a command, then re-syncs.
    /// "No active device" means Spotify isn't running: if the command was a request to play (`wake` set),
    /// Spotify is started on this iPhone with that song, and the exact command is retried when you return.
    private func run(wake: String? = nil, _ action: @escaping () async throws -> Void) {
        Task {
            // For play requests, check first whether any Spotify device is awake.
            // If none is, start Spotify on this iPhone right away instead of waiting for an error.
            if let uri = wake, let devices = try? await api.devices(), !devices.contains(where: \.is_active) {
                startSpotify(uri, then: action)
                return
            }
            do {
                try await action()
                try? await Task.sleep(nanoseconds: 400_000_000)
                await refresh()
            } catch {
                if let uri = wake {
                    startSpotify(uri, then: action)
                } else if case APIError.http(404, _) = error {
                    openDevicePicker()
                } else {
                    report(error)
                    await refresh()
                }
            }
        }
    }

    private func startSpotify(_ uri: String, then action: @escaping () async throws -> Void) {
        pendingAction = action
        pendingSince = Date()
        startSpotifyHere(uri)
    }

    /// Opens Spotify on this iPhone (with the given song, or your last one).
    func startSpotifyHere(_ uri: String = "") {
        if let wakeSpotify {
            wakeSpotify(uri)
        } else if let url = URL(string: "spotify:") {
            UIApplication.shared.open(url)
        }
    }

    // MARK: Lyrics

    private func loadLyrics(for track: STrack) {
        lyricsURI = track.uri
        lyricsTask?.cancel()
        lyrics = .loading
        lyricsTask = Task { [weak self] in
            let result = await LyricsService.fetch(track: track)
            guard !Task.isCancelled, let self, self.lyricsURI == track.uri else { return }
            self.lyrics = result
        }
    }
}
