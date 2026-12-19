import Foundation
import Network
import Combine
import Security

/// Listens on 127.0.0.1 for the Spindle browser extension (Safari, Chrome, Brave, Edge, Firefox).
///
/// The extension runs inside the page, where it can read what is really playing (title, artist, cover,
/// position) without the browser's "Allow JavaScript from Apple Events" switch, and it reports once a
/// second. The reply to each report carries any play, pause, next or previous command waiting for that tab.
///
/// Only this machine can connect (loopback only). A request must carry the `X-Spindle` header and the
/// pairing code (`X-Spindle-Token`). The code is a random secret made by the app, kept in an owner-only
/// file, and given to the extension once by the user in Settings. Without it a local process cannot
/// feed fake tracks or take commands.
final class BrowserBridge: ObservableObject {
    static let shared = BrowserBridge()
    static let port: UInt16 = 38917

    /// Shown in Settings: the browser that reported most recently, nil when none has for a while.
    @Published private(set) var connected: String?
    @Published private(set) var listening = false
    /// The code the user copies into the extension popup, shown as ABCD-EFGH-... .
    @Published private(set) var pairingCode: String = ""
    /// Canonical form (lowercase hex, no dashes). Touched on `queue` only after start.
    private var token: String = ""

    private struct Entry {
        var track: Track
        var browser: String
        var origin: String?
        var at: Date
    }

    /// Small caps so a local process cannot grow the bridge tables without limit.
    private let maxEntries = 8
    private let maxWaiters = 8

    private let queue = DispatchQueue(label: "spindle.bridge")
    private var listener: NWListener?
    private var entries: [String: Entry] = [:]       // by "browser:tab"; touched on `queue` only
    private var pending: [String: [String]] = [:]    // commands waiting for a tab; `queue` only
    private var lastKey: String?
    private var activeConnections = 0
    private var watchdog: Timer?

    /// Each extension keeps one "wait" request open here. A command is answered on it the moment it is queued,
    /// so a button press reaches the tab at once instead of at the next once-a-second report.
    /// There is one slot per connected extension (for example Safari and Chrome at the same time), not one in total:
    /// replacing a single slot made the two extensions take turns in a tight loop and used a lot of CPU.
    private struct Waiter { var id: UUID; var conn: NWConnection; var origin: String? }
    private var waiters: [Waiter] = []

    private init() {
        token = Self.loadOrCreateToken()
        pairingCode = Self.format(token)
    }

    // MARK: pairing secret

