import SwiftUI
import AppKit
import Combine

/// Puts a window into its own high-level "space" using private SkyLight calls so it can sit above the lock screen.
/// Loaded with dlopen so the app still builds and runs if Apple changes or removes these functions.
enum SkyLight {
    private typealias MainConn = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private static var space: Int32?

    @discardableResult
    static func moveToLockSpace(windowNumber: Int) -> Bool {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let a = dlsym(h, "SLSMainConnectionID"), let b = dlsym(h, "SLSSpaceCreate"),
              let c = dlsym(h, "SLSSpaceSetAbsoluteLevel"), let d = dlsym(h, "SLSShowSpaces"),
              let e = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return false }
        let cid = unsafeBitCast(a, to: MainConn.self)()
        if space == nil {
            let sp = unsafeBitCast(b, to: SpaceCreate.self)(cid, 1, 0)
            _ = unsafeBitCast(c, to: SetLevel.self)(cid, sp, 400)
            _ = unsafeBitCast(d, to: ShowSpaces.self)(cid, [NSNumber(value: sp)] as CFArray)
            space = sp
        }
        _ = unsafeBitCast(e, to: AddWindows.self)(cid, space!, [NSNumber(value: windowNumber)] as CFArray, 7)
        return true
    }
}

/// Full-screen lock art at layer 1000 — the same layer Needle uses. That is above the wallpaper
/// but below the lock screen's clock and password field, so the system clock stays visible and the
/// field keeps working. The panel is click-through; clicks are hit-tested by LockLyrics.
final class LockLyricsPanel: NSPanel {
    private let player: NowPlaying
    private let lyrics: LyricsStore
    private let audio: AudioLevel
    private var preview = false
    var onClosePreview: (() -> Void)?

    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) {
        self.player = player; self.lyrics = lyrics; self.audio = audio
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        alphaValue = 0
        rebuildContent()
    }

    private func rebuildContent() {
        contentView = NSHostingView(rootView:
            LockScreenView(player: player, lyrics: lyrics, audio: audio,
                           isPreview: preview, onClosePreview: { [weak self] in self?.onClosePreview?() })
                .environment(\.colorScheme, .dark))
    }

    func present(preview: Bool = false) {
        guard let screen = NSScreen.main else { return }
        if self.preview != preview { self.preview = preview; rebuildContent() }
        // In preview the panel sits below the Settings window so you can tweak sliders and watch it update live.
        level = preview ? .floating : .screenSaver
        setFrame(screen.frame, display: true)
        alphaValue = 1
        orderFrontRegardless()
        if !preview { SkyLight.moveToLockSpace(windowNumber: windowNumber) }
    }

    func dismiss() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            animator().alphaValue = 0
        }
    }
}

