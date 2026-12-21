import SwiftUI

@main
struct LiteTuneApp: App {
    @StateObject private var auth: SpotifyAuth
    @StateObject private var player: PlayerModel
    @StateObject private var background = BackgroundStore()
    @StateObject private var waker = SpotifyWaker()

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
                .preferredColorScheme(.dark)
                .onOpenURL { url in waker.handle(url) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var auth: SpotifyAuth

    var body: some View {
        if auth.isLoggedIn && !auth.clientID.isEmpty {
            MainTabs()
        } else {
            SetupView()
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject var auth: SpotifyAuth
    @EnvironmentObject var waker: SpotifyWaker
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var background: BackgroundStore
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
        }
        .alert("Spotify", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        .onAppear { player.startPolling() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { player.startPolling() } else { player.stopPolling() }
        }
        .task(id: scenePhase) {
            // Opening LiteTune quietly starts Spotify if nothing is playing yet.
            if scenePhase == .active { await waker.wakeIfNeeded(player: player, clientID: auth.clientID) }
        }
    }
}
