import SwiftUI
import AppKit
import Combine

@main
struct SpindleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject var s = SettingsStore.shared   // so the menu bar icon appears/disappears with the setting

    var body: some Scene {
        MenuBarExtra("Spindle", systemImage: "opticaldisc", isInserted: bind(\.showMenuIcon)) {
            Button(delegate.player.track?.isPlaying == true ? "Pause" : "Play") { delegate.player.send("playpause") }
            Button("Next Track") { delegate.player.send("next track") }
            Divider()
            Toggle("Dynamic island", isOn: bind(\.islandOn))
            Menu("Island options") {
                Toggle("Floating oval (instead of notch)", isOn: bind(\.floatingIsland))
                Toggle("Open on click (instead of hover)", isOn: bind(\.openOnClick))
                Toggle("Fade out when nothing is playing", isOn: bind(\.hideWhenIdle))
                Toggle("Glass background", isOn: bind(\.glassStyle))
                Toggle("Big island (calendar-sized layout)", isOn: bind(\.bigIsland))
                Toggle("Turntable artwork", isOn: bind(\.turntable))
            }
            Menu("Lock screen") {
                Toggle("Show on the lock screen", isOn: bind(\.lockLyricsOn))
                Toggle("Keep the display on while locked", isOn: bind(\.lockKeepAwake))
                Button("Preview Lock Screen…") { delegate.toggleLockPreview() }
            }
            Menu("Desktop") {
                Toggle("Album widget", isOn: bind(\.widgetOn))
                Toggle("Lyrics card", isOn: bind(\.desktopLyricsOn))
                Toggle("Full-screen lyrics behind windows", isOn: bind(\.desktopLyricsFull))
                Toggle("Live wallpaper", isOn: bind(\.liveWallpaperOn))
            }
            Toggle("Beat Glow", isOn: bind(\.glowOn))
            Toggle("Volume and brightness bars", isOn: bind(\.edgeSlidersOn))
            Toggle("Pop-ups", isOn: bind(\.toastsOn))
            Toggle("Keep screen awake while playing", isOn: bind(\.screenKeeper))
            Toggle("Lock private tabs (Face Unlock)", isOn: bind(\.faceLockOn))
            Divider()
            Button("Settings…") { delegate.openSettings() }.keyboardShortcut(",")
            Button("Check for Updates…") { UpdaterController.show() }
            Button("What's New") { WhatsNewController.show() }
            Divider()
            Button("Quit Spindle") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
    }

    /// A menu Toggle's binding is written back to the store while the menu is being rebuilt. Because
    /// this App observes the store, that write invalidated the app, rebuilt the menu, and wrote again:
    /// an endless loop that pegged a CPU core. Writing only real changes breaks the cycle.
    private func bind<T: Equatable>(_ kp: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T> {
        Binding(get: { SettingsStore.shared[keyPath: kp] },
                set: { new in
                    guard SettingsStore.shared[keyPath: kp] != new else { return }
                    SettingsStore.shared[keyPath: kp] = new
                })
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: IslandPanel?
    var widget: DesktopWidgetPanel?
    var glows: [GlowPanel] = []
    var livePanels: [LiveWallpaperPanel] = []
    var desktopStages: [DesktopStagePanel] = []
    var lyricsWidget: DesktopLyricsPanel?
    var edges: [EdgePanel] = []
    var lockLyrics: LockLyrics?
    var bag = Set<AnyCancellable>()
    let player = NowPlaying(), weather = WeatherStore(), lyrics = LyricsStore()
    let system = SystemControls(), status = StatusStore(), tools = Tools(), audio = AudioLevel()
    let keeper = ScreenKeeper()
    private var updateTimer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = IslandPanel(player: player, weather: weather, lyrics: lyrics, status: status, tools: tools, audio: audio)
        panel?.orderFrontRegardless()          // first thing on screen, before any service starts
        edges = [EdgePanel(side: .left, content: VolumeEdge(system: system)),
                 EdgePanel(side: .right, content: BrightnessEdge(system: system))]
        widget = DesktopWidgetPanel(player: player)
        lyricsWidget = DesktopLyricsPanel(player: player, lyrics: lyrics, audio: audio)
        let lock = LockLyrics(player: player, lyrics: lyrics, audio: audio)
        lockLyrics = lock
        tools.clock.onRing = { [status] in status.show(Toast(icon: "alarm.fill", text: "Alarm")) }
        system.onChange = { [status] icon, level in status.showHUD(icon: icon, level: level) }

        player.$track.sink { [tools, lyrics, audio, keeper] t in
            tools.diary.record(t)
            audio.setMusicPlaying(t?.isPlaying == true)
            keeper.setActive(t?.isPlaying == true && SettingsStore.shared.screenKeeper)
            if let t { lyrics.load(title: t.title, artist: t.artist, duration: t.duration) }
        }.store(in: &bag)
        SettingsStore.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &bag)

        audio.$needsPermission.removeDuplicates().sink { [weak self] missing in
            guard missing else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {      // pop-ups are muted for the first 6 s
                self?.status.show(Toast(icon: "exclamationmark.triangle.fill", text: "Allow audio access"))
            }
        }.store(in: &bag)

        applySettings()

        // Everything else starts on the next turn of the run loop: AppleScript, CoreAudio, location
        // and the accessibility check all take time, and none of them may hold up the first frame.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            BrowserBridge.shared.start()
            self.player.start(); self.weather.start(); self.system.start(); self.status.start(); self.tools.start()
            self.lockLyrics?.start()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if !UserDefaults.standard.bool(forKey: "spindle.welcomeSeen") {
                WelcomeController.show()
            } else {
                WhatsNewController.showIfNew()
            }
        }

        // Check for updates half a minute after launch and then every six hours.
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            if SettingsStore.shared.autoUpdateCheck { Updater.shared.check(quiet: true) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if SettingsStore.shared.autoUpdateCheck { Updater.shared.check(quiet: true) }
        }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.panel?.reposition()
            self.edges.forEach { $0.reposition() }
            self.syncScreenPanels()
        }
    }

    private func set(_ w: NSWindow?, _ on: Bool) {
        guard let w else { return }
        if on {
            if !w.isVisible { w.orderFrontRegardless() }
        } else if w.isVisible {
            w.orderOut(nil)
        }
    }

    /// Keeps one click-through panel per connected display for Beat Glow, Live Wallpaper and Full-Screen Desktop Lyrics.
    private func syncScreenPanels() {
        let s = SettingsStore.shared
        let screens = NSScreen.screens
        let main = NSScreen.main ?? screens.first

        let glowScreens = s.glowAllDisplays ? screens : screens.filter { $0 == main }
        sync(&glows, wanted: s.glowOn, screens: glowScreens) { GlowPanel(screen: $0, player: player, audio: audio) }
        sync(&livePanels, wanted: s.liveWallpaperOn, screens: screens) { LiveWallpaperPanel(screen: $0, player: player, audio: audio) }
        sync(&desktopStages, wanted: s.desktopLyricsFull, screens: screens) {
            DesktopStagePanel(screen: $0, player: player, lyrics: lyrics, audio: audio)
        }
    }

    private func sync<P: NSPanel & ScreenMatchingPanel>(_ list: inout [P], wanted: Bool, screens: [NSScreen],
                                                        make: (NSScreen) -> P) {
        list.removeAll { p in
            let keep = wanted && screens.contains(where: { p.match($0) })
            if !keep { p.orderOut(nil) }
            return !keep
        }
        guard wanted else { return }
        for scr in screens where !list.contains(where: { $0.match(scr) }) {
            let p = make(scr)
            list.append(p)
            p.orderFrontRegardless()
        }
    }

    func applySettings() {
        let s = SettingsStore.shared
        set(panel, s.islandOn)
        edges.forEach { set($0, s.edgeSlidersOn) }
        set(widget, s.widgetOn)
        set(lyricsWidget, s.desktopLyricsOn && !s.desktopLyricsFull)
        if !s.lockLyricsOn { lockLyrics?.hide() }
        syncScreenPanels()
        keeper.setActive(s.screenKeeper && player.track?.isPlaying == true)
        // System-audio capture runs only while something on screen actually uses it.
        audio.setWanted(s.glowOn || s.eqOn || s.liveWallpaperOn || s.desktopLyricsFull || s.lockLyricsOn)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func openSettings(pane: Pane? = nil) {
        guard let lockLyrics else { return }
        SettingsWindow.show(player: player, lock: lockLyrics, tools: tools, pane: pane)
    }

    func toggleLockPreview() { lockLyrics?.togglePreview() }

    func applicationWillTerminate(_ n: Notification) {
        updateTimer?.invalidate()
        lockLyrics?.hide()
        keeper.setActive(false)
        audio.stop()
    }
}
