import SwiftUI
import PhotosUI

struct SetupView: View {
    @EnvironmentObject var auth: SpotifyAuth
    @State private var clientID = ""

    private var trimmed: String { clientID.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("LiteTune").font(.largeTitle.bold())
                Text("A lightweight player for your Spotify account.")
                    .foregroundStyle(.secondary)

                GroupBox("1. Create your Spotify app") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("On the Spotify Developer Dashboard, tap Create app, tick Web API and iOS, and add this Redirect URI:")
                        HStack {
                            Text(SpotifyAuth.redirectURI).font(.body.monospaced())
                            Spacer()
                            Button("Copy") { UIPasteboard.general.string = SpotifyAuth.redirectURI }
                        }
                        Link("Open Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("2. Paste your Client ID") {
                    TextField("Client ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                }

                Button {
                    auth.clientID = trimmed
                    auth.login()
                } label: {
                    Text("Log in with Spotify").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(trimmed.count < 20)

                if let error = auth.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(24)
        }
        .liteBackground()
        .onAppear { clientID = auth.clientID }
    }
}

struct SettingsView: View {
    @EnvironmentObject var auth: SpotifyAuth
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var background: BackgroundStore
    @EnvironmentObject var waker: SpotifyWaker
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.openURL) private var openURL
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section("Background") {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Choose background image", systemImage: "photo")
                    }
                    if background.image != nil {
                        Button("Remove background", role: .destructive) { background.clear() }
                    }
                    VStack(alignment: .leading) {
                        Text("Darken")
                        Slider(value: $background.dim, in: 0...0.9)
                    }
                    VStack(alignment: .leading) {
                        Text("Blur")
                        Slider(value: $background.blur, in: 0...30)
                    }
                }

                ThemeSettingsSection()

                Section {
                    Picker("Start Spotify using", selection: $waker.method) {
                        Text("Simple (LiveContainer)").tag("simple")
                        Text("Spotify SDK (auto-return)").tag("sdk")
                    }
                    Toggle("Resume music when LiteTune opens", isOn: $waker.autoStart)
                    Button("Start Spotify now") { waker.wake(clientID: auth.clientID) }
                    Button("Choose device") { player.openDevicePicker() }
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Spotify only opens when you press play or pick a song and it isn't already running. Use Simple inside LiveContainer (swipe back afterwards). The SDK method returns on its own, but only when LiteTune is installed directly with SideStore.\n\nLast attempt: \(waker.status)")
                }

                Section("Account") {
                    LabeledContent("Client ID", value: String(auth.clientID.prefix(6)) + "…")
                    Button("Log out", role: .destructive) { auth.logout() }
                }

                Section {
                    Text("Lyrics come from LRCLIB, a free community lyrics database. Music plays through the Spotify app or one of your Spotify Connect devices.\n\nLiteTune build 8")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .liteBackground()
            .navigationTitle("Settings")
            .onChange(of: pickerItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        background.setImage(data)
                    }
                    pickerItem = nil
                }
            }
        }
    }
}

struct DevicePickerView: View {
    @EnvironmentObject var player: PlayerModel
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if player.devices.isEmpty {
                        Text("No devices found.").foregroundStyle(.secondary)
                    }
                    ForEach(player.devices, id: \.self) { device in
                        Button {
                            player.transfer(to: device)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: icon(for: device.type)).frame(width: 28)
                                VStack(alignment: .leading) {
                                    Text(device.name)
                                    Text(device.type).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if device.is_active { Image(systemName: "checkmark").foregroundStyle(theme.accent) }
                            }
                        }
                        .disabled(device.id == nil)
                    }
                } footer: {
                    Text("Don't see your iPhone? Open Spotify on it once, come back, and pull down to refresh.")
                }

                Section {
                    Button("Start Spotify on this iPhone") {
                        player.startSpotifyHere()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Play on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await player.loadDevices() }
        }
        .presentationDetents([.medium, .large])
    }

    private func icon(for type: String) -> String {
        switch type.lowercased() {
        case "computer": return "desktopcomputer"
        case "smartphone": return "iphone"
        case "speaker": return "hifispeaker"
        case "tv": return "tv"
        case "tablet": return "ipad"
        default: return "speaker.wave.2"
        }
    }
}
