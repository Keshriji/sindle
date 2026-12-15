import SwiftUI
import AppKit
import Combine

@main
struct SpindleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject var s = SettingsStore.shared   // so the menu bar icon appears/disappears with the setting
    var body: some Scene {
        MenuBarExtra(isInserted: bind(\.showMenuIcon)) {
            Toggle("Dynamic island", isOn: bind(\.islandOn))
            Menu("Island options") {
                Toggle("Floating oval (instead of notch)", isOn: bind(\.floatingIsland))
                Toggle("Open on click (instead of hover)", isOn: bind(\.openOnClick))
                Toggle("Fade out when nothing is playing", isOn: bind(\.hideWhenIdle))
                Toggle("Glass background", isOn: bind(\.glassStyle))
                Toggle("Lock private tabs (Face Unlock)", isOn: bind(\.faceLockOn))
                Toggle("Big island (calendar-sized layout)", isOn: bind(\.bigIsland))
                Toggle("Turntable artwork", isOn: bind(\.turntable))
            }
            Toggle("Pop-ups", isOn: bind(\.toastsOn))
            Toggle("Keep screen awake while playing", isOn: bind(\.screenKeeper))
            Toggle("Volume and brightness bars", isOn: bind(\.edgeSlidersOn))
            Toggle("Desktop widget", isOn: bind(\.widgetOn))
            Toggle("Lyrics on desktop", isOn: bind(\.desktopLyricsOn))
            Toggle("Beat Glow", isOn: bind(\.glowOn))
            Toggle("Lock screen lyrics", isOn: bind(\.lockLyricsOn))
            Divider()
            if Licensing.shared.state == .expired {
                Button("Enter licence code…") { CodeSheetController.show() }
            }
            Button("Settings…") { delegate.openSettings() }
            Divider()
            Button("Quit Spindle") { NSApp.terminate(nil) }
        } label: {
            Image(nsImage: SpindleBrand.menuBarImage()).accessibilityLabel("Spindle")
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
    var glow: GlowPanel?
    var lyricsWidget: DesktopLyricsPanel?
    var lockLyrics: LockLyrics?
    var edges: [EdgePanel] = []
    var bag = Set<AnyCancellable>()
    let player = NowPlaying(), weather = WeatherStore(), lyrics = LyricsStore()
    let system = SystemControls(), status = StatusStore(), tools = Tools(), audio = AudioLevel()
    let keeper = ScreenKeeper()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = IslandPanel(player: player, weather: weather, lyrics: lyrics, status: status, tools: tools, audio: audio)
        panel?.orderFrontRegardless()          // first thing on screen, before any service starts
        edges = [EdgePanel(side: .left, content: VolumeEdge(system: system)),
                 EdgePanel(side: .right, content: BrightnessEdge(system: system))]
        widget = DesktopWidgetPanel(player: player)
        glow = GlowPanel(player: player, audio: audio)
        lyricsWidget = DesktopLyricsPanel(player: player, lyrics: lyrics)
        lockLyrics = LockLyrics(player: player, lyrics: lyrics, audio: audio)
        player.onLikeIssue = { [status] msg in DispatchQueue.main.async { status.show(Toast(icon: "exclamationmark.triangle.fill", text: msg)) } }
        tools.clock.onRing = { [status] in status.show(Toast(icon: "alarm.fill", text: "Alarm")) }
        system.onChange = { [status] icon, level in status.showHUD(icon: icon, level: level) }

        player.$track.sink { [tools, lyrics, audio, keeper] t in
            tools.diary.record(t)
            audio.setMusicPlaying(t?.isPlaying == true)
            keeper.setActive(t != nil && SettingsStore.shared.screenKeeper)
            if let t { lyrics.load(title: t.title, artist: t.artist, duration: t.duration) }
        }.store(in: &bag)
        SettingsStore.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &bag)

        // Without Screen Recording the glow has nothing to listen to and falls back to a steady
        // pulse, which looks like "it does not sync". macOS also only grants it to a process that
        // starts after the switch is flipped, so say the relaunch part out loud.
        audio.$needsPermission.removeDuplicates().sink { [weak self] missing in
            guard missing else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {      // pop-ups are muted for the first 6 s
                self?.status.show(Toast(icon: "exclamationmark.triangle.fill", text: "Allow audio access"))
            }
        }.store(in: &bag)

        applySettings()                        // window visibility only; cheap

        // Everything else starts on the next turn of the run loop: AppleScript, CoreAudio, location
        // and the accessibility check all take time, and none of them may hold up the first frame.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.checkLicence()      // the free days and the saved code come from the Spindle site
            BrowserBridge.shared.start()
            self.player.start(); self.weather.start(); self.system.start(); self.status.start(); self.tools.start()
            self.lockLyrics?.start()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.panel?.reposition(); self?.edges.forEach { $0.reposition() }
        }
        // A Mac that was offline checks again as soon as the app comes back to the front.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.checkLicence()
        }
        // The moment the state changes (trial ends, code accepted) the app locks or unlocks.
        Licensing.shared.$state.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &bag)
    }

    /// Asks the panel, then shows the activation window if the free days are over.
    private func checkLicence() {
        Task { @MainActor in
            await Licensing.shared.sync()
            if Licensing.shared.state == .expired { ActivateController.show() }
            self.applySettings()
        }
    }

    private func set(_ w: NSWindow?, _ on: Bool) {
        guard let w else { return }
        if on { w.orderFrontRegardless() } else { w.orderOut(nil) }
    }
    func applySettings() {
        let s = SettingsStore.shared
        // Free days over and no code: everything stays off except Settings and the menu bar (to enter the code).
        let usable = Licensing.shared.state != .expired
        set(panel, s.islandOn && usable); edges.forEach { set($0, s.edgeSlidersOn && usable) }
        set(widget, s.widgetOn && usable); set(glow, s.glowOn && usable); set(lyricsWidget, s.desktopLyricsOn && usable)
        keeper.setActive(s.screenKeeper && player.track != nil)
        audio.setWanted((s.glowOn || s.eqOn) && usable)      // no system-audio capture when nothing shows it
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { openSettings(); return true }
    func openSettings() { SettingsWindow.show(player: player, preview: { [weak self] in self?.previewLock() }) }
    func previewLock() { lockLyrics?.show(preview: true) }
}
