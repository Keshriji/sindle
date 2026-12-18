import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices

// MARK: - the window

/// Frosted glass behind the whole window: whatever is on the desktop shows through, softened.
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

enum SettingsWindow {
    private static var win: NSWindow?

    static func show(player: NowPlaying, preview: @escaping () -> Void) {
        if win == nil {
            let host = NSHostingController(rootView: SettingsView(player: player, preview: preview))
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 920, height: 640))
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
        if let w = win { DispatchQueue.main.async { insetButtons(w) } }
    }

    private static var baseOrigins: [NSWindow.ButtonType: NSPoint] = [:]
    private static var watching = false

    /// The window is a rounded panel with a clear background, so the stock close / minimise buttons sat on the corner
    /// and stuck out past the curve. They are moved in, to line up with the sidebar's margin.
    private static func insetButtons(_ w: NSWindow) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = w.standardWindowButton(type) else { continue }
            if baseOrigins[type] == nil { baseOrigins[type] = b.frame.origin }
            if let o = baseOrigins[type] { b.setFrameOrigin(NSPoint(x: o.x + 10, y: o.y - 8)) }
        }
        w.standardWindowButton(.zoomButton)?.isHidden = true           // the window has a fixed size
        guard !watching else { return }
        watching = true
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { _ in
                DispatchQueue.main.async { insetButtons(w) }
            }
        }
    }
}

// MARK: - panes

