import AppKit
import SwiftUI

struct Track: Equatable {
    var title = "Nothing playing", artist = "Open Music or Spotify", art = "", playing = false, player = ""
    var position: Double = 0
}

@MainActor final class Playback: ObservableObject {
    @Published var track = Track()
    private var timer: Timer?
    private var polling = false
    private let queue = DispatchQueue(label: "spindle.player")

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
    func refresh() {
        guard !polling else { return }
        polling = true
        queue.async {
            var fallback: Track?
            var active: Track?
            for (bundle, player) in [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")] {
                guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty else { continue }
                let artwork = player == "Spotify" ? " & separator & (artwork url of current track as text)" : ""
                let script = """
                set separator to ASCII character 31
                tell application id "\(bundle)"
                    if player state is stopped then return ""
                    return (name of current track as text) & separator & (artist of current track as text) & separator & (player state as text) & separator & (player position as text)\(artwork)
                end tell
                """
                let fields = Self.run(script).components(separatedBy: "\u{1f}")
                guard fields.count >= 4 else { continue }
                let item = Track(title: fields[0], artist: fields[1], art: fields.count > 4 ? fields[4] : "", playing: fields[2] == "playing", player: player, position: Double(fields[3].replacingOccurrences(of: ",", with: ".")) ?? 0)
                if item.playing { active = item; break }
                if fallback == nil { fallback = item }
            }
            let result = active ?? fallback ?? Track()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.track != result { self.track = result }
                self.polling = false
            }
        }
    }
    enum Command: String { case toggle = "playpause", next = "next track", previous = "previous track" }
    func send(_ command: Command) {
        guard !track.player.isEmpty else { return }
        let bundle = track.player == "Spotify" ? "com.spotify.client" : "com.apple.Music"
        queue.async { _ = Self.run("tell application id \"\(bundle)\" to \(command.rawValue)") }
    }
    nonisolated private static func run(_ source: String) -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return "" }
        return (String(data: output, encoding: .utf8) ?? "").trimmingCharacters(in: .newlines)
    }
}

struct Cover: View {
    let track: Track
    var body: some View {
        AsyncImage(url: URL(string: track.art)) { phase in
            if let image = phase.image { image.resizable().scaledToFill() }
            else { ZStack { Color(red: 0.17, green: 0.20, blue: 0.29); Image(systemName: "music.note").font(.headline) } }
        }
    }
}

struct Transport: View {
    @ObservedObject var model: Playback
    var body: some View {
        HStack(spacing: 22) {
            Button { model.send(.previous) } label: { Image(systemName: "backward.fill") }.accessibilityLabel("Previous track")
            Button { model.send(.toggle) } label: { Image(systemName: model.track.playing ? "pause.fill" : "play.fill") }.accessibilityLabel(model.track.playing ? "Pause" : "Play")
            Button { model.send(.next) } label: { Image(systemName: "forward.fill") }.accessibilityLabel("Next track")
        }.buttonStyle(.plain).disabled(model.track.player.isEmpty)
    }
}

struct Island: View {
    @ObservedObject var model: Playback
    let resize: (Bool) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Cover(track: model.track).frame(width: 25, height: 25).clipShape(RoundedRectangle(cornerRadius: 6))
                Text(expanded ? "Spindle" : model.track.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "waveform").foregroundStyle(model.track.playing ? Color.cyan : Color.white.opacity(0.45))
            }
            if expanded {
                HStack(spacing: 14) {
                    Cover(track: model.track).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.track.title).font(.headline).lineLimit(1)
                        Text(model.track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Transport(model: model)
                }
            }
        }.padding(.horizontal, 15).padding(.vertical, 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 19, bottomTrailingRadius: 19))
        .preferredColorScheme(.dark).foregroundStyle(.white).contentShape(Rectangle())
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expanded = inside }
            resize(inside)
        }
    }
}

struct Turntable: View {
    @ObservedObject var model: Playback
    var body: some View {
        VStack(spacing: 19) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !model.track.playing)) { context in
                ZStack {
                    Circle().fill(.black)
                    ForEach(0..<22) { i in Circle().strokeBorder(.white.opacity(0.075), lineWidth: 1).padding(CGFloat(i * 4 + 8)) }
                    Cover(track: model.track).frame(width: 100, height: 100).clipShape(Circle())
                    Circle().fill(.black).frame(width: 9, height: 9)
                }.rotationEffect(.degrees(model.track.playing ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.6) * 100 : 0))
            }.frame(width: 300, height: 300)
            Text(model.track.title).font(.title2.bold()).lineLimit(1)
            Text(model.track.artist).foregroundStyle(.secondary).lineLimit(1)
            Transport(model: model)
        }.padding(30).frame(width: 480, height: 465).background(Color(red: 0.10, green: 0.12, blue: 0.17)).preferredColorScheme(.dark)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Playback()
    var status: NSStatusItem!, panel: NSPanel!, turntable: NSWindow?
    var lyricsWindow: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSHostingView(rootView: Island(model: model) { [weak self] in self?.position($0) })
        panel = p; position(false); p.orderFrontRegardless()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Spindle")
        let menu = NSMenu()
        for (name, action) in [("Open Turntable", #selector(showTurntable)), ("Open Synced Lyrics…", #selector(openLyrics)), ("Show or Hide Island", #selector(toggleIsland)), ("Quit Spindle", #selector(quit))] {
            let item = NSMenuItem(title: name, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        status.menu = menu
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        model.start()
    }
    @objc func screenChanged() { position(false) }
    func position(_ expanded: Bool) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let width: CGFloat = expanded ? 430 : 300
        let height: CGFloat = expanded ? 112 : max(37, screen.safeAreaInsets.top)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: true, animate: panel.isVisible && !reduceMotion)
    }
    @objc func toggleIsland() { if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() } }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func openLyrics() {
        let picker = NSOpenPanel()
        picker.title = "Choose timed lyrics for the current track"
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK, let url = picker.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = LRC.parse(text)
        guard !lines.isEmpty else {
            let alert = NSAlert(); alert.messageText = "No timed lyrics found"; alert.informativeText = "Choose an LRC file containing timestamps like [00:12.50]."; alert.runModal(); return
        }
        lyricsWindow?.close()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 430), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Spindle Lyrics"; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: LyricsView(model: model, lines: lines, title: model.track.title, artist: model.track.artist))
        window.center(); lyricsWindow = window; window.makeKeyAndOrderFront(nil)
    }
    @objc func showTurntable() {
        if turntable == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 465), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Spindle Turntable"; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Turntable(model: model)); window.center(); turntable = window
        }
        NSApp.activate(ignoringOtherApps: true); turntable?.makeKeyAndOrderFront(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
