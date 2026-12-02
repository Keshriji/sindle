import Foundation

struct LyricLine: Equatable { let t: Double; let s: String }

/// Time-synced lyrics from LRCLIB (https://lrclib.net), no API key needed.
///
/// Why lyrics used to arrive late or not at all:
///  - the slow exact-match endpoint was the only one tried, with the system's 60-second timeout;
///  - a browser title such as "Artist - Song (Official Video)" never matched anything;
///  - nothing was remembered, so a repeated song waited on the network again.
/// Now two requests race (the fast cached lookup and a search) and the first usable answer wins, titles are cleaned
/// first, and every result is kept on disk so a song heard before shows its lyrics immediately.
final class LyricsStore: ObservableObject {
    @Published var lines: [LyricLine] = []
    private var loadedKey = ""
    private var memory: [String: [LyricLine]] = [:]
    private var diskLoaded = false
    private let queue = DispatchQueue(label: "spindle.lyrics")

    private struct Stored: Codable { var k: String; var t: [Double]; var s: [String] }

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Spindle")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lyrics.json")
    }

    func load(title rawTitle: String, artist rawArtist: String, duration: Double = 0) {
        let (title, artist) = Self.clean(title: rawTitle, artist: rawArtist)
        let key = (title + "|" + artist).lowercased()
        guard key != loadedKey, !title.isEmpty else { return }
        loadedKey = key
        lines = []
        queue.async { [weak self] in
            guard let self else { return }
            self.readDisk()
            if let hit = self.memory[key] {
                DispatchQueue.main.async { if self.loadedKey == key { self.lines = hit } }
                return
            }
            self.fetch(title: title, artist: artist, duration: duration, key: key)
        }
    }

    /// Strips the decoration that streaming sites add, and splits "Artist - Song" titles when the artist field is just a channel.
    static func clean(title: String, artist: String) -> (String, String) {
        var t = title
        for pattern in ["\\(.*?\\)", "\\[.*?\\]", "(?i)\\b(official|lyric|lyrics|video|audio|hd|4k|remastered)\\b.*$", "(?i)\\s+(ft\\.?|feat\\.?)\\s.*$"] {
            t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        var a = artist.replacingOccurrences(of: "(?i)\\s*-\\s*topic$|vevo$", with: "", options: .regularExpression)
        // Spotify and Music keep the title clean. Only split "Artist - Song" when the artist is empty or looks like a site name.
        if let r = t.range(of: " - "), a.isEmpty || a.contains(".") {
            let left = String(t[t.startIndex..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !left.isEmpty, !right.isEmpty { a = left; t = right }
        }
        return (t.trimmingCharacters(in: .whitespaces), a.trimmingCharacters(in: .whitespaces))
    }

    private func fetch(title: String, artist: String, duration: Double, key: String) {
        let group = DispatchGroup()
        var done = false
        let lock = NSLock()
        func finish(_ parsed: [LyricLine]) {
            lock.lock(); defer { lock.unlock() }
            guard !done, !parsed.isEmpty else { return }
            done = true
            self.memory[key] = parsed
            self.writeDisk()
            DispatchQueue.main.async { if self.loadedKey == key { self.lines = parsed } }
        }
        func request(_ path: String, _ items: [URLQueryItem], _ handle: @escaping (Data) -> [LyricLine]) {
            var c = URLComponents(string: "https://lrclib.net/api/" + path)!
            c.queryItems = items
            guard let url = c.url else { return }
            var req = URLRequest(url: url, timeoutInterval: 6)
            req.setValue("Spindle/1.0", forHTTPHeaderField: "User-Agent")
            group.enter()
            URLSession.shared.dataTask(with: req) { data, _, _ in
                defer { group.leave() }
                if let data { finish(handle(data)) }
            }.resume()
        }
        let exact: [URLQueryItem] = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]
        // 1 and 2 race: whichever answers first with synced lyrics is used.
        request("get-cached", exact) { Self.syncedLines(fromObject: $0) }
        request("search", artist.isEmpty ? [.init(name: "q", value: title)] : exact) { data in
            guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
            let synced = arr.filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
            let best = synced.min { a, b in
                abs((a["duration"] as? Double ?? 0) - duration) < abs((b["duration"] as? Double ?? 0) - duration)
            } ?? synced.first
            return (best?["syncedLyrics"] as? String).map(Self.parse) ?? []
        }
        // 3, the slow exact lookup that can ask other services, only if the two fast ones found nothing.
        group.notify(queue: queue) {
            lock.lock(); let finished = done; lock.unlock()
            if !finished { request("get", exact) { Self.syncedLines(fromObject: $0) } }
        }
    }

    private static func syncedLines(fromObject data: Data) -> [LyricLine] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lrc = obj["syncedLyrics"] as? String else { return [] }
        return parse(lrc)
    }

    // MARK: disk cache

    private func readDisk() {
        guard !diskLoaded else { return }
        diskLoaded = true
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let items = try? JSONDecoder().decode([Stored].self, from: data) else { return }
        for i in items where i.t.count == i.s.count {
            memory[i.k] = zip(i.t, i.s).map { LyricLine(t: $0, s: $1) }
        }
    }

    private func writeDisk() {
        queue.async {
            let keys = Array(self.memory.keys.suffix(300))
            let items = keys.compactMap { k in self.memory[k].map { Stored(k: k, t: $0.map { $0.t }, s: $0.map { $0.s }) } }
            if let data = try? JSONEncoder().encode(items) { try? data.write(to: Self.cacheURL, options: .atomic) }
        }
    }

    static func parse(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in text.split(separator: "\n") {
            guard raw.hasPrefix("["), let close = raw.firstIndex(of: "]") else { continue }
            let stamp = raw[raw.index(after: raw.startIndex)..<close].split(separator: ":")
            guard stamp.count == 2, let m = Double(stamp[0]), let s = Double(stamp[1]) else { continue }
            let words = raw[raw.index(after: close)...].trimmingCharacters(in: .whitespaces)
            out.append(LyricLine(t: m * 60 + s, s: words))
        }
        return out
    }

    func index(at position: Double) -> Int? {
        lines.lastIndex { $0.t <= position + 0.3 }
    }
}