/// NSHostingView that reacts to the first click even though its window never becomes active.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The tappable parts of the lock card: previous, play/pause, next, the progress bar, and the cover and card top
/// (which switch the stage). They are drawn by the main lock panel; this view only catches the clicks.
/// The fill is nearly invisible rather than clear because a fully transparent pixel lets the click fall through.
struct LockHitView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var s = SettingsStore.shared
    let screen: CGSize
    let origin: CGPoint
    let box: CGSize
    let onAdvance: () -> Void

    var body: some View {
        let m = LockMetrics(size: screen, playerScale: CGFloat(s.lockPlayerScale))
        let mode = LockMode(rawValue: s.lockStage) ?? .lyrics
        let card = m.card(mode)
        ZStack(alignment: .topLeading) {
            Color.clear
            if s.stageClear {
                // Full-screen words with no card: tap the middle band (above macOS's password field) to return to the player.
                region(CGRect(x: 0, y: screen.height * 0.22, width: screen.width, height: screen.height * 0.38)) { onAdvance() }
            } else {
                region(m.cover(mode).insetBy(dx: -8, dy: -8)) { onAdvance() }
                if mode == .record {
                    region(m.record(mode).insetBy(dx: -8, dy: -8)) { onAdvance() }
                }
                region(CGRect(x: card.minX, y: card.minY, width: card.width, height: m.paddings(mode).top + m.slot(mode))) { onAdvance() }
            }
            if s.lockControlsOn && !s.stageClear {
                let names = ["previous track", "playpause", "next track"]
                ForEach(0..<3, id: \.self) { i in
                    let c = m.controlCenters(mode)[i]
                    region(CGRect(x: c.x - 1.75 * m.pu, y: c.y - 1.75 * m.pu, width: 3.5 * m.pu, height: 3.5 * m.pu)) { player.send(names[i]) }
                }
            }
            // The bar goes on top of everything, including the buttons: their boxes reach up over the
            // progress row, so if they were drawn last they would swallow drags on the bar.
            if !s.stageClear {
                let bar = m.progressRect(mode)
                region(bar.insetBy(dx: 0, dy: -0.4 * m.pu), drag: { f in
                    if let t = player.track, t.duration > 0 { player.seek(to: Double(f) * t.duration) }
                })
            }
        }
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        .offset(x: -origin.x, y: -origin.y)
        .frame(width: box.width, height: box.height, alignment: .topLeading)    // the window is only the card and cover
        .clipped()
    }

    private func region(_ r: CGRect, tap: (() -> Void)? = nil, drag: ((CGFloat) -> Void)? = nil) -> some View {
        Color.white.opacity(0.01)
            .frame(width: r.width, height: r.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                if let drag { drag(min(max((v.location.x) / max(r.width, 1), 0), 1)) } else { tap?() }
            })
            .offset(x: r.minX, y: r.minY)
    }
}

/// A small window over the card and cover that stays clickable while the Mac is locked. The big lock panel has to be
/// click-through (so the clock and password field keep working), so it cannot take clicks itself.
final class LockHitPanel: NSPanel {
    private let player: NowPlaying
    private let onAdvance: () -> Void

    init(player: NowPlaying, onAdvance: @escaping () -> Void) {
        self.player = player; self.onAdvance = onAdvance
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = false
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Sizes the window to the card and cover and redraws the click regions for the current stage.
    func place(animated: Bool) {
        guard let screen = NSScreen.main else { return }
        let s = SettingsStore.shared
        let m = LockMetrics(size: screen.frame.size, playerScale: CGFloat(s.lockPlayerScale))
        let mode = LockMode(rawValue: s.lockStage) ?? .lyrics
        let box: CGRect
        if s.stageClear {
            box = CGRect(x: 0, y: screen.frame.height * 0.22, width: screen.frame.width, height: screen.frame.height * 0.38)
        } else {
            var union = m.card(mode).union(m.cover(mode))
            if mode == .record { union = union.union(m.record(mode)) }
            box = union.insetBy(dx: -12, dy: -12)
        }
        let frame = NSRect(x: screen.frame.minX + box.minX, y: screen.frame.maxY - box.maxY, width: box.width, height: box.height)
        contentView = FirstClickHostingView(rootView:
            LockHitView(player: player, screen: screen.frame.size, origin: box.origin, box: box.size, onAdvance: onAdvance))
        setFrame(frame, display: true, animate: animated)
    }

    func present() {
        place(animated: false)
        orderFrontRegardless()
        SkyLight.moveToLockSpace(windowNumber: windowNumber)
    }
}

/// Lyrics on the desktop as a floating card, in the same style you picked for the lock screen. Drag it anywhere.
final class DesktopLyricsPanel: NSPanel {
    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) {
        super.init(contentRect: NSRect(x: 120, y: 380, width: 560, height: 210),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovableByWindowBackground = true
        contentView = NSHostingView(rootView: DesktopLyricsView(player: player, lyrics: lyrics, audio: audio))
    }
}

struct DesktopLyricsView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    let audio: AudioLevel
    @ObservedObject var s = SettingsStore.shared
    @State private var palette: AlbumPalette = .fallback

