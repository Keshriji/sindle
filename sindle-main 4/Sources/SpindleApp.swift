import SwiftUI
import AppKit
import Combine

@main
struct SpindleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.openSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}

/// A menu item's action: NSMenuItem targets are weak, so the representedObject keeps this object alive.
private final class MenuClosure: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var panel: IslandPanel?
    var widget: DesktopWidgetPanel?
    var glow: GlowPanel?
    var lyricsWidget: DesktopLyricsPanel?
    var lockLyrics: LockLyrics?
    var edges: [EdgePanel] = []
    var bag = Set<AnyCancellable>()
    var statusItem: NSStatusItem?
    let player = NowPlaying(), weather = WeatherStore(), lyrics = LyricsStore()
    let system = SystemControls(), status = StatusStore(), tools = Tools(), audio = AudioLevel()
    let keeper = ScreenKeeper()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = IslandPanel(player: player, weather: weather, lyrics: lyrics, status: status, tools: tools, audio: audio)
        panel?.orderFrontRegardless()          // first thing on screen, before any service starts
        setupStatusItem()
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
            self.closeStrayWindows()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.closeStrayWindows() }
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
            DispatchQueue.main.async {
                self?.applySettings()
                Task { @MainActor in self?.status.checkTrial() }
            }
        }.store(in: &bag)
    }

    // MARK: menu bar icon

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = SpindleBrand.menuBarImage()
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    /// Trial over: a click on the Spindle icon opens the licence page itself. Right-click keeps the menu
    /// (Settings, Quit). Otherwise the click opens the usual menu.
    @objc private func statusItemClicked(_ sender: Any?) {
        let rightClick = NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        let expired = MainActor.assumeIsolated { Licensing.shared.state == .expired }
        if expired && !rightClick {
            openLicencePage()
            return
        }
        showStatusMenu()
    }

    private func showStatusMenu() {
        NSApp.activate(ignoringOtherApps: true)
        statusItem?.menu = buildMenu()
        statusItem?.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }

    private func menuItem(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuClosure.fire), keyEquivalent: "")
        let t = MenuClosure(run)
        item.target = t
        item.representedObject = t
        return item
    }

    private func toggleItem(_ title: String, _ kp: ReferenceWritableKeyPath<SettingsStore, Bool>) -> NSMenuItem {
        let item = menuItem(title) {
            let store = SettingsStore.shared
            store[keyPath: kp].toggle()
        }
        item.state = SettingsStore.shared[keyPath: kp] ? .on : .off
        return item
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.delegate = self
        func add(_ menu: NSMenu, _ title: String, _ run: @escaping () -> Void) { menu.addItem(menuItem(title, run)) }
        func toggle(_ menu: NSMenu, _ title: String, _ kp: ReferenceWritableKeyPath<SettingsStore, Bool>) {
            menu.addItem(toggleItem(title, kp))
        }
        toggle(m, "Dynamic island", \.islandOn)
        let options = NSMenuItem(title: "Island options", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        toggle(sub, "Floating oval (instead of notch)", \.floatingIsland)
        toggle(sub, "Open on click (instead of hover)", \.openOnClick)
        toggle(sub, "Fade out when nothing is playing", \.hideWhenIdle)
        toggle(sub, "Glass background", \.glassStyle)
        toggle(sub, "Lock private tabs (Face Unlock)", \.faceLockOn)
        toggle(sub, "Big island (calendar-sized layout)", \.bigIsland)
        toggle(sub, "Turntable artwork", \.turntable)
        options.submenu = sub
        m.addItem(options)
        toggle(m, "Pop-ups", \.toastsOn)
        toggle(m, "Keep screen awake while playing", \.screenKeeper)
        toggle(m, "Volume and brightness bars", \.edgeSlidersOn)
        toggle(m, "Desktop widget", \.widgetOn)
        toggle(m, "Lyrics on desktop", \.desktopLyricsOn)
        toggle(m, "Beat Glow", \.glowOn)
        toggle(m, "Lock screen lyrics", \.lockLyricsOn)
        m.addItem(.separator())
        if MainActor.assumeIsolated({ Licensing.shared.state == .expired }) {
            add(m, "Enter licence code…") { [weak self] in self?.openLicencePage() }
        }
        add(m, "Settings…") { [weak self] in self?.openSettings() }
        m.addItem(.separator())
        add(m, "Quit Spindle") { NSApp.terminate(nil) }
        return m
    }

    /// Asks the panel, then shows the activation window if the free days are over.
    private func checkLicence() {
        Task { @MainActor in
            await Licensing.shared.sync()
            self.applySettings()
        }
    }

    /// Opens the licence entry inside the open island (the notch) and makes the island visible first.
    func openLicencePage() {
        if !SettingsStore.shared.islandOn { SettingsStore.shared.islandOn = true }
        panel?.orderFrontRegardless()
        NotificationCenter.default.post(name: .openLicencePage, object: nil)
    }

    private func set(_ w: NSWindow?, _ on: Bool) {
        guard let w else { return }
        if on { w.orderFrontRegardless() } else { w.orderOut(nil) }
    }
    func applySettings() {
        let s = SettingsStore.shared
        // Free days over and no code: everything stays off except Settings, the menu bar icon and the
        // island, which stays visible to show the TRIAL EXPIRED note in the notch.
        let usable = MainActor.assumeIsolated { Licensing.shared.state != .expired }
        set(panel, s.islandOn); edges.forEach { set($0, s.edgeSlidersOn && usable) }
        set(widget, s.widgetOn && usable); set(glow, s.glowOn && usable); set(lyricsWidget, s.desktopLyricsOn && usable)
        keeper.setActive(s.screenKeeper && usable && player.track != nil && (player.track?.isPlaying == true))
        audio.setWanted((s.glowOn || s.eqOn) && usable)      // no system-audio capture when nothing shows it
        statusItem?.isVisible = s.showMenuIcon
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { return false }
    @objc func openSettings() { SettingsWindow.show(player: player, preview: { [weak self] in self?.previewLock() }) }

    /// Closes any window SwiftUI created on its own (the empty WindowGroup window) so nothing blank shows on launch.
    private func closeStrayWindows() {
        let known: [NSWindow?] = [panel, widget, glow, lyricsWidget] + edges + [SettingsWindow.win, lockLyrics?.panelWindow]
        let knownSet = Set(known.compactMap { $0 })
        for w in NSApp.windows where !knownSet.contains(w) {
            w.close()
        }
    }
    func previewLock() { lockLyrics?.show(preview: true) }
}