enum Pane: String, CaseIterable, Identifiable {
    case nowPlaying = "Now Playing", island = "Island", lockScreen = "Lock Screen", desktop = "Desktop", lyrics = "Lyrics"
    case sound = "Sound", beatGlow = "Beat Glow", keys = "Keys", headphones = "Headphones"
    case wallpapers = "Wallpapers", faceUnlock = "Face Unlock", general = "General"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .nowPlaying: return "music.note"; case .island: return "capsule.fill"; case .lockScreen: return "lock.fill"
        case .desktop: return "macwindow"; case .lyrics: return "text.quote"; case .sound: return "speaker.wave.2.fill"
        case .beatGlow: return "light.max"; case .keys: return "keyboard"; case .headphones: return "headphones"
        case .wallpapers: return "photo.on.rectangle"; case .faceUnlock: return "faceid"; case .general: return "gearshape.fill"
        }
    }

    /// Words that find this pane in the search box.
    var keywords: String {
        switch self {
        case .nowPlaying: return "music spotify apple music safari chrome browser player cover"
        case .island: return "notch island shape floating glass hover click dashboard pages weather calendar timer notes tasks popups volume brightness charging focus"
        case .lockScreen: return "lock screen record cover card controls darkening title vinyl lens preview"
        case .desktop: return "desktop widget turntable sleeve aura lyrics card"
        case .lyrics: return "lyrics constellation big words lens web spider chrome silver metal spiral orbit ring frame shake terminal aura colour color background timing"
        case .sound: return "equalizer bars volume brightness edge sound"
        case .beatGlow: return "beat glow rim edges corners sides light thickness brightness motion colour lock"
        case .keys: return "keys typing key sounds keyboard click"
        case .headphones: return "headphones airpods battery bluetooth popup"
        case .wallpapers: return "wallpaper background paint"
        case .faceUnlock: return "face unlock camera private tabs"
        case .general: return "general login startup menu bar icon units fahrenheit clock sleep awake permissions camera accessibility location about"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var s = SettingsStore.shared
    @ObservedObject var face = FaceLock.shared
    @ObservedObject var player: NowPlaying
    @ObservedObject var bridge = BrowserBridge.shared
    @ObservedObject var keys = KeySoundEngine.shared
    @ObservedObject var license = Licensing.shared
    var preview: () -> Void
    @State private var pane: Pane = Pane(rawValue: UserDefaults.standard.string(forKey: "s.settingsPane") ?? "") ?? .nowPlaying
    @State private var lockPreviewStage = SettingsStore.shared.lockStage
    @State private var query = ""
    @State private var tint = Color.accentColor
    @State private var shown = false

    private let top: [Pane] = [.nowPlaying]
    private let features: [Pane] = [.island, .lockScreen, .desktop, .lyrics, .sound, .beatGlow, .keys, .headphones]
    private let bottom: [Pane] = [.wallpapers, .faceUnlock, .general]

    var body: some View {
        ZStack {
            VisualEffectView()
            background
            HStack(spacing: 0) {
                sidebar.frame(width: 240)
                detail
            }
        }
        .frame(width: 920, height: 640)
        .ignoresSafeArea()
        .onAppear { license.refresh(); Task { await license.sync() } }
        .onChange(of: pane) { _, p in UserDefaults.standard.set(p.rawValue, forKey: "s.settingsPane") }      // reopens where you left off
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .tint(tint)
        .onAppear { shown = true }
        // The window takes its colour from the album that is playing, and melts into the next one with the song.
        .task(id: player.track?.artworkURL) {
            if let c = await AlbumColor.from(player.track?.artworkURL) {
                withAnimation(.easeInOut(duration: 1.4)) { tint = c }
            }
        }
    }

    /// Soft pools of the cover colour. The pool drifts a little with each pane, so changing pane feels like moving through the colour.
    private var background: some View {
        let index: Double = Double(Pane.allCases.firstIndex(of: pane) ?? 0)
        return ZStack {
            Color.black.opacity(0.28)
            LinearGradient(colors: [tint.opacity(0.46), tint.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [tint.opacity(0.34), .clear], center: UnitPoint(x: 0.88, y: 0.10 + index * 0.07),
                           startRadius: 0, endRadius: 460)
            RadialGradient(colors: [tint.opacity(0.22), .clear], center: UnitPoint(x: 0.10, y: 0.95 - index * 0.04),
                           startRadius: 0, endRadius: 380)
        }
    }

    // MARK: sidebar

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private func matches(_ p: Pane) -> Bool {
        guard searching else { return true }
        let q = query.lowercased()
        return p.rawValue.lowercased().contains(q) || p.keywords.contains(q)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 13))
                if searching {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.09)))
            .padding(.horizontal, 14).padding(.top, 46).padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(top.filter(matches)) { p in row(p) }
                    let feat = features.filter(matches)
                    if !feat.isEmpty {
                        Text("FEATURES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 12).padding(.top, 14).padding(.bottom, 4)
                        ForEach(feat) { p in row(p) }
                    }
                }
                .padding(.horizontal, 10)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(bottom.filter(matches)) { p in row(p) }
            }
            .padding(.horizontal, 10).padding(.bottom, 14)
        }
    }

    private func status(_ p: Pane) -> String? {
        switch p {
        case .island: return s.islandOn ? "On" : "Off"
        case .lockScreen: return s.lockLyricsOn ? "On" : "Off"
        case .desktop: return s.widgetOn ? "On" : "Off"
        case .sound: return s.eqOn ? "On" : "Off"
        case .beatGlow: return s.glowOn ? "On" : "Off"
        case .keys: return s.keySoundsOn ? "On" : "Off"
        default: return nil
        }
    }

    private func row(_ p: Pane) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { pane = p } } label: {
            HStack(spacing: 10) {
                Image(systemName: p.icon).font(.system(size: 13, weight: .semibold)).frame(width: 20)
                Text(p.rawValue).font(.system(size: 13, weight: .medium))
                if p == .faceUnlock {
                    Text("BETA").font(.system(size: 8, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                }
                Spacer()
                if let st = status(p) { Text(st).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .foregroundStyle(pane == p ? Color.white : Color.white.opacity(0.78))
            .padding(.vertical, 7).padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 9).fill(pane == p ? Color.white.opacity(0.16) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: pane.icon).font(.system(size: 16, weight: .semibold))
                Text(pane.rawValue).font(.system(size: 20, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 28).padding(.top, 40).padding(.bottom, 14)
            ScrollView(showsIndicators: false) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28).padding(.bottom, 28)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .nowPlaying: nowPlayingPane
        case .island:     islandPane
        case .lockScreen: lockScreenPane
        case .desktop:    desktopPane
        case .lyrics:     lyricsPane
        case .sound:      soundPane
        case .beatGlow:   beatGlowPane
        case .keys:       keysPane
        case .headphones: headphonesPane
        case .wallpapers: wallpapersPane
        case .faceUnlock: faceUnlockPane
        case .general:    generalPane
        }
    }

    // MARK: building blocks

    private func asInt(_ b: Binding<Bool>) -> Binding<Int> {
        Binding<Int>(get: { b.wrappedValue ? 1 : 0 }, set: { b.wrappedValue = $0 == 1 })
    }

    private func card<C: View>(_ title: String? = nil, footer: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
            if let footer {
                Text(footer).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
        .padding(.bottom, 16)
    }

    private var divider: some View { Divider().opacity(0.18).padding(.leading, 14) }

    private func row<T: View>(_ title: String, _ subtitle: String? = nil, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func toggleRow(_ title: String, _ subtitle: String? = nil, _ isOn: Binding<Bool>) -> some View {
        row(title, subtitle) { Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch) }
    }

    private func sliderRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ fmt: String = "%.2f") -> some View {
        row(title) {
            HStack(spacing: 10) {
                Slider(value: value, in: range).frame(width: 220)
                    .onChange(of: value.wrappedValue) { _, _ in
                        if SettingsStore.shared.hapticsOn { Haptics.slider() }
                    }
                Text(String(format: fmt, value.wrappedValue)).font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
            }
        }
    }

    /// A row of rounded chips, one of them selected.
    private func chipsRow(_ title: String, _ options: [String], _ selection: Binding<Int>) -> some View {
        row(title) {
            HStack(spacing: 6) {
                ForEach(0..<options.count, id: \.self) { i in
                    Button { withAnimation(.easeOut(duration: 0.15)) { selection.wrappedValue = i } } label: {
                        Text(options[i]).font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(Capsule().fill(selection.wrappedValue == i ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(0.10))))
                            .foregroundStyle(selection.wrappedValue == i ? Color.white : Color.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func buttonRow(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title).font(.system(size: 13)).foregroundStyle(.tint); Spacer() }
                .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    struct Tile {
        let title: String
        let caption: String
        let preview: AnyView
    }

    /// A sound switch with a button that plays the sound, so you can hear what you are turning on.
    private func soundRow(_ title: String, _ sound: String, _ on: Binding<Bool>) -> some View {
        row(title, nil) {
            HStack(spacing: 12) {
                Button { NSSound(named: NSSound.Name(sound))?.play() } label: { Image(systemName: "play.circle.fill").font(.system(size: 17)) }
                    .buttonStyle(.plain).accessibilityLabel("Play \(title)")
                Toggle("", isOn: on).labelsHidden().toggleStyle(.switch)
            }
        }
    }

    /// Pictures to choose from, the chosen one outlined in the cover colour.
    private func tiles(_ items: [Tile], _ selection: Binding<Int>, width: CGFloat = 118) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 12)], alignment: .leading, spacing: 12) {
            ForEach(0..<items.count, id: \.self) { i in
                Button { withAnimation(.easeOut(duration: 0.18)) { selection.wrappedValue = i } } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        items[i].preview
                            .frame(height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(selection.wrappedValue == i ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(0.10)),
                                              lineWidth: selection.wrappedValue == i ? 2.5 : 1))
                        Text(items[i].title).font(.system(size: 12, weight: .semibold))
                        Text(items[i].caption).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
    }

    private func quickTile(_ icon: String, _ title: String, _ sub: String, _ isOn: Binding<Bool>) -> some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { isOn.wrappedValue.toggle() } } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34)
                    .background(Circle().fill(isOn.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(0.12))))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(sub).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(isOn.wrappedValue ? 0.12 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(isOn.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(0.08)), lineWidth: 1.2))
        }
        .buttonStyle(.plain)
    }

    private func colourPicker(_ title: String, _ r: Binding<Double>, _ g: Binding<Double>, _ b: Binding<Double>) -> some View {
        row(title) {
            ColorPicker("", selection: Binding<Color>(
                get: { Color(red: r.wrappedValue, green: g.wrappedValue, blue: b.wrappedValue) },
                set: { c in
                    let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
                    r.wrappedValue = Double(n.redComponent); g.wrappedValue = Double(n.greenComponent); b.wrappedValue = Double(n.blueComponent)
                })).labelsHidden()
        }
    }

    /// One player's Automation state: Spindle can only know it is blocked after a command has actually failed.
    private func automationRow(_ name: String, _ bundleID: String) -> some View {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        let blocked = player.denied.contains(name)
        let detail = blocked ? "Blocked. Spindle cannot control it." : (running ? "Running. No problem found." : "Not running")
        return row(name, detail) {
            if blocked {
                Button("Allow") { player.askAutomation(bundleID: bundleID, name: name) }
            } else if running {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Image(systemName: "circle.dashed").foregroundStyle(.secondary)
            }
        }
    }

    /// Opens the extension folder in Finder: the copy inside the app, or the one next to the source when run from a build folder.
    private static func revealExtension() {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Extension")) }
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Extension"))
        if let hit = candidates.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }) {
            NSWorkspace.shared.activateFileViewerSelecting([hit])
        } else if let url = URL(string: "https://github.com/Keshriji/sindle/tree/main/Extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Now Playing

    private var nowPlayingPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card {
                HStack(spacing: 14) {
                    AsyncImage(url: player.track?.artworkURL) { phase in
    switch phase {
    case .success(let image): image.resizable().scaledToFill()
    default: Color.white.opacity(0.1)
    }
}
                        .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.track?.title ?? "Nothing playing").font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(player.track.map { "\($0.artist) · \($0.source)" } ?? "Play something in Spotify, Music or a browser")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer()
                    HStack(spacing: 18) {
                        Button { player.send("previous track") } label: { Image(systemName: "backward.fill") }
                        Button { player.send("playpause") } label: { Image(systemName: (player.track?.isPlaying ?? false) ? "pause.fill" : "play.fill").font(.system(size: 20)) }
                        Button { player.send("next track") } label: { Image(systemName: "forward.fill") }
                    }
                    .buttonStyle(.plain).font(.system(size: 15))
                }
                .padding(14)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                quickTile("lock.fill", "Lock Screen", "Vinyl and player", $s.lockLyricsOn)
                quickTile("light.max", "Beat Glow", "Screen edge", $s.glowOn)
                quickTile("capsule.fill", "Notch Island", "Compact", $s.islandOn)
                quickTile("opticaldisc", "Desktop", "Turntable", $s.widgetOn)
            }
            .padding(.bottom, 16)
            card("Players") {
                row("Spotify and Apple Music", "Read and controlled through macOS") { Text("Always on").font(.system(size: 12)).foregroundStyle(.secondary) }
                divider
                toggleRow("Videos in the browser", "Safari, Chrome, Brave and Edge: YouTube, Spotify Web, SoundCloud and more", $s.browsersOn)
            }
            card("Player control", footer: "macOS asks once whether Spindle may control Spotify and Music. If you said No, play, pause, skip and the progress bar all do nothing, and the prompt cannot come back: use Allow to open the Automation page in System Settings and switch Spindle on.") {
                automationRow("Spotify", "com.spotify.client")
                divider
                automationRow("Music", "com.apple.Music")
            }
            card("Browser extension", footer: "Install the Spindle extension once and Safari, Chrome, Brave, Edge and Firefox tell Spindle exactly what is playing, with no browser switches to turn on. Chrome, Brave and Edge: open chrome://extensions, turn on Developer mode, choose Load unpacked, and pick the folder this button opens. Safari: download Spindle-Safari-Extension.zip from the GitHub Releases page (latest-build), open the app inside, then turn the extension on in Safari Settings, Extensions.") {
                row("Status", bridge.connected.map { "Connected to \($0)" } ?? (bridge.listening ? "Waiting for the extension" : "Not listening")) {
                    Circle().fill(bridge.connected != nil ? Color.green : Color.orange).frame(width: 9, height: 9)
                }
                divider
                row("Pairing code", "Click the extension icon, open its popup and paste this code once") {
                    HStack(spacing: 8) {
                        Text(bridge.pairingCode)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .textSelection(.enabled)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(bridge.pairingCode, forType: .string)
                        }
                        Button("New code") { bridge.regeneratePairing() }
                    }
                }
                divider
                row("Extension folder", "Load this into Chrome, Brave or Edge, or convert it for Safari") {
                    Button("Show in Finder") { Self.revealExtension() }
                }
            }
            card(footer: "Without the extension, Spindle can still read a browser through AppleScript. For that, turn on Develop, then Allow JavaScript from Apple Events in Safari, or View, Developer, Allow JavaScript from Apple Events in Chrome, Brave and Edge.") { EmptyView() }
        }
    }

    // MARK: Island

    private var islandPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Preview", footer: "Your island with the current settings: shape, size, background, cover or record, and the heart.") {
                HStack(spacing: 12) {
                    IslandMock(open: false, glass: s.glassStyle, floating: s.floatingIsland, scale: s.islandScale)
                        .frame(width: 120, height: 92).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    IslandMock(open: true, big: s.bigIsland, glass: s.glassStyle, record: s.turntable, floating: s.floatingIsland,
                               scale: s.islandScale, heart: s.islandHeartOn, url: player.track?.artworkURL,
                               playing: player.track?.isPlaying ?? true)
                        .frame(maxWidth: .infinity).frame(height: 92).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(14)
            }
            card("Size") {
                tiles([
                    Tile(title: "Compact", caption: "The player, nothing more", preview: AnyView(IslandMock(open: true, big: false, glass: s.glassStyle, record: s.turntable, floating: s.floatingIsland, heart: s.islandHeartOn, url: player.track?.artworkURL))),
                    Tile(title: "Big", caption: "Music, mirror and weather together", preview: AnyView(IslandMock(open: true, big: true, glass: s.glassStyle, record: s.turntable, floating: s.floatingIsland, heart: s.islandHeartOn, url: player.track?.artworkURL)))
                ], asInt($s.bigIsland), width: 200)
            }
            card("Shape") {
                tiles([
                    Tile(title: "Classic", caption: "Round the notch, from the top edge", preview: AnyView(IslandShapePreview(floating: false))),
                    Tile(title: "Floating", caption: "An oval under the top edge", preview: AnyView(IslandShapePreview(floating: true)))
                ], asInt($s.floatingIsland), width: 200)
            }
            card("Open") {
                chipsRow("Open with", ["Hover", "Click"], asInt($s.openOnClick))
                divider
                toggleRow("Haptic feedback", "A soft tap on the trackpad when the island opens", $s.hapticsOn)
                divider
                toggleRow("Wide dashboard straight away", "Music, mirror and weather together", $s.bigIsland)
                divider
                toggleRow("Fade out when nothing is playing", nil, $s.hideWhenIdle)
                divider
                toggleRow("Keep it open", "It will not close when you move away", $s.keepOpen)
            }
            card("Music bars and pixel pet", footer: "The pet sits where the record sits. \"All 3 bears\" is a brown bear, a panda and a polar bear walking as one stack.") {
                chipsRow("Bars style", ["Smooth", "Pixel"], $s.eqStyle)
                divider
                toggleRow("Pixel pet when nothing is playing", "Sleeps with no player open, walks when music stops, peeks every 10 s while it plays", $s.catOn)
                if s.catOn {
                    divider
                    chipsRow("Pet", ["Cat", "Brown bear", "Panda", "Polar bear", "All 3 bears", "Goku"], $s.petChoice)
                    if s.petChoice == 5 {
                        divider
                        toggleRow("Goku warms up when the music stops", "Your warm-up clip loops in the island while nothing plays. While music plays, your attack clip flies in from the left edge every 10 s.", $s.gokuWarmup)
                    }
                }
            }
            card("Look") {
                tiles([
                    Tile(title: "Black", caption: "Deep black, clean edges", preview: AnyView(IslandMock(open: true, big: s.bigIsland, glass: false, record: s.turntable, floating: s.floatingIsland, url: player.track?.artworkURL))),
                    Tile(title: "Glass", caption: "Translucent, with a bright rim", preview: AnyView(IslandMock(open: true, big: s.bigIsland, glass: true, record: s.turntable, floating: s.floatingIsland, url: player.track?.artworkURL)))
                ], asInt($s.glassStyle), width: 200)
                if s.glassStyle {
                    divider
                    chipsRow("Frost", ["Light", "Medium", "Heavy", "Solid"], $s.glassMaterial)
                    divider
                    sliderRow("Darkness", $s.glassTint, 0...0.8)
                    divider
                    toggleRow("Fade from the notch", "Black at the notch, clearing to frosted glass below", $s.glassFade)
                    divider
                    toggleRow("Liquid glass", "A Metal shader: crystal clear at the bottom, with a bright rim and a soft glow inside it", $s.glassLiquid)
                }
                divider
                tiles([
                    Tile(title: "Cover", caption: "The album picture", preview: AnyView(IslandMock(open: true, big: s.bigIsland, glass: s.glassStyle, record: false, floating: s.floatingIsland, url: player.track?.artworkURL))),
                    Tile(title: "Vinyl", caption: "A small record turning", preview: AnyView(IslandMock(open: true, big: s.bigIsland, glass: s.glassStyle, record: true, floating: s.floatingIsland, url: player.track?.artworkURL)))
                ], asInt($s.turntable), width: 200)
                divider
                chipsRow("Left button", ["Heart", "Disabled"], Binding(get: { s.islandHeartOn ? 0 : 1 }, set: { s.islandHeartOn = ($0 == 0) }))
                divider
                sliderRow("Size", $s.islandScale, 0.8...1.3)
                divider
                sliderRow("Animation speed", $s.animSpeed, 0.6...2.0)
            }
            card("Pages", footer: "The icons down the right edge of the wide dashboard.") {
                ForEach(Array(RailItem.allCases.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { divider }
                    toggleRow(item.title, nil, Binding(get: { s.railOn(item.key) }, set: { s.setRail(item.key, $0) }))
                }
            }
            card("Moments", footer: "Little pop-ups that slide out either side of the notch.") {
                toggleRow("Pop-ups", "The master switch for the ones below", $s.toastsOn)
                divider
                toggleRow("Volume and brightness", nil, $s.toastVolume)
                divider
                toggleRow("Charging", nil, $s.toastCharging)
                divider
                toggleRow("Focus", nil, $s.toastFocus)
                divider
                toggleRow("Headphones", nil, $s.toastHeadphones)
            }
            card("Trial", footer: "While the free days last, a small note such as \"2 DAYS TRIAL LEFT\" slides out of the notch. It waits for other pop-ups and for the island to be closed. Click it for the exact end date.") {
                toggleRow("Trial countdown in the notch", nil, $s.trialNoticeOn)
                divider
                sliderRow("Stays for (seconds)", $s.trialNoticeSeconds, 2...15, "%.0f")
            }
        }
    }

    // MARK: Lock Screen

    private var lockScreenPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Preview", footer: "The real lock screen, live. Every switch below changes it here at once. Pick which stage to look at.") {
                VStack(spacing: 10) {
                    LockLivePreview(forced: LockMode(rawValue: lockPreviewStage) ?? .lyrics, realTrack: player.track)
                    Picker("", selection: $lockPreviewStage) {
                        Text("Record").tag(0); Text("Cover").tag(1); Text("Lyrics").tag(2)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                .padding(14)
            }
            card("Sounds") {
                soundRow("Lock sound", "Tink", $s.lockSoundLock)
                divider
                soundRow("Unlock sound", "Pop", $s.lockSoundUnlock)
            }
            card("Lock screen") {
                toggleRow("Show on the lock screen", "Record, cover and lyrics when the Mac locks", $s.lockLyricsOn)
                divider
                chipsRow("Starts with", ["Record", "Cover", "Lyrics"], $s.lockStage)
                divider
                toggleRow("Play, pause and skip in the card", nil, $s.lockControlsOn)
                divider
                toggleRow("Clock with the lyrics", "The date and time in glass, where the system clock sits", $s.lockClockOn)
            }
            card("Look") {
                toggleRow("Small record in cover and lyrics", nil, $s.lockRecordOn)
                divider
                sliderRow("Record size", $s.lockRecordSize, 100...240, "%.0f")
                divider
                sliderRow("Screen darkening", $s.lockDim, 0...1)
                divider
                toggleRow("Song title and artist", nil, $s.lockTitleOn)
                divider
                toggleRow("Next line", nil, $s.lockNextLineOn)
                divider
                divider
                chipsRow("Glass", ["Liquid", "Frosted", "Dark"], $s.lockGlass)
                divider
                sliderRow("Lens bend", $s.lensBend, 0...1)
            }
            card("Try it", footer: "The record turns under the clock. Click it to lift the cover, click the cover to fill the screen with lyrics, click the card to go back. Play a song first.") {
                buttonRow("Preview for 10 seconds", preview)
            }
        }
    }

    // MARK: Desktop

    private var desktopPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Widget") {
                toggleRow("Show the desktop widget", "Click it to switch style, drag it to move it", $s.widgetOn)
                divider
                tiles([
                    Tile(title: "Turntable", caption: "A record turning on a deck", preview: AnyView(DesktopStyleMini(style: 0, player: player))),
                    Tile(title: "Record sleeve", caption: "The record slides out of its sleeve", preview: AnyView(DesktopStyleMini(style: 1, player: player))),
                    Tile(title: "Aura", caption: "The cover as soft light", preview: AnyView(DesktopStyleMini(style: 2, player: player)))
                ], $s.widgetStyle)
            }
            card("Lyrics") {
                toggleRow("Lyrics on the desktop", "A card in your chosen lyric style. Drag it anywhere", $s.desktopLyricsOn)
            }
        }
    }

    // MARK: Lyrics

    private var lyricStyleTiles: [Tile] {
        [
            Tile(title: "Constellation", caption: "Words join into a network", preview: AnyView(LyricStylePreview(style: 0))),
            Tile(title: "Big Words", caption: "One huge word at a time", preview: AnyView(LyricStylePreview(style: 1))),
            Tile(title: "Focus", caption: "The line in focus", preview: AnyView(LyricStylePreview(style: 2))),
            Tile(title: "Terminal", caption: "Typed out in green", preview: AnyView(LyricStylePreview(style: 3))),
            Tile(title: "Aura", caption: "A turning drum of words", preview: AnyView(LyricStylePreview(style: 4))),
            Tile(title: "Mist", caption: "Sharp cover, drifting fog, words fly in", preview: AnyView(LyricStylePreview(style: 5))),
            Tile(title: "Lens", caption: "Three words, glass-streak changes", preview: AnyView(LyricStylePreview(style: 6))),
            Tile(title: "Web", caption: "A spider spins each line into a web", preview: AnyView(LyricStylePreview(style: 7))),
            Tile(title: "Chrome", caption: "Inflated liquid-chrome words", preview: AnyView(LyricStylePreview(style: 8))),
            Tile(title: "Orbit", caption: "Every word rides a wide, tilted oval", preview: AnyView(LyricStylePreview(style: 9))),
            Tile(title: "Fly Through 2", caption: "Words fly in from a vanishing point", preview: AnyView(LyricStylePreview(style: 10))),
            Tile(title: "Spiral", caption: "Words orbit a ring in 3D", preview: AnyView(LyricStylePreview(style: 11))),
            Tile(title: "Plunge", caption: "One word, camera zooms through", preview: AnyView(LyricStylePreview(style: 12))),
            Tile(title: "Tideline", caption: "Words ride a glowing wave", preview: AnyView(LyricStylePreview(style: 13))),
            Tile(title: "Polaris", caption: "Every word a star in a thin star-map", preview: AnyView(LyricStylePreview(style: 14))),
            Tile(title: "Globe", caption: "Words orbit a glass sphere", preview: AnyView(LyricStylePreview(style: 15)))
        ]
    }

    private struct Swatch: Identifiable {
        let id: String
        let colour: Color
        let mode: Int
        let rgb: (Double, Double, Double)
    }

    private let swatches: [Swatch] = [
        Swatch(id: "White", colour: .white, mode: 0, rgb: (1, 1, 1)),
        Swatch(id: "Cover", colour: Color(white: 0.5), mode: 1, rgb: (1, 1, 1)),
        Swatch(id: "Red", colour: Color(red: 1, green: 0.27, blue: 0.23), mode: 2, rgb: (1, 0.27, 0.23)),
        Swatch(id: "Orange", colour: Color(red: 1, green: 0.62, blue: 0.04), mode: 2, rgb: (1, 0.62, 0.04)),
        Swatch(id: "Yellow", colour: Color(red: 1, green: 0.84, blue: 0.04), mode: 2, rgb: (1, 0.84, 0.04)),
        Swatch(id: "Green", colour: Color(red: 0.2, green: 0.84, blue: 0.29), mode: 2, rgb: (0.2, 0.84, 0.29)),
        Swatch(id: "Teal", colour: Color(red: 0.19, green: 0.82, blue: 0.78), mode: 2, rgb: (0.19, 0.82, 0.78)),
        Swatch(id: "Blue", colour: Color(red: 0.04, green: 0.52, blue: 1), mode: 2, rgb: (0.04, 0.52, 1)),
        Swatch(id: "Purple", colour: Color(red: 0.75, green: 0.35, blue: 0.95), mode: 2, rgb: (0.75, 0.35, 0.95)),
        Swatch(id: "Pink", colour: Color(red: 1, green: 0.18, blue: 0.33), mode: 2, rgb: (1, 0.18, 0.33)),
        Swatch(id: "Rainbow", colour: Color(white: 0.5), mode: 3, rgb: (1, 1, 1))
    ]

    private func swatchSelected(_ w: Swatch) -> Bool {
        if w.mode != 2 { return s.lyricColorMode == w.mode }
        guard s.lyricColorMode == 2 else { return false }
        return abs(s.lyricR - w.rgb.0) < 0.02 && abs(s.lyricG - w.rgb.1) < 0.02 && abs(s.lyricB - w.rgb.2) < 0.02
    }

    private var swatchRow: some View {
        HStack(spacing: 9) {
            ForEach(swatches) { w in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        s.lyricColorMode = w.mode
                        if w.mode == 2 { s.lyricR = w.rgb.0; s.lyricG = w.rgb.1; s.lyricB = w.rgb.2 }
                    }
                } label: {
                    ZStack {
                        if w.id == "Rainbow" {
                            Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
                        } else if w.id == "Cover" {
                            Circle().fill(tint)
                        } else {
                            Circle().fill(w.colour)
                        }
                        if swatchSelected(w) {
                            Circle().strokeBorder(Color.white, lineWidth: 2.5).padding(-3)
                        }
                    }
                    .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(w.id)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var lyricsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Preview", footer: "Sample synced lyrics in the style, background and colours you choose. It uses the song that is playing for the cover.") {
                LockLivePreview(forced: .lyrics, realTrack: player.track).padding(14)
            }
            card("Style", footer: styleNote(s.lyricStyle)) {
                LyricTilesView(items: lyricStyleTiles, selection: $s.lyricStyle)
            }
            if s.lyricStyle == 8 {
                card("Chrome", footer: "Shake is how hard letters wobble as a word lands (1 matches the reference). Shine is the strength of the highlights. Glints are the rare four-point twinkles. Cooper Black is used only if it is installed.") {
                    sliderRow("Letter shake", $s.chromeShake, 0...1.5)
                    divider
                    sliderRow("Shine", $s.chromeShine, 0.4...1.5)
                    divider
                    sliderRow("Glints", $s.chromeSparkles, 0...1.5)
                    divider
                    chipsRow("Letterforms", ["Rounded", "Cooper Black"], $s.chromeFace)
                }
            }
            if s.lyricStyle == 15 {
                card("Globe", footer: "The globe is drawn over the lyrics background chosen above. Its colours come from the album cover.") {
                    sliderRow("Globe size", $s.globeSize, 0.30...0.50)
                    divider
                    toggleRow("Thin glass edge", nil, $s.globeOutline)
                    divider
                    toggleRow("Colours from the album cover", nil, $s.globeAlbumColour)
                }
            }
            if s.lyricStyle == 12 {
                card("Plunge", footer: "Motion blur is the smear and zoom streaks as words change (0 turns it off). Camera is the punch-in, pull-back and slow drift. System bold matches the reference; Rounded heavy is softer. The words are drawn over the background you chose above.") {
                    sliderRow("Motion blur", $s.wellBlur, 0...1.5, "%.2f")
                    divider
                    sliderRow("Camera", $s.wellCamera, 0...1.5, "%.2f")
                    divider
                    chipsRow("Letterforms", ["System bold", "Rounded heavy"], $s.wellFace)
                }
            }
            if s.lyricStyle == 11 {
                card("Spiral", footer: "Motion blur is how much moving words smear along their path (0 turns it off). The frame is the thin glowing display outline.") {
                    sliderRow("Motion blur", $s.spiralBlur, 0...1.5, "%.2f")
                    divider
                    toggleRow("Display frame", nil, $s.spiralFrame)
                }
            }
            if s.lyricStyle == 10 {
                card("Fly Through 2", footer: "Motion blur and glow strength. Particles are the dust and star streaks.") {
                    sliderRow("Motion blur", $s.flyBlur, 0...2, "%.2f")
                    divider
                    sliderRow("Glow", $s.flyGlow, 0...2, "%.2f")
                    divider
                    sliderRow("Word weight", $s.flyWeight, 0.5...0.65, "%.2f")
                    divider
                    toggleRow("Particles", nil, $s.flyParticles)
                    divider
                    toggleRow("Tint with cover colour", nil, $s.flyTint)
                    divider
                    toggleRow("Lit frame", nil, $s.flyFrame)
                    divider
                    toggleRow("Clock and track", nil, $s.flyClock)
                }
            }
            card("Where") {
                toggleRow("Open when locked", nil, $s.lockLyricsOn)
                divider
                toggleRow("On the desktop", nil, $s.desktopLyricsOn)
                divider
                toggleRow("Keep the screen on while lyrics play", nil, $s.screenKeeper)
            }
            card("Colour", footer: "White, the album's colour, one of your own, or a different colour for every word.") {
                swatchRow
                if s.lyricColorMode == 2 {
                    divider
                    colourPicker("Custom colour", $s.lyricR, $s.lyricG, $s.lyricB)
                }
            }
            card("Background", footer: bgNote(s.lyricBgStyle)) {
                chipsRow("Style", ["Classic", "Fluid", "Direct", "White", "Black"], $s.lyricBgStyle)
                divider
                if s.lyricBgStyle == 1 {
                    sliderRow("Blur", $s.fluidBlur, 0...1, "%.2f")
                    divider
                } else if s.lyricBgStyle == 0 {
                    chipsRow("Desktop card", ["Dark", "Album cover"], $s.lyricBackground)
                    divider
                }
                toggleRow("Constellation behind Aura and Big Words", nil, $s.constellationBehind)
                divider
                toggleRow("Twinkling stars", nil, $s.starsOn)
            }
            card("Timing", footer: "Lyrics come from LRCLIB when a synced version exists.") {
                sliderRow("Seconds early", $s.lyricOffset, -2...2)
                divider
                sliderRow("Scatter (desktop card)", $s.lyricScatter, 0...1)
            }
        }
    }

    private func bgNote(_ i: Int) -> String {
        switch i {
        case 1: return "Fluid: slow, soft colour drawn from the album cover, moving on its own and easing to the next song's colours. Blur 0.20 keeps the cover's own colours fairly sharp; 1 is fully soft."
        case 2: return "Direct: the album cover as it is, with no blur and no effect."
        case 3: return "White: a plain white screen. The words, clock and card turn dark so they stay readable."
        case 4: return "Black: a plain black screen behind the lyrics."
        default: return "Classic: each lyric style's own original background."
        }
    }

    private func styleNote(_ style: Int) -> String {
        switch style {
        case 0:  return "Constellation: every word of the song becomes a point; thin lines join them into a growing network, with a ring on the word being sung. Fills the lock screen."
        case 5:  return "Mist: one huge word at a time flies in from its small spot and smears away as the next arrives, while the next two wait small above it. Fills the lock screen."
        case 1:  return "Big Words: the word being sung is huge, the one before it small above, the next one small and italic below, with a little picture beside words like \"lights\" or \"down\". Fills the lock screen."
        case 2:  return "Focus: the current line is sharp, the lines around it blur away."
        case 6:  return "Lens: three words at a time, the one before small above, the one being sung huge, the next small below. Each change smears into a glass streak; the last word of a line cracks and shatters. Fills the lock screen."
        case 7:  return "Web: a white spider hangs beside a web. Each word of the line lands on its own spot with a bright thread and a ring, the earlier words stay as small labels, and the last word swells huge. The spider's horns unfold as the line goes on. Fills the lock screen."
        case 8:  return "Chrome: one word at a time in inflated, mirror-polished liquid chrome with real reflections, the word before small above and the next small below. Words land with a springy overshoot and a tiny shake, light slides across the metal and rare glints twinkle. Fills the lock screen."
        case 9:  return "Orbit: every word rides a wide, tilted oval. The word being sung swings to the middle, big and bright, while the next ones circle above in small curved type. Fills the lock screen."
        case 10: return "Fly Through 2: words fly in from a vanishing point, grow, hold, then smear past the camera. Fills the lock screen."
        case 13: return "Tideline: the lyrics ride a flowing wave of light. The word being sung rises large above the line while the rest drift past, and the words and the wave are lit in the colours of the album cover. Fills the lock screen."
        case 14: return "Polaris: every word becomes a point in a thin, angular star-map. Lines join the words as they are sung, a ring marks the one being sung, and it glows large beside its star in the colours of the album artwork. Fills the lock screen."
        case 15: return "Globe: the lyrics run round a transparent glass sphere on three tilted rings. The word being sung is large and bold at the front, the others are smaller and fainter towards the sides and the back. The colours come from the album cover. Fills the lock screen."
        case 12: return "Plunge: one big bold word at a time in the exact centre, lit in the colours of the album. Each change is a camera move: the old word is flown through, zooming at you and smearing, while the new one grows from a tiny size with a little overshoot; the camera pushes in slowly while a word is held. Short ghosted overlaps, and a small word sometimes sits above a narrow one. Only the words are drawn, over the background chosen above. Fills the lock screen."
        case 11: return "Spiral: words travel on a ring in 3D. The word being sung is huge at the bottom, bent along the ring; the next words curl away smaller and fainter, and the one just sung flies past you with a motion blur. A thin glowing frame sits around it. Fills the lock screen."
        case 3:  return "Terminal: the line is typed out in green with a blinking cursor."
        default: return "Aura: one huge word at a time on a turning 3D drum, at the heart of the screen. Fills the lock screen."
        }
    }

    // MARK: Sound

    private var soundPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Preview") { EqLivePreview().padding(14) }
            card("Equalizer", footer: "Moves with the real sound once macOS lets Spindle hear system audio. Until then the bars play a gentle demo pattern.") {
                toggleRow("Show the equalizer in the island", nil, $s.eqOn)
                divider
                chipsRow("Style", ["Smooth", "Pixel"], $s.eqStyle)
                divider
                row("Bars") { Stepper("\(s.eqBars)", value: $s.eqBars, in: 3...8) }
                divider
                chipsRow("Colour", ["White", "Rainbow"], $s.eqColorMode)
                divider
                sliderRow("Sensitivity", $s.eqSensitivity, 0.3...3.0)
            }
            card("Edge bars") {
                toggleRow("Volume and brightness on the screen edges", "Hover a bar to widen it, drag to change", $s.edgeSlidersOn)
            }
        }
    }

    // MARK: Beat Glow

    private var glowStyleTiles: [Tile] {
        [
            Tile(title: "Rim", caption: "A line of light round the whole screen", preview: AnyView(GlowStylePreview(style: 0))),
            Tile(title: "Edges", caption: "Light along every edge", preview: AnyView(GlowStylePreview(style: 1))),
            Tile(title: "Corners", caption: "Out of the four corners", preview: AnyView(GlowStylePreview(style: 2))),
            Tile(title: "Sides", caption: "Left and right only", preview: AnyView(GlowStylePreview(style: 3))),
            Tile(title: "Sweep", caption: "A bright arc that travels round the screen edge", preview: AnyView(GlowStylePreview(style: 4)))
        ]
    }

    private var beatGlowPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Preview", footer: "The real glow on a miniature screen. Style, thickness, brightness, softness, motion and colour all show here.") {
                GlowLivePreview(player: player).padding(14)
            }
            card(footer: "Light on your screen, flicking to the beat.") {
                toggleRow("Beat Glow", nil, $s.glowOn)
                divider
                toggleRow("Only while music is playing", nil, $s.glowOnlyWhilePlaying)
            }
            card("Style") { tiles(glowStyleTiles, $s.glowStyle, width: 130) }
            card("Light") {
                sliderRow("Thickness", $s.glowThickness, 2...24, "%.0f")
                divider
                sliderRow("Brightness", $s.glowIntensity, 0.2...1)
                divider
                sliderRow("Softness", $s.glowBlur, 4...40, "%.0f")
                divider
                chipsRow("Motion", ["To the beat", "Steady"], $s.glowMotion)
                if s.glowMotion == 1 {
                    divider
                    sliderRow("Pulse (BPM)", $s.glowBPM, 60...180, "%.0f")
                }
                divider
                chipsRow("Colours", ["From the album", "My colour", "Rainbow"], $s.glowColorMode)
                if s.glowColorMode == 1 {
                    divider
                    colourPicker("My colour", $s.glowR, $s.glowG, $s.glowB)
                }
            }
            card(footer: "The light reacts to what plays on this Mac. It only listens for the beat: nothing is recorded or sent anywhere.") {
                toggleRow("On the lock screen", nil, $s.glowOnLock)
                divider
                buttonRow("Reset Beat Glow") { s.resetGlow() }
            }
        }
    }

    // MARK: Keys

    private var keysPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Key sounds", footer: "Spindle has to see key presses to click for them, which macOS treats as Input Monitoring. Nothing you type is recorded or stored.") {
                toggleRow("A click on every key press", "A click when a key goes down and a softer one when it comes up", $s.keySoundsOn)
                divider
                chipsRow("Set", ["Office", "Retro", "Soft"], $s.keySoundSet)
                divider
                sliderRow("Volume", $s.keySoundVolume, 0...1)
                divider
                row("Access", keys.trusted ? "Spindle can hear key presses" : "Needed for clicks outside Spindle's own windows") {
                    if keys.trusted {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Allow") { keys.requestAccess() }
                    }
                }
                divider
                buttonRow("Play a test click") { keys.test() }
            }
        }
    }

    // MARK: Headphones

    private var headphonesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("In the player", footer: "Which earbuds the island shows when your headphones connect. The battery levels come from macOS, and nothing shows unless they really are connected.") {
                tiles([
                    Tile(title: "AirPods Pro", caption: "The stem and silicone tips", preview: AnyView(HeadphoneTile(symbol: "airpodspro"))),
                    Tile(title: "AirPods", caption: "The classic open design", preview: AnyView(HeadphoneTile(symbol: "airpods")))
                ], $s.headphoneIcon, width: 200)
            }
            card("Headphones", footer: "Battery for each earbud and the case shows in the island's Headphones page.") {
                toggleRow("Pop-up when they connect", nil, $s.toastHeadphones)
                divider
                toggleRow("Headphones page in the dashboard", nil, Binding(get: { s.railOn("status") }, set: { s.setRail("status", $0) }))
            }
        }
    }

    // MARK: Wallpapers

    private var wallpapersPane: some View {
        WallpaperLibraryView()
    }

    // MARK: Face Unlock

    private var faceUnlockPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card(footer: "Turn it on to hide Tray, Notes, Tasks and Diary until the camera knows it is you. A convenience lock, not strong security: a photo of you might fool it. It does not unlock your Mac. Touch ID or your password always works.") {
                toggleRow("Lock private tabs until it's you", nil, $s.faceLockOn)
                divider
                buttonRow(face.enrolled > 0 ? "Redo Face Unlock" : "Set up Face Unlock") { face.startEnrol() }
                if face.enrolled > 0 {
                    divider
                    buttonRow("Remove my face data") { face.resetFace() }
                }
                if !face.status.isEmpty {
                    divider
                    note(face.status)
                }
            }
            card("Strictness", footer: "Lower is stricter. The score shown while it looks for you tells you where to set this.") {
                sliderRow("Needs under", $face.threshold, 0.2...0.9)
            }
        }
    }

    static func automationGranted() -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.spotify.client")
        guard let desc = target.aeDesc else { return false }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false)
        return status == noErr
    }

    // MARK: General

    private func permRow(_ title: String, _ detail: String, _ granted: Bool?, _ pane: String) -> some View {
        row(title, detail) {
            HStack(spacing: 8) {
                Image(systemName: granted == true ? "checkmark.circle.fill" : (granted == false ? "xmark.circle" : "questionmark.circle"))
                    .foregroundStyle(granted == true ? Color.green : Color.secondary)
                Button("Open") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Show") {
                toggleRow("Dynamic island", nil, $s.islandOn)
                divider
                toggleRow("Lock screen lyrics", nil, $s.lockLyricsOn)
                divider
                toggleRow("Beat Glow", nil, $s.glowOn)
                divider
                toggleRow("Desktop widget", nil, $s.widgetOn)
                divider
                toggleRow("Lyrics on the desktop", nil, $s.desktopLyricsOn)
                divider
                toggleRow("Volume and brightness edge bars", nil, $s.edgeSlidersOn)
            }
            card("Startup", footer: "If you hide the menu bar icon, open Spindle again from Applications to bring these settings back.") {
                toggleRow("Open Spindle at login", nil, $s.launchAtLogin)
                divider
                toggleRow("Menu bar icon", nil, $s.showMenuIcon)
            }
            card("Units and clock") {
                toggleRow("Temperature in °F", nil, $s.fahrenheit)
                divider
                chipsRow("Clock font", ["Rounded", "Serif", "Mono"], $s.clockFont)
            }
            card("Permissions", footer: "Builds from GitHub keep the same signature, so a permission you allow stays allowed. Reopen this window to refresh the ticks.") {
                permRow("Audio capture", "Equalizer and Beat Glow follow the music. Asked once.", nil, "Privacy_ScreenCapture")
                divider
                permRow("Accessibility", "Typing speed and key sounds", AXIsProcessTrusted(), "Privacy_Accessibility")
                divider
                permRow("Camera", "Mirror and Face Unlock", AVCaptureDevice.authorizationStatus(for: .video) == .authorized, "Privacy_Camera")
                divider
                permRow("Automation", "Spotify, Music, Safari and Chrome", Self.automationGranted(), "Privacy_Automation")
                divider
                permRow("Location", "Weather. Without it your approximate city is used", nil, "Privacy_LocationServices")
                divider
                permRow("Full Disk Access", "Focus mode pop-up", nil, "Privacy_AllFiles")
            }
            card("Licence", footer: "The code is checked with the Spindle site, so it must be a real one. One code works on two Macs. To move it, turn it off on the old Mac first. Turn off needs the internet; with no connection, Spindle keeps the last answer it got.") {
                row("Spindle", license.summary) {
                    if license.isLicensed {
                        Button("Turn Off on This Mac") { Task { await license.deactivate() } }
                            .disabled(license.busy)
                    } else {
                        Button("Enter code…") { NotchLicence.show() }
                    }
                }
                if let note = license.notice {
                    divider
                    row("Licence server", note) {
                        Button("Try again") { Task { await license.sync() } }.disabled(license.busy)
                    }
                }
                if license.isLicensed {
                    divider
                    row("Code", "Checked with the Spindle site") {
                        Text(license.storedCode).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            card("About", footer: "Spindle is an independent app and isn't affiliated with Spotify, Apple or Google. Weather: MET Norway. Lyrics: LRCLIB.") {
                row("Version") { Text("0.1.0").foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: - little pictures for the tiles

struct SymbolPreview: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom)
            Image(systemName: name).font(.system(size: 26)).foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// The two island shapes: attached to the notch, or floating under the top edge.
struct IslandShapePreview: View {
    let floating: Bool
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 3).fill(Color.black).frame(width: 34, height: 7).offset(y: 0)
            if floating {
                Capsule().fill(Color.black).frame(width: 66, height: 15).overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
                    .offset(y: 16)
            } else {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(Color.black)
                    .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).strokeBorder(Color.white.opacity(0.18)))
                    .frame(width: 72, height: 24)
            }
        }
    }
}

/// A miniature of each lyric style, drawn rather than animated.
struct LyricTilesView: View {
    let items: [SettingsView.Tile]
    @Binding var selection: Int
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], alignment: .leading, spacing: 12) {
            ForEach(0..<items.count, id: \.self) { i in
                Button { withAnimation(.easeOut(duration: 0.18)) { selection = i } } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        items[i].preview
                            .frame(height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(selection == i ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(0.10)),
                                              lineWidth: selection == i ? 2.5 : 1))
                        Text(items[i].title).font(.system(size: 12, weight: .semibold))
                        Text(items[i].caption).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
    }
}

