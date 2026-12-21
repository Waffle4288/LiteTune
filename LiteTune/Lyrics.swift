import Foundation

struct LyricLine: Hashable {
    let time: Int   // milliseconds
    let text: String
}

enum Lyrics: Equatable {
    case none
    case loading
    case synced([LyricLine])
    case plain(String)
    case notFound
}

/// Looks up lyrics for the playing song on LRCLIB (lrclib.net), a free community lyrics database.
enum LyricsService {
    private struct Result: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let instrumental: Bool?
    }

    static func fetch(track: STrack) async -> Lyrics {
        let artist = track.artists?.first?.name ?? ""

        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [
            URLQueryItem(name: "track_name", value: track.name),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: track.album?.name ?? ""),
            URLQueryItem(name: "duration", value: String(track.duration_ms / 1000)),
        ]
        if let result: Result = await get(exact.url!), let lyrics = convert(result) {
            return lyrics
        }

        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [
            URLQueryItem(name: "track_name", value: track.name),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        if let results: [Result] = await get(search.url!) {
            if let synced = results.first(where: { !($0.syncedLyrics ?? "").isEmpty }), let lyrics = convert(synced) {
                return lyrics
            }
            for result in results {
                if let lyrics = convert(result) { return lyrics }
            }
        }
        return .notFound
    }

    private static func convert(_ result: Result) -> Lyrics? {
        if result.instrumental == true { return .plain("♪ Instrumental ♪") }
        if let synced = result.syncedLyrics, !synced.isEmpty {
            let lines = parse(synced)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = result.plainLyrics, !plain.isEmpty { return .plain(plain) }
        return nil
    }

    private static func get<T: Decodable>(_ url: URL) async -> T? {
        var request = URLRequest(url: url)
        request.setValue("LiteTune/1.0 (personal iOS app)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: result.0)
    }

    /// Parses LRC text: lines like "[01:23.45] words".
    static func parse(_ lrc: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var line = raw
            var times: [Int] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let tag = line[line.index(after: line.startIndex)..<close]
                if let time = parseTime(tag) { times.append(time) }
                line = line[line.index(after: close)...]
            }
            let text = line.trimmingCharacters(in: .whitespaces)
            for time in times { out.append(LyricLine(time: time, text: text)) }
        }
        return out.sorted { $0.time < $1.time }
    }

    private static func parseTime(_ tag: Substring) -> Int? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60_000 + Int(seconds * 1000)
    }

    /// Index of the line being sung at `ms`, or -1 before the first line.
    static func currentIndex(_ lines: [LyricLine], at ms: Int) -> Int {
        var low = 0, high = lines.count - 1, found = -1
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= ms { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }
}
