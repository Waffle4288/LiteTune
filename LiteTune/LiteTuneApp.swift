import SwiftUI

@main
struct LiteTuneApp: App {
    @StateObject private var auth: SpotifyAuth
    @StateObject private var player: PlayerModel
    @StateObject private var background = BackgroundStore()
    @StateObject private var waker = SpotifyWaker()
    @StateObject private var theme = ThemeStore()

    init() {
        let auth = SpotifyAuth()
        _auth = StateObject(wrappedValue: auth)
        _player = StateObject(wrappedValue: PlayerModel(api: SpotifyAPI(auth: auth)))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(player)
                .environmentObject(background)
                .environmentObject(waker)
                .environmentObject(theme)
                .preferredColorScheme(.dark)
                .onOpenURL { url in waker.handle(url) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var auth: SpotifyAuth
    @EnvironmentObject var theme: ThemeStore

    var body: some View {
        Group {
            if auth.isLoggedIn && !auth.clientID.isEmpty {
                MainTabs()
            } else {
                SetupView()
            }
        }
        .themed(theme)
    }
}

struct MainTabs: View {
    @EnvironmentObject var auth: SpotifyAuth
    @EnvironmentObject var waker: SpotifyWaker
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var background: BackgroundStore
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            NowPlayingView()
                .tabItem { Label("Playing", systemImage: "play.circle") }
            LibraryView()
                .tabItem { Label("Library", systemImage: "music.note.list") }
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .sheet(isPresented: $player.showDevicePicker) {
            DevicePickerView()
                .environmentObject(player)
                .environmentObject(background)
                .environmentObject(theme)
                .themed(theme)
        }
        .alert("Spotify", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        .onAppear {
            let waker = waker
            let auth = auth
            let player = player
            player.wakeSpotify = { uri in
                waker.wake(clientID: auth.clientID, playURI: uri)
                // The SDK starts the music itself; the simple method needs LiteTune to do it.
                if waker.method != "sdk" { player.autoPlayAfterWake() }
            }
            player.startPolling()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                player.startPolling()
                player.retryPendingIfNeeded()
            } else {
                player.stopPolling()
            }
        }
        .task(id: scenePhase) {
            // Opening LiteTune quietly starts Spotify if nothing is playing yet.
            if scenePhase == .active { await waker.wakeIfNeeded(player: player, clientID: auth.clientID) }
        }
    }
}