    private static var tokenURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spindle", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("bridge-token")
    }

    private static func valid(_ raw: String) -> String? {
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
        guard raw.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let clean = raw.uppercased().replacingOccurrences(of: "-", with: "")
        return clean.count == 32 ? clean.lowercased() : nil
    }

    private static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            let u = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            return String(u.prefix(32)).lowercased()
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func loadOrCreateToken() -> String {
        if let data = try? Data(contentsOf: tokenURL), let saved = String(data: data, encoding: .utf8),
           let ok = valid(saved) { return ok }
        let fresh = makeToken()
        saveToken(fresh)
        return fresh
    }

    private static func saveToken(_ t: String) {
        if let data = t.data(using: .utf8) {
            let tmp = tokenURL.appendingPathExtension("tmp")
            do {
                try data.write(to: tmp, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
                if FileManager.default.fileExists(atPath: tokenURL.path) {
                    _ = try FileManager.default.replaceItemAt(tokenURL, withItemAt: tmp)
                } else {
                    try FileManager.default.moveItem(at: tmp, to: tokenURL)
                }
            } catch {
                try? data.write(to: tokenURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
            }
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    private static func format(_ t: String) -> String {
        let u = t.uppercased()
        var out = ""
        for (i, ch) in u.enumerated() {
            if i > 0 && i % 4 == 0 { out += "-" }
            out.append(ch)
        }
        return out
    }

    /// Makes a new code. The extension must be paired again with the new code.
    func regeneratePairing() {
        let fresh = Self.makeToken()
        Self.saveToken(fresh)
        DispatchQueue.main.async { self.pairingCode = Self.format(fresh) }
        queue.async { [weak self] in
            self?.token = fresh
            self?.entries.removeAll()
            self?.pending.removeAll()
            self?.waiters.forEach { $0.conn.cancel() }
            self?.waiters.removeAll()
        }
    }

    private func isAuthorized(_ req: Request) -> Bool {
        guard let raw = req.headers["x-spindle-token"], let given = Self.valid(raw) else { return false }
        let a = Array(token.utf8), b = Array(given.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    // MARK: lifecycle

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: Self.port),
              let l = try? NWListener(using: params, on: port) else { return }
        l.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready: self?.listening = true
                case .failed, .cancelled: self?.listening = false; self?.listener = nil
                default: break
                }
            }
            if case .failed = state {
                self?.queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
        listener = l
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshStatus() }
    }

    func stop() {
        listener?.cancel(); listener = nil
        watchdog?.invalidate(); watchdog = nil
        queue.async { [weak self] in
            self?.waiters.forEach { $0.conn.cancel() }
            self?.waiters.removeAll()
            self?.entries.removeAll()
            self?.pending.removeAll()
            self?.lastKey = nil
            DispatchQueue.main.async { self?.connected = nil }
        }
    }

    private func refreshStatus() {
        queue.async { [weak self] in
            guard let self else { return }
            self.prune()
            let name = self.entries.values.max(by: { $0.at < $1.at })?.browser
            DispatchQueue.main.async { if self.connected != name { self.connected = name } }
        }
    }

    // MARK: reading

    /// A playing tab wins; otherwise the most recently paused one. Entries that stopped reporting are dropped
    /// (a hidden, paused tab may report only once a minute, so paused ones are kept longer).
    private func prune() {
        let now = Date()
        entries = entries.filter { now.timeIntervalSince($0.value.at) < ($0.value.track.isPlaying ? 6 : 90) }
        // Queued commands for a tab that stopped reporting must not stay for ever.
        pending = pending.filter { entries[$0.key] != nil }
    }

    func current() -> Track? { current(browser: nil) }

    /// The current track for one browser, or for any browser when `browser` is nil. A playing tab wins;
    /// otherwise the most recently reported paused tab for that browser.
    func current(browser: String?) -> Track? {
        queue.sync {
            prune()
            let all = entries.values.filter { browser == nil || $0.browser == browser }
            let playing = all.filter { $0.track.isPlaying }.max(by: { $0.at < $1.at })
            let chosen = playing ?? all.max(by: { $0.at < $1.at })
            guard var t = chosen?.track else { return nil }
            t.polledAt = chosen?.at ?? Date()
            return t
        }
    }

    /// True when `source` (a browser name) is currently being read through the extension.
    func isLive(_ source: String) -> Bool {
        queue.sync { prune(); return entries.values.contains { $0.browser == source } }
    }

    /// Queues a command for the tab that is currently shown in the island.
    func send(_ command: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.prune()
            let key: String?
            if let lk = self.lastKey, self.entries[lk] != nil { key = lk }
            else {
                let all = self.entries.filter { $0.value.track.isPlaying }
                let pick = all.max(by: { $0.value.at < $1.value.at }) ?? self.entries.max(by: { $0.value.at < $1.value.at })
                key = pick?.key
            }
            guard let key else { return }
            var list = self.pending[key] ?? []
            list.append(command)
            self.pending[key] = Array(list.suffix(4))
            if command == "playpause", var e = self.entries[key] {       // show the new state until the tab reports it
                e.track.isPlaying.toggle(); e.at = Date(); self.entries[key] = e
            }
            self.flushWaiters()
        }
    }

    /// The browser family of an extension origin, in the same words the content script uses.
    private func family(of origin: String?) -> String {
        guard let o = origin else { return "Chromium" }
        if o.hasPrefix("safari-web-extension://") { return "Safari" }
        if o.hasPrefix("moz-extension://") { return "Firefox" }
        return "Chromium"
    }

    private func family(ofBrowser browser: String) -> String {
        switch browser {
        case "Safari": return "Safari"
        case "Firefox": return "Firefox"
        default: return "Chromium"
        }
    }

    /// Answers each queued tab on a wait request from an extension of the same browser family. Runs on `queue`.
    private func flushWaiters() {
        for (key, cmds) in pending where !cmds.isEmpty {
            let wantOrigin = entries[key]?.origin
            guard let i = waiters.firstIndex(where: {
                if let wo = wantOrigin, let worigin = $0.origin { return wo == worigin }
                return family(of: $0.origin) == family(ofBrowser: entries[key]?.browser ?? "Google Chrome")
            }) else { continue }
            let w = waiters.remove(at: i)
            pending[key] = nil
            reply(w.conn, ["ok": true, "k": key, "cmd": cmds], origin: w.origin)
        }
    }

    private func reply(_ c: NWConnection, _ out: [String: Any], status: String = "200 OK", origin: String? = nil) {
        let body = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
        var head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        if let o = origin, isExtensionOrigin(o) {
            head += "Access-Control-Allow-Origin: \(o)\r\nAccess-Control-Allow-Headers: X-Spindle, X-Spindle-Token, Content-Type\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Private-Network: true\r\nVary: Origin\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8); data.append(body)
        c.send(content: data, completion: .contentProcessed { _ in c.cancel() })
    }

    private static func isSafeArtworkURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" { return false }
        if host.hasPrefix("192.168.") || host.hasPrefix("10.") || host.hasPrefix("172.") { return false }
        return true
    }

    private func isExtensionOrigin(_ origin: String?) -> Bool {
        guard let o = origin, o.count <= 200, o.rangeOfCharacter(from: .newlines) == nil else { return false }
        return o.hasPrefix("chrome-extension://") || o.hasPrefix("safari-web-extension://") || o.hasPrefix("moz-extension://")
    }

    // MARK: HTTP

    private func accept(_ c: NWConnection) {
        if activeConnections >= 64 { c.cancel(); return }
        activeConnections += 1
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.activeConnections = max(0, (self?.activeConnections ?? 1) - 1)
                self?.waiters.removeAll { $0.conn === c }
            default: break
            }
        }
        c.start(queue: queue)
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { c.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if buf.count > 200_000 || error != nil { c.cancel(); return }
            if let req = Self.parse(buf) {
                self.respond(c, to: req)
            } else if done {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    private struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }

    /// Returns nil until the whole request (headers and body) has arrived.
    private static func parse(_ data: Data) -> Request? {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = data.range(of: sep) else { return nil }
        let head = String(decoding: data[data.startIndex..<r.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") {
                headers[l[l.startIndex..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        // A negative or huge length must never trap or make us buffer without limit.
        guard let raw = headers["content-length"], let parsed = Int(raw), parsed >= 0, parsed <= 100_000 else {
            if headers["content-length"] == nil {
                return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data())
            }
            return nil
        }
        let want = parsed
        let body = data[r.upperBound...]
        guard body.count >= want else { return nil }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(want)))
    }

    private func respond(_ c: NWConnection, to req: Request) {
        let origin = req.headers["origin"]
        // Answer CORS pre-flight for extension origins so Safari's service worker / background page
        // can reach the loopback server. Web page origins are not accepted.
        if req.method == "OPTIONS" {
            if isExtensionOrigin(origin) {
                reply(c, [:], status: "200 OK", origin: origin)
            } else {
                reply(c, ["ok": false], status: "404 Not Found")
            }
            return
        }
        guard req.headers["x-spindle"] == "1" else { reply(c, ["ok": false], status: "404 Not Found", origin: origin); return }
        guard isAuthorized(req) else {
            reply(c, ["ok": false, "error": "pair"], status: "401 Unauthorized", origin: origin)
            return
        }
        if req.method == "POST", req.path == "/report" {
            reply(c, ["ok": true, "cmd": ingest(req.body, origin: origin)], origin: origin)
        } else if req.method == "GET", req.path == "/ping" {
            reply(c, ["ok": true, "app": "Spindle"], origin: origin)
        } else if req.method == "GET", req.path == "/wait" {
            // Hold this request open for up to 20 seconds. Each extension keeps one open, so several
            // browsers (Safari and Chrome, for example) can wait at the same time.
            guard waiters.count < maxWaiters else {
                reply(c, ["ok": true, "cmd": [String]()], origin: origin); return
            }
            let w = Waiter(id: UUID(), conn: c, origin: origin)
            waiters.append(w)
            flushWaiters()
            queue.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, let i = self.waiters.firstIndex(where: { $0.id == w.id }) else { return }
                let cur = self.waiters.remove(at: i)
                self.reply(cur.conn, ["ok": true, "cmd": [String]()], origin: cur.origin)
            }
        } else {
            reply(c, ["ok": false], status: "404 Not Found", origin: origin)
        }
    }

    /// Stores one report and returns the commands waiting for that tab.
    private func ingest(_ body: Data, origin: String? = nil) -> [String] {
        guard let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let rawKey = j["k"] as? String, rawKey.count > 0, rawKey.count < 80 else { return [] }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 :._-")
        guard rawKey.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return [] }
        let key = rawKey
        if entries[key] == nil, entries.count >= maxEntries {
            // Drop the oldest report so a burst of new keys cannot grow this table.
            if let old = entries.min(by: { $0.value.at < $1.value.at })?.key { entries[old] = nil; pending[old] = nil }
        }
        if j["gone"] as? Bool == true { entries[key] = nil; pending[key] = nil; return [] }
        func str(_ k: String) -> String { String((j[k] as? String ?? "").prefix(300)) }
        func num(_ k: String) -> Double {
            let d = (j[k] as? NSNumber)?.doubleValue ?? 0
            return d.isFinite ? max(d, 0) : 0
        }
        let rawBrowser = str("b")
        let allowedBrowser = CharacterSet.alphanumerics.union(.whitespaces).union(CharacterSet(charactersIn: "-_."))
        let browser = rawBrowser.isEmpty ? "Browser" : String(rawBrowser.unicodeScalars.filter { allowedBrowser.contains($0) })
        let finalBrowser = browser.isEmpty ? "Browser" : browser
        let art = URL(string: str("art")).flatMap { ["http", "https"].contains($0.scheme ?? "") ? $0 : nil }
        let safeArt = art.flatMap { Self.isSafeArtworkURL($0) ? $0 : nil }
        let title = str("title")
        guard !title.isEmpty else { return [] }
        var t = Track(title: title, artist: str("artist").isEmpty ? str("host") : str("artist"), artworkURL: safeArt,
                      position: num("pos"), duration: max(num("dur"), 1), source: finalBrowser, isPlaying: (j["playing"] as? Bool) ?? false)
        t.polledAt = Date()
        entries[key] = Entry(track: t, browser: finalBrowser, origin: origin, at: Date())
        lastKey = key
        let cmds = pending[key] ?? []
        pending[key] = nil
        return cmds
    }
}
