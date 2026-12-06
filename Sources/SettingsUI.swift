import SwiftUI
import AppKit
import AVFoundation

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

final class SettingsRouter: ObservableObject {
    @Published var pane: Pane = .nowPlaying
}

enum SettingsWindow {
    private static var win: NSWindow?
    static let router = SettingsRouter()

    static func show(player: NowPlaying, lock: LockLyrics, tools: Tools, pane: Pane? = nil) {
        if let pane { router.pane = pane }
        if win == nil {
            let host = NSHostingController(rootView: SettingsView(player: player, lock: lock, tools: tools))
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
            w.setContentSize(NSSize(width: 960, height: 660))
            w.minSize = NSSize(width: 960, height: 660)
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }

    /// While the lock-screen preview is up, keep Settings above it so sliders can be tried live.
    static func setPreviewRaised(_ on: Bool) {
        guard let win else { return }
        win.level = on ? .modalPanel : .normal
        if on {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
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
        case .island: return "notch island shape floating height on top display monitor glass hover click heart like left button dashboard pages weather calendar timer notes tasks popups volume brightness charging focus"
        case .lockScreen: return "lock screen clock rounded classic light serif mono tall weekday glass opacity no card frosted liquid dark size record cover controls darkening title vinyl preview"
        case .desktop: return "desktop widget turntable sleeve aura lyrics card full screen live wallpaper kaleidoscope ink bloom black hole rain vinyl snow koi aurora waveform starfield display"
        case .lyrics: return "lyrics constellation stars big words lens terminal aura mist bloom water wave chrome flythrough tunnel spiral globe zoom waveform collage colour color background white black live timing"
        case .sound: return "equalizer bars volume brightness edge sound"
        case .beatGlow: return "beat glow rim island notch displays monitors edges corners sides light thickness brightness motion colour lock"
        case .keys: return "keys typing key sounds keyboard click"
        case .headphones: return "headphones airpods battery bluetooth popup"
        case .wallpapers: return "wallpaper background paint"
        case .faceUnlock: return "face unlock camera private tabs"
        case .general: return "general updates update version login startup menu bar icon units fahrenheit clock sleep awake permissions camera accessibility location about whats new welcome"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var s = SettingsStore.shared
    @ObservedObject var face = FaceLock.shared
    @ObservedObject var player: NowPlaying
    @ObservedObject var lock: LockLyrics
    let tools: Tools
    @ObservedObject var bridge = BrowserBridge.shared
    @ObservedObject var keys = KeySoundEngine.shared
    @ObservedObject var updater = Updater.shared
    @ObservedObject private var router = SettingsWindow.router
    @State private var query = ""
    @State private var tint = Color.accentColor
    @State private var shown = false

    private var pane: Pane { router.pane }
    private let top: [Pane] = [.nowPlaying]
    private let features: [Pane] = [.island, .lockScreen, .desktop, .lyrics, .sound, .beatGlow, .keys, .headphones]
    private let bottom: [Pane] = [.wallpapers, .faceUnlock, .general]

    var body: some View {
        ZStack {
            VisualEffectView()
            background
            HStack(spacing: 0) {
                sidebar.frame(width: 236)
                detail
            }
        }
        .frame(width: 960, height: 660)
        .onChange(of: lock.isPreviewing) { _, on in SettingsWindow.setPreviewRaised(on) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .tint(tint)
        .scaleEffect(shown ? 1 : 0.97)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { shown = true } }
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
        .animation(.easeInOut(duration: 0.9), value: pane)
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
        case .desktop: return s.liveWallpaperOn ? "Live" : ((s.widgetOn || s.desktopLyricsOn || s.desktopLyricsFull) ? "On" : "Off")
        case .sound: return s.eqOn ? "On" : "Off"
        case .beatGlow: return s.glowOn ? "On" : "Off"
        case .keys: return s.keySoundsOn ? "On" : "Off"
        default: return nil
        }
    }

    private func row(_ p: Pane) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { router.pane = p } } label: {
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
                    .id(pane)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 14)), removal: .opacity))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28).padding(.bottom, 28)
            }
            .animation(.easeOut(duration: 0.24), value: pane)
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

    private func sliderRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ fmt: String = "%.2f",
                           percent: Bool = false, minLabel: String? = nil, maxLabel: String? = nil) -> some View {
        if let minLabel, let maxLabel {
            // Needle-style slider block: title + value on top, track in the middle, end captions underneath.
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.system(size: 13))
                    Spacer()
                    Text(percent ? "\(Int((value.wrappedValue * 100).rounded()))%" : String(format: fmt, value.wrappedValue))
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                }
                Slider(value: value, in: range)
                HStack {
                    Text(minLabel).font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer()
                    Text(maxLabel).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10))
        }
        return AnyView(row(title) {
            HStack(spacing: 10) {
                Slider(value: value, in: range).frame(width: 220)
                Text(percent ? "\(Int((value.wrappedValue * 100).rounded()))%" : String(format: fmt, value.wrappedValue))
                    .font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
            }
        })
    }

    /// Connected-display picker used by Island and Desktop settings.
    private func displayRow(_ title: String, _ subtitle: String? = nil, _ selection: Binding<Int>) -> some View {
        let options = ScreenResolver.options()
        return row(title, subtitle) {
            Picker("", selection: selection) {
                ForEach(options, id: \.choice) { opt in
                    Text(opt.title).tag(opt.choice)
                }
            }
            .labelsHidden()
            .frame(width: 210)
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

    private struct Tile {
        let title: String
        let caption: String
        let preview: AnyView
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
                    CachedCover(url: player.track?.artworkURL)
                        .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.track?.title ?? "Nothing playing").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(player.track.map { "\($0.artist) · \($0.source)" } ?? "Play something in Spotify, Music or a browser")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    HStack(spacing: 18) {
                        if let t = player.track { LikeButton(diary: tools.diary, track: t, player: player) }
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
                quickTile("text.quote", "Desktop Lyrics", "Card or full screen", $s.desktopLyricsOn)
                quickTile("photo.on.rectangle", "Live Wallpaper", "Behind your icons", $s.liveWallpaperOn)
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
            card("Shape") {
                tiles([
                    Tile(title: "Classic", caption: "Round the notch, from the top edge", preview: AnyView(IslandShapePreview(floating: false))),
                    Tile(title: "Floating", caption: "An oval under the top edge", preview: AnyView(IslandShapePreview(floating: true)))
                ], asInt($s.floatingIsland), width: 200)
                if s.floatingIsland {
                    divider
                    sliderRow("Height", $s.floatingHeight, 0...60, " %.0f pt",
                              minLabel: "Flush with menu bar", maxLabel: "Lower on the screen")
                }
                divider
                displayRow("Display", "Which screen shows the island", $s.islandDisplay)
                divider
                toggleRow("On Top", "Keep the island above full-screen apps and windows", $s.islandOnTop)
            }
            card("Player buttons", footer: "The compact island's right side is play/pause, next and previous. Pick what sits on the left beside the cover.") {
                chipsRow("Left button", ["Heart", "Expand", "Mirror", "None"], $s.leftButton)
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
            card("Look") {
                chipsRow("Background", ["Black", "Glass"], asInt($s.glassStyle))
                if s.glassStyle {
                    divider
                    chipsRow("Frost", ["Light", "Medium", "Heavy", "Solid"], $s.glassMaterial)
                    divider
                    sliderRow("Darkness", $s.glassTint, 0...0.8)
                }
                divider
                chipsRow("Cover", ["Big cover", "Record"], asInt($s.turntable))
                divider
                sliderRow("Size", $s.islandScale, 0.8...1.3, percent: true)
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
        }
    }

    // MARK: Lock Screen

    private var lockBackgroundTiles: [Tile] {
        [
            Tile(title: "System", caption: "Your desktop wallpaper", preview: AnyView(LockBackgroundPreview(mode: 0))),
            Tile(title: "Album Blur", caption: "The cover, softly blurred", preview: AnyView(LockBackgroundPreview(mode: 1))),
            Tile(title: "Sharp Cover", caption: "The cover edge to edge", preview: AnyView(LockBackgroundPreview(mode: 2))),
            Tile(title: "Aura", caption: "Colours from the cover", preview: AnyView(LockBackgroundPreview(mode: 3))),
            Tile(title: "Black", caption: "Pure black behind the player", preview: AnyView(LockBackgroundPreview(mode: 4)))
        ]
    }

    private var lockScreenPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Lock screen", footer: "Click the record to lift the cover, click the cover for lyrics, click the card to go back. Play a song first.") {
                toggleRow("Show on the lock screen", "Record, cover and lyrics when the Mac locks", $s.lockLyricsOn)
                divider
                chipsRow("Starts with", ["Record", "Cover", "Lyrics"], $s.lockStage)
                divider
                toggleRow("Preview Lock Screen", "Keeps Settings on top so you can adjust live · Esc to stop",
                          Binding(get: { lock.isPreviewing }, set: { _ in lock.togglePreview() }))
                if lock.isPreviewing {
                    divider
                    HStack {
                        Text("Press Esc anywhere to close the preview").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop Preview") { lock.togglePreview() }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }

            card("Clock", footer: "Drawn above the lock screen art, under your player.") {
                toggleRow("Show clock", nil, $s.lockClockOn)
                divider
                tiles(LockClockFace.allCases.map { face in
                    Tile(title: face.title, caption: face == .weekday ? "Day above the time" : "Lock screen face",
                         preview: AnyView(ClockFaceTilePreview(style: face.rawValue)))
                }, $s.lockClockStyle, width: 104)
                divider
                toggleRow("Glass", "See-through figures with lit edges", $s.lockClockGlass)
                divider
                sliderRow("Size", $s.lockClockSize, 0.6...1.6, percent: true, minLabel: "Smaller", maxLabel: "Larger")
                divider
                toggleRow("Show date", nil, $s.lockClockDate)
                divider
                toggleRow("24-hour time", nil, $s.lockClock24h)
                divider
                toggleRow("Show seconds", nil, $s.lockClockSeconds)
                divider
                toggleRow("Also on macOS's own lock clock", "Covers the built-in time when the screen is locked", $s.lockClockOnLock)
            }

            card("Player") {
                chipsRow("Card", ["Liquid", "Frosted", "Dark"], $s.lockGlass)
                divider
                sliderRow("Opacity", $s.lockCardOpacity, 0...1, percent: true, minLabel: "No Card", maxLabel: "Full Card")
                divider
                sliderRow("Size", $s.lockPlayerScale, 0.7...1.4, percent: true, minLabel: "Smaller", maxLabel: "Larger")
                divider
                toggleRow("Record", "Show the turning vinyl on the record stage", $s.lockRecordOn)
                if s.lockRecordOn {
                    divider
                    sliderRow("Record size", $s.lockRecordSize, 100...240, "%.0f pt")
                }
                divider
                toggleRow("Play, pause and skip in the card", nil, $s.lockControlsOn)
                divider
                toggleRow("Song title and artist", nil, $s.lockTitleOn)
                divider
                toggleRow("Shrink and fade covers when paused", "Shows at a glance when playback is paused", $s.lockPauseFade)
            }

            card("Album background", footer: "On the Record stage, Album Blur steps back to System so the record stands out.") {
                tiles(lockBackgroundTiles, $s.lockBackground, width: 112)
                if s.lockBackground == 1 || s.lockBackground == 3 {
                    divider
                    sliderRow("Blur", $s.lockBgBlur, 0...1)
                }
                if s.lockBackground != 0 && s.lockBackground != 4 {
                    divider
                    sliderRow("Saturation", $s.lockBgSaturation, 0...2)
                    divider
                    toggleRow("Breathe with the beat", "Gently swells and dims with the music", $s.lockBgBeat)
                    divider
                    sliderRow("Screen darkening", $s.lockDim, 0...1, percent: true)
                }
            }

            card("Behavior") {
                toggleRow("Keep the display on while locked", "So the lock screen lyrics do not go to sleep", $s.lockKeepAwake)
                divider
                toggleRow("Click when the Mac locks and unlocks", nil, $s.lockSoundsOn)
                divider
                toggleRow("Show the next lyric line", nil, $s.lockNextLineOn)
                divider
                buttonRow("Reset Lock Screen") { s.resetLock() }
            }
        }
    }

    // MARK: Desktop

    private var liveWallpaperTiles: [Tile] {
        LiveWallpaperKind.allCases.map { kind in
            Tile(title: kind.title, caption: kind.caption, preview: AnyView(LiveWallpaperPreview(style: kind.rawValue)))
        }
    }

    private var desktopPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Album widget", footer: "Left-click to play/pause · right-click to switch style, lock screen preview or settings · drag to move.") {
                toggleRow("Show the desktop widget", nil, $s.widgetOn)
                divider
                tiles([
                    Tile(title: "Turntable", caption: "A record turning on a deck", preview: AnyView(WidgetStylePreview(style: 0))),
                    Tile(title: "Record sleeve", caption: "The record slides out of its sleeve", preview: AnyView(WidgetStylePreview(style: 1))),
                    Tile(title: "Aura", caption: "The cover as soft light", preview: AnyView(WidgetStylePreview(style: 2)))
                ], $s.widgetStyle, width: 140)
                divider
                sliderRow("Size", $s.widgetScale, 0.6...1.6, percent: true, minLabel: "Smaller", maxLabel: "Larger")
                divider
                toggleRow("Song title and artist", "Caption under the widget", $s.widgetShowTitle)
                divider
                displayRow("Display", "Screen where Reset Position places the widget", $s.desktopDisplay)
                divider
                buttonRow("Reset position") { s.resetWidgetPosition() }
            }

            card("Live Wallpaper", footer: "Animated scenes between your wallpaper and desktop icons, across every Space. Nothing is recorded.") {
                toggleRow("Live wallpaper", nil, $s.liveWallpaperOn)
                divider
                tiles(liveWallpaperTiles, $s.liveWallpaperStyle, width: 118)
                divider
                sliderRow("Reaction", $s.liveReaction, 0...1, percent: true, minLabel: "Calm", maxLabel: "Punchy")
                divider
                sliderRow("Speed", $s.liveSpeed, 0.2...2.5, "%.2f×")
            }

            card("Desktop Lyrics") {
                toggleRow("Lyrics on the desktop", "A draggable card, or a full-screen stage behind your windows", $s.desktopLyricsOn)
                if s.desktopLyricsOn {
                    divider
                    chipsRow("Layout", ["Card", "Full Screen"], asInt($s.desktopLyricsFull))
                }
            }
        }
    }

    // MARK: Lyrics

    private var lyricStyleTiles: [Tile] {
        [
            Tile(title: "Constellation", caption: "Words join into a network", preview: AnyView(LyricStylePreview(style: 0))),
            Tile(title: "Big Words", caption: "One huge word at a time", preview: AnyView(LyricStylePreview(style: 1))),
            Tile(title: "Focus", caption: "The current line sharp beside the cover", preview: AnyView(LyricStylePreview(style: 2))),
            Tile(title: "Terminal", caption: "Typed out in green", preview: AnyView(LyricStylePreview(style: 3))),
            Tile(title: "Aura", caption: "Words ringed in cover colour", preview: AnyView(LyricStylePreview(style: 4))),
            Tile(title: "Mist", caption: "Sharp cover, drifting fog", preview: AnyView(LyricStylePreview(style: 5)))
        ] + WordEffect.allCases.map { effect in
            Tile(title: effect.title, caption: effect.caption,
                 preview: AnyView(LyricStylePreview(style: effect.lyricStyle)))
        } + [
            Tile(title: "Bloom", caption: "Words over the living artwork", preview: AnyView(LyricStylePreview(style: SettingsStore.ExtraLyricStyle.bloom.rawValue))),
            Tile(title: "Water", caption: "Words rippling across water", preview: AnyView(LyricStylePreview(style: SettingsStore.ExtraLyricStyle.water.rawValue))),
            Tile(title: "Wave", caption: "Current line bigger on the wave", preview: AnyView(LyricStylePreview(style: SettingsStore.ExtraLyricStyle.wave.rawValue))),
            Tile(title: "Lens", caption: "Three words, glass-streak changes", preview: AnyView(LyricStylePreview(style: SettingsStore.ExtraLyricStyle.lens.rawValue)))
        ]
    }

    private var lyricBackgroundTiles: [Tile] {
        [
            Tile(title: "Black", caption: "Words on pure black", preview: AnyView(LyricBackgroundPreview(mode: 0))),
            Tile(title: "Cover", caption: "Each style's own art stage", preview: AnyView(LyricBackgroundPreview(mode: 1))),
            Tile(title: "White", caption: "Light stage, dark words", preview: AnyView(LyricBackgroundPreview(mode: 2))),
            Tile(title: "Aura", caption: "Album colours behind words", preview: AnyView(LyricBackgroundPreview(mode: 3))),
            Tile(title: "Live", caption: "Your live wallpaper scene", preview: AnyView(LiveWallpaperPreview(style: s.liveWallpaperStyle)))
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

    private var cardOnFullStage: Binding<Bool> {
        Binding(
            get: { s.lockCardOnFull || !s.lockHideCardOnFull },
            set: { on in s.lockCardOnFull = on; s.lockHideCardOnFull = !on }
        )
    }

    private var lyricsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Style", footer: styleNote(s.lyricStyle)) {
                tiles(lyricStyleTiles, $s.lyricStyle)
            }

            styleControls(s.lyricStyle)

            if s.isFullScreenLyricStyle {
                card("Player on full-screen styles") {
                    toggleRow("Show the player card", "Off lets only the artwork and the words fill the lock screen", cardOnFullStage)
                }
            }

            card("Background") {
                tiles(lyricBackgroundTiles, $s.lyricBackground, width: 112)
                if s.lyricBackground == 4 {
                    divider
                    tiles(liveWallpaperTiles, $s.liveWallpaperStyle, width: 118)
                }
            }

            card("Colour", footer: "White, the album's colour, one of your own, or a different colour for every word.") {
                swatchRow
                if s.lyricColorMode == 2 {
                    divider
                    colourPicker("Custom colour", $s.lyricR, $s.lyricG, $s.lyricB)
                }
            }

            card("Where & timing", footer: "Synced word and line timings come from LRCLIB when available.") {
                toggleRow("Open when locked", nil, $s.lockLyricsOn)
                divider
                toggleRow("On the desktop", nil, $s.desktopLyricsOn)
                divider
                toggleRow("Keep the screen on while lyrics play", nil, $s.screenKeeper)
                divider
                sliderRow("Seconds early", $s.lyricOffset, -2...2)
                divider
                sliderRow("Scatter (desktop card)", $s.lyricScatter, 0...1)
            }
        }
    }

    /// Only the sliders that belong to the style you picked, like Needle's per-style settings.
    @ViewBuilder
    private func styleControls(_ style: Int) -> some View {
        if WordEffect.fromLyricStyle(style) != nil {
            card("Word backdrop", footer: "The cover drifts in slow motion with a smear behind it, and wide ripples widen across it behind the shader words.") {
                sliderRow("Blur", $s.backdropBlur, 0...1)
                divider
                sliderRow("Motion blur", $s.backdropMotion, 0...1)
                divider
                sliderRow("Ripple", $s.backdropRipple, 0...1)
            }
        } else {
            switch style {
            case 5:
                card("Mist controls", footer: "Fog: 0 is none, 1 is a lot. Camera: 0 is still, 2 is strong. Font weight: 0.56 is heavy, 0.62 is black.") {
                    sliderRow("Fog", $s.mistFog, 0...1)
                    divider
                    sliderRow("Camera", $s.mistCamera, 0...2)
                    divider
                    sliderRow("Font weight", $s.mistWeight, 0.4...0.62)
                    divider
                    toggleRow("Show the player card over Mist", "Off hides it, so only the cover and the words show", $s.lockCardOnMist)
                }
            case 2:
                card("Focus controls") {
                    sliderRow("Blur around the current line", $s.lensBend, 0...1)
                }
            case SettingsStore.ExtraLyricStyle.lens.rawValue:
                card("Lens controls", footer: "Fog: 0 shows the cover through the lens, 1 is thick. Font weight: 0.56 is heavy, 0.62 is black. Text shake: how hard each new word wobbles as it lands (1 is the reference, 0 is off).") {
                    sliderRow("Fog", $s.lensFog, 0...1)
                    divider
                    sliderRow("Font weight", $s.lensWeight, 0.4...0.62)
                    divider
                    sliderRow("Text shake", $s.lensShake, 0...3)
                    divider
                    toggleRow("Show the player card over Lens", "Off hides it, so only the cover and the words show", $s.lockCardOnLens)
                }
            case SettingsStore.ExtraLyricStyle.water.rawValue:
                card("Water controls") {
                    sliderRow("Ripple", $s.waterRipple, 0...1)
                    divider
                    sliderRow("Flow", $s.waterFlow, 0...2)
                }
            case SettingsStore.ExtraLyricStyle.wave.rawValue:
                card("Wave controls", footer: "The current line grows bigger as it rides the wave.") {
                    sliderRow("Wave amount", $s.waveAmount, 0...1)
                }
            case 0, 1, 4:
                card("Stage details") {
                    toggleRow("Constellation behind the words", nil, $s.constellationBehind)
                    divider
                    toggleRow("Twinkling stars", nil, $s.starsOn)
                }
            default:
                EmptyView()
            }
        }
    }

    private func styleNote(_ style: Int) -> String {
        if let effect = WordEffect.fromLyricStyle(style) {
            return "\(effect.title): \(effect.caption). Fills the lock screen over a drifting, rippling album backdrop."
        }
        switch style {
        case 0:  return "Constellation: every word of the song becomes a point; thin lines join them into a growing network, with a ring on the word being sung. Fills the lock screen."
        case 5:  return "Mist: the cover fills the screen under a drifting fog that wipes across when the music builds. Words fly in from far away while the camera follows the word in front. Fills the lock screen."
        case 1:  return "Big Words: the word being sung is huge, the one before it small above, the next one small and italic below, with a little picture beside words like \"lights\" or \"down\". Fills the lock screen."
        case 2:  return "Focus: the current line is sharp and the lines around it blur away, sitting beside the large album cover."
        case 3:  return "Terminal: the line is typed out in green with a blinking cursor, beside the cover."
        case SettingsStore.ExtraLyricStyle.bloom.rawValue:
            return "Bloom: each word approaches out of a warm, foggy room over a breathing crop of the album artwork."
        case SettingsStore.ExtraLyricStyle.water.rawValue:
            return "Water: the lyrics shimmer across a rippling reflection of the cover."
        case SettingsStore.ExtraLyricStyle.wave.rawValue:
            return "Wave: lines ride a slow horizontal wave, with the current line larger and brighter."
        case SettingsStore.ExtraLyricStyle.lens.rawValue:
            return "Lens: the cover sits dim behind a soft round lens of fog. Three words at a time; each change smears into a glass streak and the last word of a line cracks and shatters. Fills the lock screen."
        default: return "Aura: one huge word at a time on a turning 3D drum, over a dark heart ringed with the cover's colours."
        }
    }

    // MARK: Sound

    private var soundPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card("Equalizer", footer: "Moves with the real sound once macOS lets Spindle hear system audio. Until then the bars play a gentle demo pattern.") {
                toggleRow("Show the equalizer in the island", nil, $s.eqOn)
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
            Tile(title: "Sides", caption: "Left and right only", preview: AnyView(GlowStylePreview(style: 3)))
        ]
    }

    private var beatGlowPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            card(footer: "Light on your screen, flicking to the beat.") {
                toggleRow("Beat Glow", nil, $s.glowOn)
                divider
                toggleRow("Only while music is playing", nil, $s.glowOnlyWhilePlaying)
                divider
                toggleRow("All displays", "Off lights only the main display; on lights every connected monitor", $s.glowAllDisplays)
                if s.glowStyle == 0 {
                    divider
                    toggleRow("Halo around the island", "A thin line of light hugging the island or notch", $s.glowAroundIsland)
                }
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
            card("Headphones", footer: "Battery for each earbud and the case shows in the island's Headphones page.") {
                toggleRow("Pop-up when they connect", nil, $s.toastHeadphones)
                divider
                toggleRow("Headphones page in the dashboard", nil, Binding(get: { s.railOn("status") }, set: { s.setRail("status", $0) }))
            }
        }
    }

    // MARK: Wallpapers

    private var wallpapersPane: some View {
        card("Desktop wallpaper", footer: "Tap one to set it on every screen.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                ForEach(Walls.all) { w in
                    Button { Walls.apply(w) } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: Walls.thumb(w)).resizable().scaledToFill()
                                .frame(width: 104, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(w.name).font(.system(size: 11))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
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
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.1.0"
        return VStack(alignment: .leading, spacing: 0) {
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
            card("Updates", footer: updater.lastChecked.map { "Last checked \($0.formatted(date: .omitted, time: .shortened))" } ?? "Checks GitHub Releases in the background.") {
                toggleRow("Check for updates automatically", "On launch and every six hours", $s.autoUpdateCheck)
                divider
                row("Status", updater.status.isEmpty ? nil : updater.status) {
                    Button(updater.checking ? "Checking…" : "Check for Updates…") { UpdaterController.show() }
                        .disabled(updater.checking)
                }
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
                permRow("Automation", "Spotify, Music, Safari and Chrome", nil, "Privacy_Automation")
                divider
                permRow("Location", "Weather. Without it your approximate city is used", nil, "Privacy_LocationServices")
                divider
                permRow("Full Disk Access", "Focus mode pop-up", nil, "Privacy_AllFiles")
            }
            card("About", footer: "Spindle is an independent app and isn't affiliated with Spotify, Apple or Google. Weather: MET Norway. Lyrics: LRCLIB.") {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Spindle").font(.system(size: 16, weight: .bold))
                        Text("Version \(appVersion)")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                divider
                buttonRow("What's New") { WhatsNewController.show() }
                divider
                buttonRow("Show Welcome Tour Again") {
                    UserDefaults.standard.removeObject(forKey: "spindle.welcomeSeen")
                    WelcomeController.show()
                }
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
                    LinearGradient(colors: [Color(white: 0.12), Color(white: 0.72), Color(white: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text("CHROME").font(.system(size: 15, weight: .black, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [.white, .gray, .white], startPoint: .top, endPoint: .bottom))
                        .shadow(color: .white.opacity(0.7), radius: 5)
                }
            case 7:
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Text("PAST").font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(.cyan.opacity(0.16 + Double(i) * 0.08))
                            .blur(radius: CGFloat(3 - i)).offset(x: CGFloat(i - 1) * 11)
                    }
                    Text("FLY").font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                }
            case 8:
                ZStack {
                    ForEach(0..<5, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 30).stroke(Color.cyan.opacity(0.18 + Double(i) * 0.08), lineWidth: 2)
                            .frame(width: CGFloat(25 + i * 25), height: CGFloat(25 + i * 16))
                    }
                    Text("IN").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                }
            case 9:
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        Circle().stroke(Color.pink.opacity(0.26), lineWidth: 3)
                            .frame(width: CGFloat(25 + i * 20), height: CGFloat(25 + i * 20))
                            .rotation3DEffect(.degrees(Double(i * 28)), axis: (x: 1, y: 0.3, z: 0))
                    }
                    Text("TURN").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                }
            case 10:
                ZStack {
                    Circle().fill(RadialGradient(colors: [.blue.opacity(0.9), .black], center: .topLeading, startRadius: 2, endRadius: 48))
                        .frame(width: 52, height: 52)
                    Circle().stroke(.white.opacity(0.55), lineWidth: 1).frame(width: 50, height: 50)
                    Ellipse().stroke(.white.opacity(0.3), lineWidth: 1).frame(width: 48, height: 20)
                    Text("EARTH").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                }
            case 11:
                ZStack {
                    Text("ZOOM").font(.system(size: 22, weight: .black)).foregroundStyle(.white.opacity(0.16)).blur(radius: 3).offset(x: -17, y: 5)
                    Text("ZOOM").font(.system(size: 17, weight: .black)).foregroundStyle(.white)
                }
            case 12:
                ZStack {
                    Canvas { ctx, size in
                        var p = Path()
                        for x in 0...80 {
                            let px = CGFloat(x) / 80 * size.width
                            let py = size.height / 2 + sin(CGFloat(x) * 0.22) * 12
                            if x == 0 { p.move(to: CGPoint(x: px, y: py)) } else { p.addLine(to: CGPoint(x: px, y: py)) }
                        }
                        ctx.stroke(p, with: .color(.cyan.opacity(0.7)), lineWidth: 2)
                    }
                    Text("WAVE").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                }
            case 13:
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.75, green: 0.62, blue: 0.37))
                        .frame(width: 74, height: 40).rotationEffect(.degrees(-5)).shadow(radius: 5)
                    Text("PAPER").font(.system(size: 12, weight: .black, design: .serif)).foregroundStyle(Color.black.opacity(0.8))
                }
            case SettingsStore.ExtraLyricStyle.bloom.rawValue:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.55, green: 0.2, blue: 0.4), Color(white: 0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(Color.orange.opacity(0.35)).blur(radius: 12).offset(x: 22, y: -10)
                    Text("BLOOM").font(.system(size: 16, weight: .heavy, design: .serif)).foregroundStyle(.white)
                        .shadow(color: .pink.opacity(0.6), radius: 6)
                }
            case SettingsStore.ExtraLyricStyle.water.rawValue:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.08, green: 0.28, blue: 0.45), Color(white: 0.06)],
                                   startPoint: .top, endPoint: .bottom)
                    ForEach(0..<3, id: \.self) { i in
                        Ellipse().stroke(Color.cyan.opacity(0.45 - Double(i) * 0.1), lineWidth: 1)
                            .frame(width: CGFloat(40 + i * 22), height: CGFloat(10 + i * 5)).offset(y: 14)
                    }
                    Text("WATER").font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                        .offset(y: -6)
                }
            case SettingsStore.ExtraLyricStyle.wave.rawValue:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.32, green: 0.12, blue: 0.4), .black], startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 2) {
                        Text("before").font(.system(size: 7, weight: .medium)).foregroundStyle(.white.opacity(0.35)).offset(x: -8)
                        Text("RIDE THE WAVE").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                        Text("after").font(.system(size: 7, weight: .medium)).foregroundStyle(.white.opacity(0.35)).offset(x: 10)
                    }
                }
            case SettingsStore.ExtraLyricStyle.lens.rawValue:
                ZStack {
                    Color(white: 0.06)
                    Circle().fill(Color(red: 0.62, green: 0.72, blue: 0.2).opacity(0.75)).frame(width: 64, height: 64).blur(radius: 9).offset(y: -4)
                    VStack(spacing: 2) {
                        Text("the").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.9))
                        Text("lens").font(.system(size: 22, weight: .heavy)).foregroundStyle(.white)
                        Text("glass").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.9))
                    }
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

