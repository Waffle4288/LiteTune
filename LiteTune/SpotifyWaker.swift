import Foundation
import SpotifyiOS
import UIKit

/// Wakes the Spotify app on this iPhone using Spotify's iOS SDK.
/// Spotify opens for a moment, resumes your last song, and sends you straight back to LiteTune.
@MainActor
final class SpotifyWaker: NSObject, ObservableObject {
    @Published var autoStart: Bool {
        didSet { UserDefaults.standard.set(autoStart, forKey: "resumeOnOpen") }
    }
    /// Plain-English result of the last attempt, shown in Settings so problems are easy to report.
    @Published private(set) var status = "Not tried yet."

    private var appRemote: SPTAppRemote?
    private var lastWake = Date.distantPast

    override init() {
        autoStart = UserDefaults.standard.bool(forKey: "resumeOnOpen")   // off unless you turn it on
        super.init()
    }

    /// Called whenever LiteTune comes to the front. Only wakes Spotify if nothing is playing anywhere.
    func wakeIfNeeded(player: PlayerModel, clientID: String) async {
        guard autoStart, !clientID.isEmpty else { return }
        guard Date().timeIntervalSince(lastWake) > 30 else { return }   // never bounce back and forth
        // Let the app finish appearing first; iOS ignores app switches during launch.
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
        guard let redirect = URL(string: SpotifyAuth.redirectURI) else { return }
        let configuration = SPTConfiguration(clientID: clientID, redirectURL: redirect)
        let remote = SPTAppRemote(configuration: configuration, logLevel: .debug)
        appRemote = remote
        status = "Asking Spotify to start…"
        remote.authorizeAndPlayURI(playURI) { [weak self] installed in
            Task { @MainActor in
                guard let self else { return }
                if installed {
                    self.status = "Opened Spotify, waiting for it to come back…"
                } else {
                    self.status = "The Spotify SDK couldn't find the Spotify app, so it was opened the normal way."
                    if let url = URL(string: "spotify:") { await UIApplication.shared.open(url) }
                }
            }
        }
        // If the app never left the screen, the SDK did nothing: open Spotify directly instead.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if UIApplication.shared.applicationState == .active, self.status.hasPrefix("Asking") {
                self.status = "The Spotify SDK didn't respond, so Spotify was opened the normal way (no auto-return)."
                if let url = URL(string: "spotify:") { await UIApplication.shared.open(url) }
            }
        }
    }

    /// Spotify returns here via litetune://callback.
    func handle(_ url: URL) {
        guard let remote = appRemote else { return }
        let params = remote.authorizationParameters(from: url)
        if let error = params?[SPTAppRemoteErrorDescriptionKey] {
            status = "Spotify returned an error: \(error)"
        } else if params?[SPTAppRemoteAccessTokenKey] != nil {
            status = "Worked: Spotify started and sent you back."
        } else {
            status = "Spotify came back without details: \(url.absoluteString.prefix(80))"
        }
    }
}
