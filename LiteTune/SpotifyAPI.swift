import Foundation

// MARK: - Models

struct SImage: Decodable, Hashable { let url: String }
struct SArtist: Decodable, Hashable { let name: String }
struct SShow: Decodable, Hashable { let name: String }

struct SAlbum: Decodable, Hashable {
    let name: String
    let uri: String?
    let images: [SImage]?
}

/// A track or podcast episode.
struct STrack: Decodable, Hashable {
    let id: String?
    let uri: String
    let name: String
    let duration_ms: Int
    let artists: [SArtist]?
    let album: SAlbum?
    let images: [SImage]?
    let show: SShow?

    var subtitle: String {
        if let artists, !artists.isEmpty { return artists.map(\.name).joined(separator: ", ") }
        return show?.name ?? ""
    }

    /// Spotify lists images largest first.
    func artURL(large: Bool) -> String? {
        let list = album?.images ?? images ?? []
        return large ? list.first?.url : list.last?.url
    }
}

struct SOwner: Decodable, Hashable { let display_name: String? }

struct SPlaylist: Decodable, Hashable {
    let id: String
    let name: String
    let uri: String
    let images: [SImage]?
    let owner: SOwner?
}

struct SDevice: Decodable, Hashable {
    let id: String?
    let name: String
    let type: String
    let is_active: Bool
    let volume_percent: Int?
}

struct PlaybackState: Decodable {
    var is_playing: Bool
    var progress_ms: Int?
    var item: STrack?
    var device: SDevice?
    var shuffle_state: Bool?
    var repeat_state: String?
}

/// Decodes an array, skipping elements that are null or don't match.
struct LossyArray<T: Decodable>: Decodable {
    let values: [T]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [T] = []
        while !container.isAtEnd {
            if (try? container.decodeNil()) == true { continue }
            if let value = try? container.decode(T.self) {
                out.append(value)
            } else if (try? container.decode(Skip.self)) == nil {
                break
            }
        }
        values = out
    }

    private struct Skip: Decodable {}
}

struct Paging<T: Decodable>: Decodable {
    let items: LossyArray<T>
    let next: String?
}

/// Entry in a playlist or saved-tracks list. Spotify renamed `track` to `item` in 2026; accept both.
struct ListEntry: Decodable {
    let track: STrack?
    let item: STrack?
    var value: STrack? { item ?? track }

    private enum CodingKeys: String, CodingKey { case track, item }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track = try? c.decodeIfPresent(STrack.self, forKey: .track)
        item = try? c.decodeIfPresent(STrack.self, forKey: .item)
    }
}

private struct DevicesResponse: Decodable { let devices: [SDevice] }
private struct SearchResponse: Decodable {
    let tracks: Paging<STrack>?
    let playlists: Paging<SPlaylist>?
}

enum APIError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .http(403, let message):
            return "Spotify refused that (403). \(message)"
        case .http(429, _):
            return "Spotify is rate-limiting requests. Wait a moment and try again."
        case .http(let code, let message):
            return message.isEmpty ? "Spotify error \(code)." : message
        }
    }
}

// MARK: - API client

@MainActor
final class SpotifyAPI {
    let auth: SpotifyAuth
    private let base = "https://api.spotify.com/v1/"

    init(auth: SpotifyAuth) { self.auth = auth }

    @discardableResult
    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> (Data, Int) {
        var components = URLComponents(string: base + path)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        let token = try await auth.validAccessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if method != "GET" {
            request.httpBody = Data()
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code >= 400 { throw APIError.http(code, Self.message(from: data)) }
        return (data, code)
    }

    private static func message(from data: Data) -> String {
        struct Wrapper: Decodable {
            struct Inner: Decodable { let message: String?; let reason: String? }
            let error: Inner?
        }
        guard let wrapper = try? JSONDecoder().decode(Wrapper.self, from: data) else { return "" }
        return wrapper.error?.message ?? ""
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Player

    func playbackState() async throws -> PlaybackState? {
        let (data, code) = try await request("GET", "me/player", query: [URLQueryItem(name: "additional_types", value: "track,episode")])
        if code == 204 || data.isEmpty { return nil }
        return try decode(PlaybackState.self, data)
    }

    func devices() async throws -> [SDevice] {
        let (data, _) = try await request("GET", "me/player/devices")
        return try decode(DevicesResponse.self, data).devices
    }

    func play(contextURI: String? = nil, uris: [String]? = nil, offsetPosition: Int? = nil, offsetURI: String? = nil, deviceID: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let contextURI { body["context_uri"] = contextURI }
        if let uris { body["uris"] = uris }
        if let offsetPosition { body["offset"] = ["position": offsetPosition] }
        else if let offsetURI { body["offset"] = ["uri": offsetURI] }
        let query = deviceID.map { [URLQueryItem(name: "device_id", value: $0)] } ?? []
        try await request("PUT", "me/player/play", query: query, body: body.isEmpty ? nil : body)
    }

    func resume() async throws { try await request("PUT", "me/player/play") }
    func pause() async throws { try await request("PUT", "me/player/pause") }
    func next() async throws { try await request("POST", "me/player/next") }
    func previous() async throws { try await request("POST", "me/player/previous") }

    func seek(to ms: Int) async throws {
        try await request("PUT", "me/player/seek", query: [URLQueryItem(name: "position_ms", value: String(max(ms, 0)))])
    }

    func setShuffle(_ on: Bool) async throws {
        try await request("PUT", "me/player/shuffle", query: [URLQueryItem(name: "state", value: on ? "true" : "false")])
    }

    func setRepeat(_ mode: String) async throws {
        try await request("PUT", "me/player/repeat", query: [URLQueryItem(name: "state", value: mode)])
    }

    func setVolume(_ percent: Int) async throws {
        try await request("PUT", "me/player/volume", query: [URLQueryItem(name: "volume_percent", value: String(percent))])
    }

    func transfer(to deviceID: String, play: Bool = true) async throws {
        try await request("PUT", "me/player", body: ["device_ids": [deviceID], "play": play])
    }

    // MARK: Library

    func myPlaylists() async throws -> [SPlaylist] {
        var all: [SPlaylist] = []
        var offset = 0
        while offset < 1000 {
            let (data, _) = try await request("GET", "me/playlists", query: [
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: String(offset)),
            ])
            let page = try decode(Paging<SPlaylist>.self, data)
            all += page.items.values
            if page.next == nil { break }
            offset += 50
        }
        return all
    }

    func playlistTracks(_ playlistID: String) async throws -> [STrack] {
        try await pagedEntries("playlists/\(playlistID)/items", limit: 50, max: 500)
    }

    func likedTracks() async throws -> [STrack] {
        try await pagedEntries("me/tracks", limit: 50, max: 500)
    }

    private func pagedEntries(_ path: String, limit: Int, max: Int) async throws -> [STrack] {
        var all: [STrack] = []
        var offset = 0
        while offset < max {
            let (data, _) = try await request("GET", path, query: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
            ])
            let page = try decode(Paging<ListEntry>.self, data)
            all += page.items.values.compactMap(\.value)
            if page.next == nil { break }
            offset += limit
        }
        return all
    }

    func search(_ text: String) async throws -> (tracks: [STrack], playlists: [SPlaylist]) {
        // New developer apps are limited to 10 results per type.
        let (data, _) = try await request("GET", "search", query: [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "type", value: "track,playlist"),
            URLQueryItem(name: "limit", value: "10"),
        ])
        let response = try decode(SearchResponse.self, data)
        return (response.tracks?.items.values ?? [], response.playlists?.items.values ?? [])
    }
}