    private var bgMode: Int {
        switch s.lyricBackground {
        case 0: return 4       // Black
        case 2: return 5       // White
        case 3: return 3       // Aura
        default: return 1      // Cover blur
        }
    }

    var body: some View {
        LockScreenLyrics(lyrics: lyrics, track: player.track, size: CGSize(width: 520, height: 170), u: 8,
                         style: s.lyricStyle, tint: palette.tint, colorMode: s.lyricColorMode,
                         custom: Color(red: s.lyricR, green: s.lyricG, blue: s.lyricB),
                         nextOn: s.lockNextLineOn, scatter: s.lyricScatter, burst: 0)
            .padding(20)
            .frame(width: 560, height: 210)
            .background(
                ZStack {
                    if s.lyricBackground == 4 {
                        LiveWallpaperScene(url: player.track?.artworkURL, style: s.liveWallpaperStyle,
                                           audio: audio, palette: palette, reaction: s.liveReaction, speed: s.liveSpeed)
                    } else {
                        AlbumBackdrop(url: player.track?.artworkURL, audio: audio, palette: palette,
                                      mode: bgMode, blur: max(0.5, s.lockBgBlur), dim: 0.45,
                                      beat: s.lockBgBeat, playing: player.track?.isPlaying ?? false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.14))))
            .environment(\.colorScheme, .dark)
            .task(id: player.track?.artworkURL) {
                palette = await CoverLoader.palette(for: player.track?.artworkURL)
            }
    }
}

/// Full-screen lyrics behind your desktop icons and windows, on every Space — the same stage as the lock screen,
/// click-through so the desktop and every app keep working normally.
final class DesktopStagePanel: NSPanel, ScreenMatchingPanel {
    let screenID: CGDirectDisplayID

    init(screen: NSScreen, player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) {
        let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        self.screenID = CGDirectDisplayID(num)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = NSHostingView(rootView:
            LockScreenView(player: player, lyrics: lyrics, audio: audio, forceClock: true, forceLyrics: true)
                .environment(\.colorScheme, .dark))
        setFrame(screen.frame, display: true)
    }

    func match(_ screen: NSScreen) -> Bool {
        let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return CGDirectDisplayID(num) == screenID
    }
}