/// Miniature of a lock-screen album background choice.
struct LockBackgroundPreview: View {
    let mode: Int
    var body: some View {
        ZStack {
            switch mode {
            case 0:
                LinearGradient(colors: [Color(red: 0.18, green: 0.28, blue: 0.42), Color(red: 0.05, green: 0.08, blue: 0.16)],
                               startPoint: .top, endPoint: .bottom)
                Circle().fill(Color.white.opacity(0.14)).blur(radius: 10).offset(x: -20, y: -12)
            case 1:
                art.blur(radius: 6).scaleEffect(1.2)
            case 2:
                art
            case 3:
                Color.black
                RadialGradient(colors: [Color(red: 0.85, green: 0.3, blue: 0.45).opacity(0.85), .clear],
                               center: .init(x: 0.25, y: 0.3), startRadius: 2, endRadius: 48)
                RadialGradient(colors: [Color(red: 0.2, green: 0.45, blue: 0.95).opacity(0.8), .clear],
                               center: .init(x: 0.8, y: 0.7), startRadius: 2, endRadius: 50)
            default:
                Color.black
            }
            RoundedRectangle(cornerRadius: 5).fill(.ultraThinMaterial).frame(width: 52, height: 18)
                .overlay(HStack(spacing: 3) {
                    Circle().fill(.white.opacity(0.8)).frame(width: 7, height: 7)
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.6)).frame(width: 28, height: 4)
                })
        }
    }

    private var art: some View {
        LinearGradient(colors: [Color(red: 0.82, green: 0.28, blue: 0.42), Color(red: 0.16, green: 0.22, blue: 0.55)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Miniature of a lyrics background choice (Black, Cover, White, Aura).
struct LyricBackgroundPreview: View {
    let mode: Int
    var body: some View {
        ZStack {
            switch mode {
            case 0: Color.black
            case 2: Color(white: 0.92)
            case 3:
                LockBackgroundPreview(mode: 3)
            default:
                LockBackgroundPreview(mode: 1)
            }
            if mode != 1 && mode != 3 {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.3)).frame(width: 36, height: 3)
                    RoundedRectangle(cornerRadius: 2).fill(ink).frame(width: 56, height: 5)
                    RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.3)).frame(width: 42, height: 3)
                }
            }
        }
    }

    private var ink: Color { mode == 2 ? .black : .white }
}

