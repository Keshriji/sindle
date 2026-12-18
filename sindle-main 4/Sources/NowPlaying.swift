import Foundation
import AppKit
import ApplicationServices

struct Track: Equatable {
    var title = "", artist = ""
    var artworkURL: URL?
    var position = 0.0, duration = 1.0
    var source = ""            // "Spotify" or "Music"
    var polledAt = Date()      // when position was read, so lyrics can move smoothly between polls
    var isPlaying = false      // a paused track is still reported, so the island can resume it
}

/// Reads the current track from Spotify or Apple Music via AppleScript.
/// First run: macOS asks permission (Automation). Needs NSAppleEventsUsageDescription.
final class NowPlaying: ObservableObject {
    @Published var track: Track?
    /// Players macOS has refused Automation for (error -1743). Without that permission every read and every
    /// button press fails silently, which looks exactly like "the island does nothing".
    @Published private(set) var denied: Set<String> = []
    /// The command that was just pressed, for about a quarter of a second, so buttons can show that the press registered.
    @Published private(set) var flash: String?
    private var timer: Timer?
    private var lastSource = ""
    private var polling = false          // touched on the main thread only
    private var lastCommand = Date.distantPast   // main thread only: a poll that began before this is stale

    /// Buttons get their own queue and their own script objects. They used to wait behind the one-second
    /// status read, which can take a few hundred milliseconds (a browser scan is slower), and that wait was the delay.
    private let commandQueue = DispatchQueue(label: "spindle.command", qos: .userInteractive)

    /// All Apple Events go through one queue (AppleScript objects are not meant to be used from many threads)
    /// and each script is compiled once instead of being re-parsed every second.
    private let scriptQueue = DispatchQueue(label: "spindle.applescript", qos: .utility)
    private var compiled: [String: NSAppleScript] = [:]