/// Shows the full-screen lock art when the Mac locks and hides it on unlock. The art window is
/// click-through so it can sit below the clock and password field; clicks are hit-tested with the
/// same layout the view uses. The live preview stays up until Esc or Close preview, below Settings,
/// so every slider can be tried while watching it.
final class LockLyrics: ObservableObject {
    private let player: NowPlaying, lyrics: LyricsStore
    private var panel: LockLyricsPanel?
    private var hitPanel: LockHitPanel?
    private var activity: NSObjectProtocol?     // keeps macOS from napping the app (and freezing the timers) while it is locked
    private var layoutWatch: AnyCancellable?
    private var escMonitor: Any?
    private var locked = false
    @Published private(set) var isPreviewing = false
    private let audio: AudioLevel
    private let keeper = ScreenKeeper()          // holds the display awake while the Mac is locked and music is loaded
    private var trackWatch: AnyCancellable?

    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) { self.player = player; self.lyrics = lyrics; self.audio = audio }

    func start() {
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.show(preview: false) }
        c.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.hide() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.locked {
                self.panel?.present(preview: false)
                self.hitPanel?.present()
            } else if self.isPreviewing {
                self.panel?.present(preview: true)
            }
        }
    }

    func togglePreview() {
        if isPreviewing { hide() } else { show(preview: true) }
    }

    func show(preview: Bool) {
        guard SettingsStore.shared.lockLyricsOn || preview else { return }
        if preview && locked { hide() }
        if panel == nil {
            let p = LockLyricsPanel(player: player, lyrics: lyrics, audio: audio)
            p.onClosePreview = { [weak self] in self?.hide() }
            panel = p
        }
        guard let panel else { return }
        isPreviewing = preview
        locked = !preview
        updateKeepAwake()
        if !preview {
            trackWatch = player.$track.sink { [weak self] _ in DispatchQueue.main.async { self?.updateKeepAwake() } }
        }
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Lock screen music")
        }
        if !preview { click("Tink") }        // a click as your Mac locks, like a phone
        panel.ignoresMouseEvents = !preview
        panel.present(preview: preview)
        if preview {
            hitPanel?.orderOut(nil)
            installEscMonitor()
            SettingsWindow.setPreviewRaised(true)
        } else {
            removeEscMonitor()
            // Locked: the big panel is click-through, so a small clickable window carries the controls.
            if hitPanel == nil {
                hitPanel = LockHitPanel(player: player, onAdvance: { [weak self] in
                    self?.advance(LockMode(rawValue: SettingsStore.shared.lockStage) ?? .lyrics)
                })
            }
            hitPanel?.present()
            let s = SettingsStore.shared
            layoutWatch = Publishers.MergeMany(
                s.$lockStage.map { _ in () }.eraseToAnyPublisher(),
                s.$lockPlayerScale.map { _ in () }.eraseToAnyPublisher(),
                s.$lyricStyle.map { _ in () }.eraseToAnyPublisher(),
                s.$lockHideCardOnFull.map { _ in () }.eraseToAnyPublisher(),
                s.$lockCardOnFull.map { _ in () }.eraseToAnyPublisher(),
                s.$lockCardOnMist.map { _ in () }.eraseToAnyPublisher(),
                s.$lockCardOnLens.map { _ in () }.eraseToAnyPublisher()
            ).dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async { self?.hitPanel?.place(animated: false) }
            }
        }
    }

    func hide() {
        removeEscMonitor()
        if locked { click("Pop") }            // and a lighter click as it unlocks
        locked = false
        if isPreviewing {
            isPreviewing = false
            SettingsWindow.setPreviewRaised(false)
        }
        hitPanel?.orderOut(nil)
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        layoutWatch?.cancel(); layoutWatch = nil
        trackWatch?.cancel(); trackWatch = nil
        keeper.setActive(false)
        panel?.dismiss()
    }

    private func installEscMonitor() {
        removeEscMonitor()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 {
                DispatchQueue.main.async { self?.hide() }
                return nil
            }
            return e
        }
    }

    private func removeEscMonitor() {
        if let escMonitor { NSEvent.removeMonitor(escMonitor); self.escMonitor = nil }
    }

    /// While the lock screen is up (not a preview) and a song is loaded, the display may not go to sleep. Without this the lock
    /// screen lyrics stop after the Mac's own display-off time. Off by turning "Keep the display on while locked" off.
    private func updateKeepAwake() {
        let on: Bool = locked && panel != nil && SettingsStore.shared.lockKeepAwake && player.track != nil
        keeper.setActive(on)
    }

    private func click(_ name: String) {
        guard SettingsStore.shared.lockSoundsOn else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func advance(_ mode: LockMode) {
        let next = LockMode(rawValue: (mode.rawValue + 1) % 3) ?? .record
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8)) {
            SettingsStore.shared.lockStage = next.rawValue
        }
    }
}

// MARK: view
struct Star { let x: CGFloat, y: CGFloat, size: CGFloat, phase: Double }

struct StarField: View {
    private let stars: [Star] = (0..<80).map { _ in
        Star(x: .random(in: 0...1), y: .random(in: 0...1), size: .random(in: 1...3.2), phase: .random(in: 0...6.28))
    }
    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                for s in stars {
                    ctx.opacity = 0.2 + 0.8 * (0.5 + 0.5 * sin(t * 1.6 + s.phase))      // twinkle
                    ctx.fill(Path(ellipseIn: CGRect(x: s.x * size.width, y: s.y * size.height, width: s.size, height: s.size)),
                             with: .color(.white))
                }
            }
        }
    }
}

/// Average colour of an album cover, brightened so it stays readable.
enum AlbumColor {
    static func from(_ url: URL?) async -> Color? {
        await CoverLoader.colour(for: url)
    }
}