struct LyricStylePreview: View {
    let style: Int
    var body: some View {
        ZStack {
            Color.black
            switch style {
            case 0:
                Canvas { ctx, size in
                    let pts: [CGPoint] = [CGPoint(x: 0.12, y: 0.65), CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.5, y: 0.6),
                                          CGPoint(x: 0.68, y: 0.28), CGPoint(x: 0.88, y: 0.55)]
                    var path = Path()
                    for (i, p) in pts.enumerated() {
                        let pt = CGPoint(x: p.x * size.width, y: p.y * size.height)
                        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    ctx.stroke(path, with: .color(.white.opacity(0.7)), lineWidth: 0.8)
                    for p in pts {
                        let pt = CGPoint(x: p.x * size.width, y: p.y * size.height)
                        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 2, y: pt.y - 2, width: 4, height: 4)), with: .color(.white))
                    }
                    ctx.stroke(Path(ellipseIn: CGRect(x: pts[3].x * size.width - 6, y: pts[3].y * size.height - 6, width: 12, height: 12)),
                               with: .color(.white), lineWidth: 1)
                }
            case 1:
                VStack(spacing: 1) {
                    Text("the").font(.system(size: 7, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    Text("Big").font(.system(size: 24, weight: .heavy)).foregroundStyle(.tint)
                    Text("words").font(.system(size: 8, weight: .bold)).italic().foregroundStyle(.white)
                }
            case 2:
                VStack(spacing: 2) {
                    Text("line before").font(.system(size: 8)).foregroundStyle(.white.opacity(0.5)).blur(radius: 1.5)
                    Text("In focus").font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                    Text("line after").font(.system(size: 8)).foregroundStyle(.white.opacity(0.5)).blur(radius: 1.5)
                }
            case 3:
                Text("> let the needle_").font(.system(size: 9, design: .monospaced)).foregroundStyle(.green)
            case 5:
                ZStack {
                    LinearGradient(colors: [Color(white: 0.12), Color(white: 0.42)], startPoint: .leading, endPoint: .trailing)
                    Ellipse().fill(Color.white.opacity(0.25)).frame(width: 70, height: 40).blur(radius: 8).offset(x: 14)
                    HStack(spacing: 3) {
                        Text("fly").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        Text("in").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.5)).offset(y: -9)
                    }
                }
            case 6:
                ZStack {
                    Color(white: 0.06)
                    Circle().fill(Color(red: 0.62, green: 0.72, blue: 0.2).opacity(0.75)).frame(width: 64, height: 64).blur(radius: 9).offset(y: -4)
                    VStack(spacing: 2) {
                        Text("the").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.9))
                        Text("lens").font(.system(size: 22, weight: .heavy)).foregroundStyle(.white)
                        Text("glass").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.9))
                    }
                }
            case 7:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.1, green: 0.05, blue: 0.03), Color(red: 0.72, green: 0.33, blue: 0.12)], startPoint: .top, endPoint: .bottom)
                    Canvas { ctx, sz in
                        let hub = CGPoint(x: sz.width * 0.68, y: sz.height * 0.5)
                        let spots: [(CGFloat, CGFloat)] = [(0.12, 0.18), (0.08, 0.5), (0.18, 0.82), (0.34, 0.3), (0.3, 0.68)]
                        var web = Path()
                        for sp in spots {
                            web.move(to: hub)
                            web.addLine(to: CGPoint(x: sp.0 * sz.width, y: sp.1 * sz.height))
                        }
                        ctx.stroke(web, with: .color(Color.white.opacity(0.35)), lineWidth: 0.8)
                        var body = Path()
                        body.move(to: CGPoint(x: hub.x, y: hub.y + 14))
                        body.addLine(to: CGPoint(x: hub.x - 6, y: hub.y - 4))
                        body.addQuadCurve(to: CGPoint(x: hub.x + 6, y: hub.y - 4), control: CGPoint(x: hub.x, y: hub.y - 11))
                        body.closeSubpath()
                        ctx.fill(body, with: .color(.white))
                        var horns = Path()
                        horns.move(to: CGPoint(x: hub.x - 4, y: hub.y - 8))
                        horns.addQuadCurve(to: CGPoint(x: hub.x - 17, y: hub.y - 24), control: CGPoint(x: hub.x - 18, y: hub.y - 8))
                        horns.move(to: CGPoint(x: hub.x + 4, y: hub.y - 8))
                        horns.addQuadCurve(to: CGPoint(x: hub.x + 14, y: hub.y - 20), control: CGPoint(x: hub.x + 15, y: hub.y - 8))
                        ctx.stroke(horns, with: .color(.white), lineWidth: 1.6)
                    }
                    Text("hold").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).offset(x: -24, y: 16)
                }
            case 8:
                ZStack {
                    Color(red: 0.012, green: 0.014, blue: 0.034)
                    Text("chrome").font(.system(size: 20, weight: .black, design: .rounded)).foregroundStyle(.white)
                }
            case 9:
                ZStack {
                    RadialGradient(colors: [Color(red: 0.040, green: 0.050, blue: 0.105), Color(red: 0.027, green: 0.035, blue: 0.078)], center: .center, startRadius: 0, endRadius: 60)
                    Text("orbit").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                }
            case 10:
                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.05)
                    Text("fly").font(.system(size: 16, weight: .heavy)).foregroundStyle(.white.opacity(0.8))
                        .offset(x: 4, y: 6)
                    Text("through").font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.4))
                        .offset(x: -18, y: -14)
                }
            case 11:
                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.05)
                    Text("spiral").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundStyle(Color(red: 1, green: 0.985, blue: 0.94))
                        .rotationEffect(.degrees(-8)).offset(y: 6)
                    Text("ring").font(.system(size: 8, weight: .bold, design: .rounded)).foregroundStyle(Color(red: 1, green: 0.62, blue: 0.80).opacity(0.7))
                        .offset(x: 22, y: -12)
                }
            case 13:
                ZStack {
                    Color(red: 0.03, green: 0.04, blue: 0.07)
                    Capsule().fill(Color(red: 0.35, green: 0.75, blue: 1).opacity(0.55)).frame(height: 2).padding(.horizontal, 6).offset(y: 10)
                    Text("wave").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(red: 0.75, green: 0.92, blue: 1))
                }
            case 14:
                ZStack {
                    Color(red: 0.02, green: 0.03, blue: 0.06)
                    Canvas { ctx, sz in
                        let pts: [CGPoint] = [CGPoint(x: 0.15, y: 0.6), CGPoint(x: 0.32, y: 0.32), CGPoint(x: 0.5, y: 0.58),
                                              CGPoint(x: 0.68, y: 0.28), CGPoint(x: 0.85, y: 0.5)]
                        var path = Path()
                        for (i, p) in pts.enumerated() {
                            let pt = CGPoint(x: p.x * sz.width, y: p.y * sz.height)
                            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                        }
                        ctx.stroke(path, with: .color(Color.white.opacity(0.5)), lineWidth: 0.8)
                        for p in pts {
                            let pt = CGPoint(x: p.x * sz.width, y: p.y * sz.height)
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 1.5, y: pt.y - 1.5, width: 3, height: 3)), with: .color(.white))
                        }
                        let a = pts[2]
                        let c = CGPoint(x: a.x * sz.width, y: a.y * sz.height)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(Color(red: 0.7, green: 0.85, blue: 1)), lineWidth: 1)
                    }
                    Text("star").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(red: 0.7, green: 0.85, blue: 1)).offset(x: 8, y: 4)
                }
            case 15:
                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.05)
                    Circle().strokeBorder(Color(red: 1, green: 0.93, blue: 0.84).opacity(0.8), lineWidth: 1)
                        .frame(width: 62, height: 62)
                    Circle().strokeBorder(Color(red: 1, green: 0.96, blue: 0.9).opacity(0.28), lineWidth: 6)
                        .frame(width: 62, height: 62)
                    Text("sphere").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.96, blue: 0.92))
                }
            case 12:
                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.05)
                    Text("gotta").font(.system(size: 22, weight: .bold)).foregroundStyle(.white.opacity(0.22)).scaleEffect(1.7).blur(radius: 3)
                    Text("have").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                }
            default:
                ZStack {
                    RadialGradient(colors: [.black, .black, Color.accentColor.opacity(0.55)], center: .center, startRadius: 4, endRadius: 60)
                    Text("AURA").font(.system(size: 22, weight: .black)).foregroundStyle(.white)
                }
            }
        }
    }
}