    private static let cacheDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Spindle", isDirectory: true)
    }()

    func start() {
        poll()                                    // first read; reschedules itself when done
    }

    /// One-shot timer: 2 s while something is playing, 5 s while idle, so a paused player is not hammered every 2 s.
    private func scheduleNext() {
        timer?.invalidate()
        let interval: TimeInterval = (track?.isPlaying == true) ? 2 : 5
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in self?.poll() }
        timer?.tolerance = interval * 0.25
    }

    private func running(_ id: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    private var targetApp: String? {
        if running("com.spotify.client") { return "Spotify" }
        if running("com.apple.Music") { return "Music" }
        return nil
    }

    /// Only one AppleScript read at a time: a slow player used to make polls pile up, so every
    /// second added another blocked thread and another queued Apple Event.
    private func poll() {
        // Permission can be granted in System Settings at any time. Re-check any player we
        // previously marked as blocked, and clear it once macOS reports access is allowed.
        for name in denied {
            let bundle: String
            switch name {
            case "Spotify": bundle = "com.spotify.client"
            case "Music": bundle = "com.apple.Music"
            default:
                guard let b = Self.browsers.first(where: { $0.app == name }) else { continue }
                bundle = b.id
            }
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty else { continue }
            let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
            if let desc = target.aeDesc {
                let st = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false)
                if st == noErr { denied.remove(name) }
            }
        }
        guard !polling else { scheduleNext(); return }
        polling = true
        let priorSource = lastSource
        let browsersOn = SettingsStore.shared.browsersOn
        scriptQueue.async { [weak self, browsersOn] in
            guard let self else { return }
            let began = Date()
            // Prefer whatever is actually playing. A paused Spotify must not hide a song playing in Safari.
            var cands: [Track] = []
            if self.running("com.spotify.client"), let t = self.spotify() { cands.append(t) }
            if !cands.contains(where: { $0.isPlaying }), self.running("com.apple.Music"), let t = self.music() { cands.append(t) }
            if !cands.contains(where: { $0.isPlaying }), browsersOn {
                // Stay with the browser that was playing, so a paused Chrome track is not hidden by another browser's paused tab.
                let browserTrack: Track?
                if Self.browsers.contains(where: { $0.app == priorSource }) {
                    browserTrack = BrowserBridge.shared.current(browser: priorSource)
                } else {
                    browserTrack = BrowserBridge.shared.current()
                }
                if let t = browserTrack { cands.append(t) }            // the browser extension
                else if let t = self.browser() { cands.append(t) }                       // AppleScript fallback
            }
            // When nothing is playing, stay on the player that was showing before this poll, so a paused
            // browser track does not jump to a paused Spotify (or the other way round).
            var result: Track? = cands.first(where: { $0.isPlaying })
            if result == nil, let match = cands.first(where: { $0.source == priorSource }) {
                result = match
            } else if result == nil {
                result = cands.first
            }
            if let found = result, found.source == "Music", found.artworkURL == nil {
                var withArt = found
                withArt.artworkURL = self.musicArtwork(key: found.title + "|" + found.artist)
                result = withArt
            }
            // The position was read part-way through the script, so stamp it with the middle of the poll
            if var r = result, r.source != "" , !BrowserBridge.shared.isLive(r.source) { r.polledAt = Date(timeIntervalSince1970: (began.timeIntervalSince1970 + Date().timeIntervalSince1970) / 2); result = r }
            let next = result
            DispatchQueue.main.async {
                self.polling = false
                // A button was pressed while this read was running, so it may describe the state from before
                // the press and would flip the island back for a moment. Drop it and read again at once.
                if began < self.lastCommand { self.poll(); return }
                var next = next
                // The player reports its position with a little jitter (up to a quarter of a second either way).
                // Taking every reading as truth makes the bar and the lyric line jump back and forth, so when the
                // new reading agrees with where the song should be, move only part of the way toward it.
                if var n = next, let old = self.track, old.title == n.title, old.artist == n.artist, old.isPlaying, n.isPlaying {
                    let predicted = old.position + n.polledAt.timeIntervalSince(old.polledAt)
                    let drift = n.position - predicted
                    if abs(drift) < 0.8 { n.position = predicted + drift * 0.35; next = n }
                }
                if let t = next { self.lastSource = t.source }
                if self.track != next { self.track = next }
                self.scheduleNext()                    // reschedule: 2 s playing, 5 s idle
            }
        }
    }

    private func spotify() -> Track? {
        let r = run("""
        tell application id "com.spotify.client"
          if player state is stopped then return ""
          set t to current track
          set n to name of t
          if n is missing value then set n to ""
          set a to artist of t
          if a is missing value then set a to ""
          set art to artwork url of t
          if art is missing value then set art to ""
          set pos to player position
          set dur to (duration of t) / 1000
          set pls to player state
          return n & "||" & a & "||" & art & "||" & (pos as text) & "||" & (dur as text) & "||" & (pls as text)
        end tell
        """)
        return r.flatMap { parse($0, source: "Spotify") }
    }

    private func music() -> Track? {
        let r = run("""
        tell application id "com.apple.Music"
          if player state is stopped then return ""
          set t to current track
          set n to name of t
          if n is missing value then set n to ""
          set a to artist of t
          if a is missing value then set a to ""
          set pos to player position
          set dur to duration of t
          set pls to player state
          return n & "||" & a & "||" & "" & "||" & (pos as text) & "||" & (dur as text) & "||" & (pls as text)
        end tell
        """)
        return r.flatMap { parse($0, source: "Music") }
    }

    // MARK: - Safari, Chrome and other browsers

    private static let browsers: [(app: String, id: String, chromium: Bool)] = [
        ("Safari", "com.apple.Safari", false),
        ("Google Chrome", "com.google.Chrome", true),
        ("Brave Browser", "com.brave.Browser", true),
        ("Microsoft Edge", "com.microsoft.edgemac", true)
    ]
    private static let mediaSites = ["youtube.com", "spotify.com", "music.apple.com", "soundcloud.com",
                                     "deezer.com", "tidal.com", "bandcamp.com"]
    /// Runs inside the page: reads the browser's own "now playing" record (title, artist, cover) plus the
    /// position of the media element. Single quotes only, so it can sit inside an AppleScript string.
    private static let readMedia = "(function(){var v=document.querySelector('video,audio');if(!v)return '';var m=navigator.mediaSession&&navigator.mediaSession.metadata;var a='';if(m&&m.artwork&&m.artwork.length){a=m.artwork[m.artwork.length-1].src}return [m?m.title:document.title,m?m.artist:'',a,v.currentTime||0,v.duration||0,v.paused?0:1].join('||')})()"

    private func tabLoop(_ app: String, chromium: Bool, then action: String) -> String {
        let cond = Self.mediaSites.map { "u contains \"\($0)\"" }.joined(separator: " or ")
        let exec = chromium ? "execute tb javascript js" : "do JavaScript js in tb"
        return """
        tell application "\(app)"
          set js to "\(Self.readMedia)"
          repeat with w in windows
            repeat with tb in tabs of w
              try
                set u to URL of tb
                if \(cond) then
                  set r to \(exec)
                  if r ends with "||1" then
                    \(action)
                  end if
                end if
              end try
            end repeat
          end repeat
          return ""
        end tell
        """
    }

    /// The first tab that is really playing. Needs "Allow JavaScript from Apple Events" in the browser's
    /// developer menu (Safari: Develop menu; Chrome, Brave, Edge: View > Developer).
    private func browser() -> Track? {
        guard SettingsStore.shared.browsersOn else { return nil }
        for b in Self.browsers where running(b.id) {
            let src = tabLoop(b.app, chromium: b.chromium, then: "return r & \"||\" & u")
            guard let r = run(src), !r.isEmpty else { continue }
            let p = r.components(separatedBy: "||")
            guard p.count >= 7 else { continue }
            func num(_ x: String) -> Double { let d = Double(x) ?? 0; return d.isFinite ? d : 0 }
            let url = p[6]
            var art = Self.artworkURL(p[2])
            if art == nil, let id = Self.youTubeID(url) { art = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg") }
            let host = URL(string: url)?.host ?? b.app
            return Track(title: p[0].isEmpty ? host : p[0], artist: p[1].isEmpty ? host : p[1], artworkURL: art,
                         position: max(num(p[3]), 0), duration: max(num(p[4]), 1), source: b.app, isPlaying: true)
        }
        return nil
    }

    private static func youTubeID(_ url: String) -> String? {
        guard let comps = URLComponents(string: url), comps.host?.hasSuffix("youtube.com") == true,
              let id = comps.queryItems?.first(where: { $0.name == "v" })?.value,
              id.count == 11, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        return id
    }

    /// Only web artwork links are accepted from a player or a web page. A `file:` link from a page
    /// could make the app read a local file, so it is rejected here.
    static func artworkURL(_ raw: String) -> URL? {
        guard let u = URL(string: raw), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host != nil else { return nil }
        return u
    }

    /// True only for cover files the app itself wrote into its own cache (Apple Music artwork).
    static func isMusicCacheFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let base = cacheDir.standardizedFileURL.path + "/"
        return url.standardizedFileURL.path.hasPrefix(base)
    }

    /// Play/pause, next and previous inside the playing tab.
    private func sendBrowser(_ app: String, _ command: String) {
        guard let b = Self.browsers.first(where: { $0.app == app }) else { return }
        let js: String
        switch command {
        case "next track":
            js = "(function(){var b=document.querySelector('.ytp-next-button,.next-button,[data-testid=control-button-skip-forward],[aria-label=Next],.skipControl__next');if(b){b.click()}})()"
        case "previous track":
            js = "(function(){var b=document.querySelector('.previous-button,[data-testid=control-button-skip-back],[aria-label=Previous],.skipControl__previous');if(b){b.click()}else{var v=document.querySelector('video,audio');if(v){v.currentTime=0}}})()"
        default:
            js = "(function(){var v=document.querySelector('video,audio');if(v){if(v.paused){v.play()}else{v.pause()}}})()"
        }
        let exec = b.chromium ? "execute tb javascript \"\(js)\"" : "do JavaScript \"\(js)\" in tb"
        scriptQueue.async { _ = self.run(self.tabLoop(app, chromium: b.chromium, then: "\(exec)\nreturn \"\"")) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.poll() }
    }

    private func parse(_ s: String, source: String) -> Track? {
        let p = s.components(separatedBy: "||")
        guard p.count >= 6, !p[0].isEmpty else { return nil }
        func num(_ x: String) -> Double {
            let d = Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0
            return d.isFinite ? d : 0                       // a live stream reports a duration of NaN or infinity
        }
        return Track(title: p[0], artist: p[1], artworkURL: Self.artworkURL(p[2]),
                     position: max(num(p[3]), 0), duration: max(num(p[4]), 1),
                     source: source, isPlaying: p[5].contains("playing"))
    }

    private func run(_ src: String) -> String? {
        let script: NSAppleScript
        if let known = compiled[src] {
            script = known
        } else {
            guard let fresh = NSAppleScript(source: src) else { return nil }
            var e: NSDictionary?
            fresh.compileAndReturnError(&e)
            compiled[src] = fresh
            script = fresh
        }
        var err: NSDictionary?
        let out = script.executeAndReturnError(&err).stringValue
        noteOutcome(of: src, error: err)
        return out
    }

    /// Records whether macOS let Spindle talk to the player in `src`.
    /// Handles both `tell application "Spotify"` and `tell application id "com.spotify.client"` forms.
    private func noteOutcome(of src: String, error: NSDictionary?) {
        let app: String?
        if let q1 = src.range(of: "tell application id \""),
           let q2 = src[q1.upperBound...].firstIndex(of: "\"") {
            let bundle = String(src[q1.upperBound..<q2])
            app = bundle == "com.spotify.client" ? "Spotify" : (bundle == "com.apple.Music" ? "Music" : bundle)
        } else if let q1 = src.range(of: "tell application \""),
                  let q2 = src[q1.upperBound...].firstIndex(of: "\"") {
            app = String(src[q1.upperBound..<q2])
        } else {
            app = nil
        }
        guard let app else { return }
        let blocked = (error?[NSAppleScript.errorNumber] as? Int) == -1743
        DispatchQueue.main.async {
            if blocked, !self.denied.contains(app) { self.denied.insert(app) }
            if !blocked, error == nil, self.denied.contains(app) { self.denied.remove(app) }
        }
    }

    /// Asks macOS to show the Automation prompt for a player that is running. If it was already refused,
    /// the prompt cannot appear again, so the Automation page of System Settings is opened instead.
    func askAutomation(bundleID: String, name: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
                DispatchQueue.main.async { NSWorkspace.shared.launchApplication(name) }
                return
            }
            let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
            var status: OSStatus = -1
            if let desc = target.aeDesc {
                status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, true)
            }
            DispatchQueue.main.async {
                if status == noErr { self.denied.remove(name); self.poll() }
                else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    /// Jumps to `seconds` in the current track. The bar moves at once; the real position is read back right after.
    func seek(to seconds: Double) {
        guard var t = track, !t.source.isEmpty else { return }
        let target = max(0, min(seconds, max(t.duration - 0.5, 0)))
        lastCommand = Date()
        t.position = target; t.polledAt = Date()
        track = t
        let app = t.source
        if BrowserBridge.shared.isLive(app) {
            BrowserBridge.shared.send("seek:" + String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), target))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.poll() }
            return
        }
        guard app == "Spotify" || app == "Music" else { return }
        commandQueue.async {
            var err: NSDictionary?
            _ = NSAppleScript(source: String(format: "tell application \"%@\" to set player position to %.1f", locale: Locale(identifier: "en_US_POSIX"), app, target))?.executeAndReturnError(&err)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.poll() }
        }
    }

    // MARK: - Apple Music artwork

    /// Music.app only exposes the cover as raw bytes, so it is written once per track into the
    /// caches folder and handed to SwiftUI as a file URL. A failed read is remembered per track:
    /// retrying a multi-megabyte AppleScript every second was another source of load.
    private func musicArtwork(key: String) -> URL? {
        let url = Self.cacheDir.appendingPathComponent("music-" + Self.keyHash(key) + ".img")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = rawArtwork(), data.count > 0, data.count < 6_000_000, Self.looksLikeImage(data) else { return nil }
        try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    private func rawArtwork() -> Data? {
        var err: NSDictionary?
        let out = NSAppleScript(source: """
        tell application "Music"
          set t to current track
          if (count of artwork of t) is 0 then return ""
          return data of artwork 1 of t
        end tell
        """)?.executeAndReturnError(&err)
        return out?.data
    }

    /// Guards against caching a non-image payload (for example a text result).
    private static func looksLikeImage(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(12))
        guard b.count >= 4 else { return false }
        if b[0] == 0xFF, b[1] == 0xD8 { return true }                                    // JPEG
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return true }        // PNG
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return true }                      // GIF
        if b[0] == 0x49, b[1] == 0x49, b[2] == 0x2A, b[3] == 0x00 { return true }        // TIFF
        if b[0] == 0x4D, b[1] == 0x4D, b[2] == 0x00, b[3] == 0x2A { return true }        // TIFF
        if b.count >= 12, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return true } // HEIC
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return true }      // WebP
        return false
    }

    private static func keyHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in s.utf8 { h = (h ^ UInt64(byte)) &* 0x1000_0000_01b3 }
        return String(h, radix: 16)
    }

    func send(_ command: String) {   // "playpause", "next track", "previous track"
        let app = (track?.source.isEmpty == false ? track?.source : nil) ?? (lastSource.isEmpty ? targetApp : lastSource)
        guard let app else { return }
        lastCommand = Date()
        flash = command
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { if self.flash == command { self.flash = nil } }
        // Show the change at once; the real state is read back right after the player has acted.
        if command == "playpause", var t = track {
            t.position = min(t.duration, t.position + (t.isPlaying ? Date().timeIntervalSince(t.polledAt) : 0))
            t.polledAt = Date()
            t.isPlaying.toggle()
            track = t
        }
        if BrowserBridge.shared.isLive(app) {                          // the extension is connected: it clicks inside the tab
            BrowserBridge.shared.send(command)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.poll() }
            return
        }
        if Self.browsers.contains(where: { $0.app == app }) { sendBrowser(app, command); return }
        // Map the display name to a bundle ID for reliable AppleScript targeting.
        let bundle = app == "Spotify" ? "com.spotify.client" : (app == "Music" ? "com.apple.Music" : app)
        commandQueue.async {
            var err: NSDictionary?
            let src = "tell application id \"\(bundle)\" to \(command)"
            _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
            self.noteOutcome(of: src, error: err)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.poll() }
        }
    }

    /// Called when a like could not be saved, with a short message for the island pop-up.
    var onLikeIssue: ((String) -> Void)?

    /// Saves or removes the current track in the player's own Liked Songs / Favourites.
    ///
    /// Apple Music: `favorited` is the current property (the one that feeds Favourite Songs); `loved` is the old one,
    /// tried as a fallback. Both only work on a song that can be set in the library.
    ///
    /// Spotify: its AppleScript dictionary has no like command at all (the old code asked for a `loved` property that
    /// does not exist, so nothing ever happened). The only hook is its own shortcut, Option+Shift+B ("Save to Your
    /// Library"), so Spindle sends that key straight to the Spotify process. That needs the Accessibility permission,
    /// and it toggles, like the shortcut does.
    func likeCurrentTrack(_ loved: Bool) {
        guard let app = track?.source, !app.isEmpty else { return }
        switch app {
        case "Music":
            commandQueue.async {
                let v = loved ? "true" : "false"
                // Each way is checked by reading the value back, because Music accepts some writes and ignores them
                // (a streamed song that is not in the library). Last resort: the Song > Favorite menu item, which is what
                // a click in Music does, and which also adds a streamed song to the library.
                let src = """
                tell application id "com.apple.Music"
                    set want to \(v)
                    try
                        set favorited of current track to want
                        if (favorited of current track) is want then return "ok"
                    end try
                    try
                        set loved of current track to want
                        if (loved of current track) is want then return "ok"
                    end try
                end tell
                tell application "System Events"
                    tell process "Music"
                        set songMenu to menu 1 of menu bar item "Song" of menu bar 1
                        set names to name of every menu item of songMenu
                        repeat with n in names
                            set nm to n as text
                            if my want_item(nm, \(v)) then
                                click menu item nm of songMenu
                                return "menu"
                            end if
                        end repeat
                    end tell
                end tell
                error "Music has no Favorite action for this song"
                on want_item(nm, wantLike)
                    if wantLike then return (nm is "Favorite") or (nm is "Love")
                    return (nm is "Unfavorite") or (nm is "Undo Favorite") or (nm is "Unlove") or (nm is "Undo Love")
                end want_item
                """
                var err: NSDictionary?
                _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
                self.noteOutcome(of: src, error: err)
                if let err {
                    let code = err[NSAppleScript.errorNumber] as? Int ?? 0
                    let msg: String
                    if code == -1743 { msg = "Allow Automation for Music" }
                    else if code == -25211 || code == -1719 { msg = "Allow Accessibility to like" }
                    else { msg = "Couldn't like in Music" }
                    DispatchQueue.main.async {
                        if code == -25211 { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
                        self.onLikeIssue?(msg)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.poll() }
            }
        case "Spotify":
            guard AXIsProcessTrusted() else {
                // macOS shows the Accessibility prompt once; until it is granted the key cannot be sent.
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                onLikeIssue?("Allow Accessibility to like")
                return
            }
            guard let spotify = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first else {
                onLikeIssue?("Spotify isn't running")
                return
            }
            let pid = spotify.processIdentifier
            commandQueue.async {
                let flags: CGEventFlags = [.maskAlternate, .maskShift]
                for down in [true, false] {
                    guard let e = CGEvent(keyboardEventSource: nil, virtualKey: 11, keyDown: down) else { continue }   // 11 = B
                    e.flags = flags
                    e.postToPid(pid)
                    usleep(20_000)
                }
            }
        default:
            break      // web players: nothing to send to
        }
    }
}
