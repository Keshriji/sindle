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
    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        alphaValue = 0
        contentView = NSHostingView(rootView:
            LockScreenView(player: player, lyrics: lyrics, audio: audio)
                .environment(\.colorScheme, .dark))
    }

    func present() {
        guard let screen = NSScreen.main else { return }
        setFrame(screen.frame, display: true)
        alphaValue = 1
        orderFrontRegardless()
        SkyLight.moveToLockSpace(windowNumber: windowNumber)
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
        let m = LockMetrics(size: screen)
        let mode = LockMode(rawValue: s.lockStage) ?? .lyrics
        let card = m.card(mode)
        ZStack(alignment: .topLeading) {
            Color.clear
            // Tapping the record, the cover, or the top of the card steps the stage (record, cover, lyrics) in EVERY mode.
            // Before, this only existed in record mode, so the small record and cover did nothing in the other two.
            // These sit under the controls and the progress bar, which are added after and win where they overlap.
            if !s.mistClear || mode == .record {
                if mode == .record || s.lockRecordOn {
                    region(m.recordRect(mode, size: s.lockRecordSize).insetBy(dx: -8, dy: -8), tap: onAdvance)
                }
                region(m.cover(mode).insetBy(dx: -8, dy: -8), tap: onAdvance)
                region(CGRect(x: card.minX, y: card.minY, width: card.width, height: card.height * 0.55), tap: onAdvance)
            }
            if s.lockControlsOn && !s.mistClear {
                let names = ["previous track", "playpause", "next track"]
                ForEach(0..<3, id: \.self) { i in
                    let c = m.controlCenters(mode)[i]
                    region(CGRect(x: c.x - 1.75 * m.u, y: c.y - 1.75 * m.u, width: 3.5 * m.u, height: 3.5 * m.u)) { player.send(names[i]) }
                }
            }
            // The bar goes on top of everything, including the buttons: their 3.5u boxes reach up over the
            // progress row (the card is only about 7u tall), and while they were drawn last they swallowed the
            // whole bar, so a drag on it pressed previous/play/next instead of seeking.
            if !s.mistClear {
                let bar = m.progressRect(mode)
                region(bar.insetBy(dx: 0, dy: -0.4 * m.u), drag: { f in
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
                if let drag { drag(min(max((v.location.x) / max(r.width, 1), 0), 1)) }
                else if abs(v.translation.width) < 12 && abs(v.translation.height) < 12 { tap?() }
            })
            .offset(x: r.minX, y: r.minY)
    }
}

/// A small window over the card and cover that stays clickable while the Mac is locked. The big lock panel has to be
/// click-through (so the clock and password field keep working), so it cannot take clicks itself.
final class LockHitPanel: NSPanel {
    private let player: NowPlaying
    private let onAdvance: () -> Void
    private var lastKey = ""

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

    /// Sizes the window to the card, cover, and record (vinyl) so the clickable regions all fit inside.
    func place(animated: Bool) {
        guard let screen = NSScreen.main else { return }
        let m = LockMetrics(size: screen.frame.size)
        let mode = LockMode(rawValue: SettingsStore.shared.lockStage) ?? .lyrics
        let st = SettingsStore.shared
        var box = m.card(mode).union(m.cover(mode))
        if mode == .record || st.lockRecordOn { box = box.union(m.recordRect(mode, size: st.lockRecordSize)) }
        box = box.insetBy(dx: -10, dy: -10)
        let frame = NSRect(x: screen.frame.minX + box.minX, y: screen.frame.maxY - box.maxY, width: box.width, height: box.height)
        let key = "\(frame)|\(mode.rawValue)|\(st.lockRecordOn)|\(st.lockRecordSize)|\(st.lockControlsOn)|\(st.mistClear)"
        guard key != lastKey || contentView == nil else { return }     // same layout: keep the view (and any click in progress)
        lastKey = key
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

/// Lyrics on the desktop, in the same style you picked for the lock screen. Drag it anywhere.
final class DesktopLyricsPanel: NSPanel {
    init(player: NowPlaying, lyrics: LyricsStore) {
        super.init(contentRect: NSRect(x: 120, y: 380, width: 560, height: 210),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary]
        isMovableByWindowBackground = true
        contentView = NSHostingView(rootView: DesktopLyricsView(player: player, lyrics: lyrics))
    }
}

struct DesktopLyricsView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    @ObservedObject var s = SettingsStore.shared
    @State private var tint = Color.white

    var body: some View {
        let light = s.lyricBgStyle == 3      // white card: draw the words dark
        Group {
            if s.desktopLyricsOn {
                LockScreenLyrics(lyrics: lyrics, track: player.track, size: CGSize(width: 520, height: 170), u: 8,
                                 style: s.lyricStyle, tint: light ? .white : tint, colorMode: light ? 0 : s.lyricColorMode,
                                 custom: Color(red: s.lyricR, green: s.lyricG, blue: s.lyricB),
                                 nextOn: s.lockNextLineOn, scatter: s.lyricScatter, burst: 0)
                    .invertIf(light && s.lyricStyle != 3)
            } else {
                Color.clear
            }
        }
            .padding(20)
            .frame(width: 560, height: 210)
            .background(
                // Settings > Lyrics > Background: Classic (the original pane), Fluid or Direct.
                LyricsBackdrop(url: player.track?.artworkURL) {
                    ZStack {
                        // "Behind the words" in Settings > Lyrics: a plain dark pane, or the album cover softened behind it.
                        if s.lyricBackground == 1, let url = player.track?.artworkURL {
                            AsyncImage(url: url) { phase in
    switch phase {
    case .success(let img): img.resizable().scaledToFill().blur(radius: 24)
    default: Color.clear
    }
}
                            Color.black.opacity(0.5)
                        } else {
                            Color.black.opacity(0.35)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20)))
            .environment(\.colorScheme, .dark)
            .task(id: player.track?.artworkURL) { if let c = await AlbumColor.from(player.track?.artworkURL) { tint = c } }
    }
}

/// Shows the full-screen lock art when the Mac locks and hides it on unlock. The art window is
/// click-through so it can sit below the clock and password field; clicks are hit-tested with the
/// same layout the view uses. In the 10-second preview the panel is interactive instead, so the
/// record, cover and controls can be tried directly.
final class LockLyrics {
    var panelWindow: NSWindow? { panel }
    private let player: NowPlaying, lyrics: LyricsStore
    private var panel: LockLyricsPanel?
    private var clickMonitor: Any?
    private var hitPanel: LockHitPanel?
    private var activity: NSObjectProtocol?     // keeps macOS from napping the app (and freezing the timers) while it is locked
    private var stageWatch: Any?
    private var previewWork: DispatchWorkItem?
    private var previewing = false
    private let audio: AudioLevel
    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) { self.player = player; self.lyrics = lyrics; self.audio = audio }

    func start() {
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.show(preview: false) }
        c.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.hide() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.panel?.present()
        }
    }

    func show(preview: Bool) {
        let usable = MainActor.assumeIsolated { Licensing.shared.state != .expired }
        guard (SettingsStore.shared.lockLyricsOn || preview), usable else { return }
        if panel == nil { panel = LockLyricsPanel(player: player, lyrics: lyrics, audio: audio) }
        guard let panel else { return }
        previewing = preview
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Lock screen music")
        }
        if !preview { click("Tink") }        // a click as your Mac locks, like a phone
        panel.ignoresMouseEvents = !preview
        panel.present()
        installMonitor(active: false)
        if preview {
            hitPanel?.orderOut(nil)
        } else {
            // Locked: the big panel is click-through, so a small clickable window carries the controls.
            if hitPanel == nil { hitPanel = LockHitPanel(player: player, onAdvance: { [weak self] in self?.advance(LockMode(rawValue: SettingsStore.shared.lockStage) ?? .lyrics) }) }
            hitPanel?.present()
            (stageWatch as? AnyCancellable)?.cancel()
            stageWatch = SettingsStore.shared.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { self?.hitPanel?.place(animated: false) }
            }
        }
        if preview {
            previewWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            previewWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
        }
    }

    func hide() {
        previewWork?.cancel(); previewWork = nil
        installMonitor(active: false)
        if !previewing { click("Pop") }       // and a lighter click as it unlocks
        previewing = false
        hitPanel?.orderOut(nil)
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        (stageWatch as? AnyCancellable)?.cancel(); stageWatch = nil
        panel?.dismiss()
    }

    private func click(_ name: String) {
        let s = SettingsStore.shared
        guard name == "Tink" ? s.lockSoundLock : s.lockSoundUnlock else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func installMonitor(active: Bool) {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        guard active else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            self?.handleClick()
        }
    }

    private func handleClick() {
        guard let panel, panel.alphaValue > 0 else { return }
        let mouse = NSEvent.mouseLocation
        guard panel.frame.contains(mouse) else { return }
        let local = CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
        let m = LockMetrics(size: panel.frame.size)
        let mode = LockMode(rawValue: SettingsStore.shared.lockStage) ?? .lyrics
        switch lockHit(local, m, mode, controls: SettingsStore.shared.lockControlsOn && !SettingsStore.shared.mistClear,
                     recordOn: SettingsStore.shared.lockRecordOn, recordSize: SettingsStore.shared.lockRecordSize) {
        case .advance: advance(mode)
        case .previous: player.send("previous track")
        case .playpause: player.send("playpause")
        case .next: player.send("next track")
        case .none: break
        }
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
        LockTimeline(every: 1.0 / 15.0) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                for s in stars {
                    ctx.opacity = 0.2 + 0.8 * (0.5 + 0.5 * sin(t * 1.6 + s.phase))      // twinkle
                    ctx.fill(Path(ellipseIn: CGRect(x: s.x * size.width, y: s.y * size.height, width: s.size, height: s.size)),
                             with: .color(.white))
                }
            }
        }
        .drawingGroup()
    }
}

/// Average colour of an album cover, brightened so it stays readable.
enum AlbumColor {
    static func from(_ url: URL?) async -> Color? {
        guard let url, let (d, _) = try? await URLSession.shared.data(from: url),
              let img = NSImage(data: d), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let r = Double(px[0]) / 255, g = Double(px[1]) / 255, b = Double(px[2]) / 255
        let m = max(r, g, b, 1.0 / 255)
        return Color(red: r / m, green: g / m, blue: b / m)
    }
}