/// A miniature of each Beat Glow style.
struct GlowStylePreview: View {
    let style: Int
    var body: some View {
        ZStack {
            Color.black
            switch style {
            case 0:
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color(red: 1, green: 0.3, blue: 0.4), lineWidth: 1.6)
                    .shadow(color: Color(red: 1, green: 0.3, blue: 0.4), radius: 4).padding(4)
            case 1:
                ZStack {
                    LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.7), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
                    LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.7), .clear], startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.65))
                    LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.7), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.3, y: 0.5))
                    LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.7), .clear], startPoint: .trailing, endPoint: UnitPoint(x: 0.7, y: 0.5))
                }
            case 2:
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        RadialGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.8), .clear],
                                       center: UnitPoint(x: i % 2 == 0 ? 0 : 1, y: i < 2 ? 0 : 1), startRadius: 0, endRadius: 34)
                    }
                }
            case 4:
                // The travelling arc: about half the rim lit, bright at one end, fading out at the other.
                ZStack {
                    let ink = AngularGradient(colors: [Color(red: 0.2, green: 0.55, blue: 1), Color(red: 0.3, green: 0.35, blue: 1), Color(red: 0.2, green: 0.55, blue: 1)],
                                              center: .center)
                    RoundedRectangle(cornerRadius: 6).trim(from: 0.1, to: 0.62).stroke(ink, style: StrokeStyle(lineWidth: 6, lineCap: .round)).blur(radius: 3).opacity(0.7)
                    RoundedRectangle(cornerRadius: 6).trim(from: 0.1, to: 0.62).stroke(ink, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                }
                .padding(4)
            default:
                HStack {
                    LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing).frame(width: 30)
                    Spacer()
                    LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.4).opacity(0.8), .clear], startPoint: .trailing, endPoint: .leading).frame(width: 30)
                }
            }
        }
    }
}
