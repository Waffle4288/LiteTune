import Foundation
import SpotifyiOS
import UIKit

/// Wakes the Spotify app on this iPhone using Spotify's iOS SDK.
/// Spotify opens for a moment, resumes your last song, and sends you straight back to LiteTune.
@MainActor
final class SpotifyWaker: NSObject, ObservableObject {
    @Published var autoStart: Bool {
        didSet { UserDefaults.standard.set(autoStart, forKey: "autoStartSpotify") }
    }

    private var appRemote: SPTAppRemote?
    private var lastWake = Date.distantPast

    override init() {
        autoStart = UserDefaults.standard.object(forKey: "autoStartSpotify") as? Bool ?? true
        super.init()
    }

    /// Called whenever LiteTune comes to the front. Only wakes Spotify if nothing is playing anywhere.
    func wakeIfNeeded(player: PlayerModel, clientID: String) async {
        guard autoStart, !clientID.isEmpty else { return }
        guard Date().timeIntervalSince(lastWake) > 30 else { return }   // never bounce back and forth
        await player.refresh()
        if player.state?.is_playing == true { return }                  // already playing (phone or PC)
        wake(clientID: clientID)
    }

    func wake(clientID: String) {
        lastWake = Date()
        guard let redirect = URL(string: SpotifyAuth.redirectURI) else { return }
        let configuration = SPTConfiguration(clientID: clientID, redirectURL: redirect)
        let remote = SPTAppRemote(configuration: configuration, logLevel: .none)
        appRemote = remote
        remote.authorizeAndPlayURI("") { installed in
            if !installed, let url = URL(string: "spotify:") {
                UIApplication.shared.open(url)
            }
        }
    }

    /// Spotify returns here via litetune://callback. Nothing else to do: playback has started.
    func handle(_ url: URL) {
        _ = appRemote?.authorizationParameters(from: url)
    }
}