/// Miniature of each desktop album widget (Turntable, Record sleeve, Aura).
struct WidgetStylePreview: View {
    let style: Int
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.06)], startPoint: .top, endPoint: .bottom)
            switch style {
            case 1:
                HStack(spacing: -12) {
                    RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [.pink, .indigo], startPoint: .top, endPoint: .bottom))
                        .frame(width: 38, height: 38).shadow(radius: 4)
                    record.frame(width: 34, height: 34).offset(x: 6)
                }
            case 2:
                RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [.pink, .indigo], startPoint: .top, endPoint: .bottom))
                    .frame(width: 34, height: 34)
                    .shadow(color: .pink.opacity(0.8), radius: 14)
                    .shadow(color: .blue.opacity(0.5), radius: 22)
            default:
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.22)).frame(width: 52, height: 46)
                    record.frame(width: 36, height: 36).offset(x: -4)
                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.7)).frame(width: 2, height: 22)
                        .rotationEffect(.degrees(-28)).offset(x: 16, y: -4)
                }
            }
        }
    }

    private var record: some View {
        ZStack {
            Circle().fill(Color.black)
            Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8).padding(5)
            Circle().fill(Color.orange).frame(width: 11, height: 11)
            Circle().fill(Color.black).frame(width: 2, height: 2)
        }
    }
}
