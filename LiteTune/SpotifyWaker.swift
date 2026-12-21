import Foundation
import SpotifyiOS
import UIKit

/// Starts the Spotify app on this iPhone.
/// Two methods:
///  - simple: opens Spotify directly. Works everywhere, including LiveContainer; you swipe back afterwards.
///  - sdk: Spotify's iOS SDK. Spotify opens for a moment and returns on its own (installed directly only).
@MainActor
final class SpotifyWaker: NSObject, ObservableObject {
    @Published var autoStart: Bool {
        didSet { UserDefaults.standard.set(autoStart, forKey: "resumeOnOpen") }
    }
    @Published var method: String {
        didSet { UserDefaults.standard.set(method, forKey: "wakeMethod") }
    }
    /// Plain-English result of the last attempt, shown in the app so problems are easy to report.
    @Published private(set) var status = "Not tried yet."

    private var appRemote: SPTAppRemote?
    private var lastWake = Date.distantPast

    override init() {
        autoStart = UserDefaults.standard.bool(forKey: "resumeOnOpen")
        method = UserDefaults.standard.string(forKey: "wakeMethod") ?? "simple"
        super.init()
    }

    /// Called whenever LiteTune comes to the front (only if "Resume music when LiteTune opens" is on).
    func wakeIfNeeded(player: PlayerModel, clientID: String) async {
        guard autoStart, !clientID.isEmpty else { return }
        guard Date().timeIntervalSince(lastWake) > 30 else { return }
        try? await Task.sleep(nanoseconds: 800_000_000)
        guard UIApplication.shared.applicationState == .active else { return }
        await player.refresh()
        if let state = player.state, state.is_playing {
            status = "Skipped: already playing on \(state.device?.name ?? "a device")."
            return
        }
        wake(clientID: clientID)
    }

    func wake(clientID: String, playURI: String = "") {
        lastWake = Date()
        status = "Starting Spotify (\(method == "sdk" ? "SDK" : "simple") method)…"
        if method == "sdk" && !clientID.isEmpty {
            wakeWithSDK(clientID: clientID, playURI: playURI)
        } else {
            openDirectly(playURI)
        }
    }

    /// Opens the Spotify app itself. If a song was picked, Spotify opens on it; LiteTune plays it
    /// properly (with the rest of the playlist) once you come back.
    private func openDirectly(_ playURI: String) {
        let target = playURI.hasPrefix("spotify:") ? playURI : "spotify:"
        guard let url = URL(string: target) else { return }
        UIApplication.shared.open(url, options: [:]) { [weak self] opened in
            Task { @MainActor in
                self?.status = opened
                    ? "Opened Spotify. Swipe back to LiteTune when you're ready."
                    : "iOS wouldn't open Spotify. Is the Spotify app installed?"
            }
        }
    }

    private func wakeWithSDK(clientID: String, playURI: String) {
        guard let redirect = URL(string: SpotifyAuth.redirectURI) else { return }
        let configuration = SPTConfiguration(clientID: clientID, redirectURL: redirect)
        let remote = SPTAppRemote(configuration: configuration, logLevel: .debug)
        appRemote = remote
        remote.authorizeAndPlayURI(playURI) { [weak self] installed in
            Task { @MainActor in
                guard let self else { return }
                if installed {
                    self.status = "Opened Spotify with the SDK, waiting for it to come back…"
                } else {
                    self.status = "The SDK couldn't find Spotify, so it was opened directly."
                    self.openDirectly(playURI)
                }
            }
        }
        // If the app never left the screen, the SDK did nothing: open Spotify directly instead.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if UIApplication.shared.applicationState == .active, self.status.hasPrefix("Starting") {
                self.status = "The SDK didn't respond, so Spotify was opened directly."
                self.openDirectly(playURI)
            }
        }
    }

    /// Spotify returns here via litetune://callback (SDK method, direct install only).
    func handle(_ url: URL) {
        guard let remote = appRemote else { return }
        let params = remote.authorizationParameters(from: url)
        if let error = params?[SPTAppRemoteErrorDescriptionKey] {
            status = "Spotify returned an error: \(error)"
        } else if params?[SPTAppRemoteAccessTokenKey] != nil {
            status = "Worked: Spotify started and sent you back."
        }
    }
}
