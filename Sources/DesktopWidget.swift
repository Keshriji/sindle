import SwiftUI
import AppKit
import Combine

/// Right-click menu on the desktop album object: play/pause, style, size, display, reset position, settings.
final class DesktopWidgetHostingView<Content: View>: NSHostingView<Content> {
    var onPlayPause: () -> Void = {}
    var onResetPosition: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var playingTitle: () -> String = { "Play / Pause" }

    override func menu(for event: NSEvent) -> NSMenu? {
        let s = SettingsStore.shared
        let menu = NSMenu()
        let pp = NSMenuItem(title: playingTitle(), action: #selector(playPause), keyEquivalent: "")
        pp.target = self
        menu.addItem(pp)
        menu.addItem(.separator())

        let styleMenu = NSMenu()
        for (i, name) in ["Turntable", "Record sleeve", "Aura"].enumerated() {
            let item = NSMenuItem(title: name, action: #selector(pickStyle(_:)), keyEquivalent: "")
            item.tag = i; item.target = self
            item.state = s.widgetStyle == i ? .on : .off
            styleMenu.addItem(item)
        }
        let styleRoot = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleRoot.submenu = styleMenu
        menu.addItem(styleRoot)

        let sizeMenu = NSMenu()
        for (pct, val) in [("Small", 0.8), ("Medium", 1.0), ("Large", 1.25), ("Extra large", 1.5)] as [(String, Double)] {
            let item = NSMenuItem(title: pct, action: #selector(pickSize(_:)), keyEquivalent: "")
            item.tag = Int(val * 100); item.target = self
            item.state = abs(s.widgetScale - val) < 0.03 ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeRoot = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        menu.addItem(sizeRoot)

        menu.addItem(.separator())
        let reset = NSMenuItem(title: "Reset Position", action: #selector(resetPos), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        let settings = NSMenuItem(title: "Desktop Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        return menu
    }

    @objc private func playPause() { onPlayPause() }
    @objc private func resetPos() { onResetPosition() }
    @objc private func openSettings() { onOpenSettings() }
    @objc private func pickStyle(_ item: NSMenuItem) { SettingsStore.shared.widgetStyle = item.tag }
    @objc private func pickSize(_ item: NSMenuItem) { SettingsStore.shared.widgetScale = Double(item.tag) / 100.0 }
}

/// A turntable, record sleeve or colour aura behind your windows. Click to play/pause; drag to move (remembered).
final class DesktopWidgetPanel: NSPanel {
    private let player: NowPlaying
    private var bag = Set<AnyCancellable>()
    private var moveObserver: NSObjectProtocol?
    private var applyingFrame = false

    init(player: NowPlaying) {
        self.player = player
        super.init(contentRect: NSRect(x: 80, y: 120, width: 220, height: 220),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovableByWindowBackground = true

        let host = DesktopWidgetHostingView(rootView: DesktopWidgetView(player: player))
        host.onPlayPause = { [weak self] in self?.player.send("playpause") }
        host.playingTitle = { [weak self] in (self?.player.track?.isPlaying == true) ? "Pause" : "Play" }
        host.onResetPosition = { [weak self] in
            SettingsStore.shared.resetWidgetPosition()
            self?.placeOnScreen(animated: true)
        }
        host.onOpenSettings = {
            (NSApp.delegate as? AppDelegate)?.openSettings(pane: .desktop)
        }
        contentView = host

        let s = SettingsStore.shared
        s.$widgetScale.combineLatest(s.$widgetShowTitle)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.resizeKeepingAnchor() }
            .store(in: &bag)
        s.$desktopDisplay.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                SettingsStore.shared.resetWidgetPosition()
                self?.placeOnScreen(animated: true)
            }
            .store(in: &bag)

        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            guard let self, !self.applyingFrame, self.isVisible else { return }
            SettingsStore.shared.widgetX = Double(self.frame.origin.x)
            SettingsStore.shared.widgetY = Double(self.frame.origin.y)
            if !SettingsStore.shared.widgetHasPos { SettingsStore.shared.widgetHasPos = true }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if SettingsStore.shared.widgetHasPos {
                self.setFrameOrigin(NSPoint(x: SettingsStore.shared.widgetX, y: SettingsStore.shared.widgetY))
                self.resizeKeepingAnchor()
            } else {
                self.placeOnScreen(animated: false)
            }
        }
    }

    deinit { if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) } }

    private func boxSize() -> NSSize {
        let s = SettingsStore.shared
        let side = 220 * CGFloat(s.widgetScale)
        let caption: CGFloat = s.widgetShowTitle ? 46 * CGFloat(s.widgetScale) : 0
        return NSSize(width: side, height: side + caption)
    }

    private func placeOnScreen(animated: Bool) {
        let screen = ScreenResolver.screen(for: SettingsStore.shared.desktopDisplay)
        let sz = boxSize()
        let vf = screen.visibleFrame
        let origin = NSPoint(x: vf.minX + 56, y: vf.minY + 72)
        applyingFrame = true
        setFrame(NSRect(origin: origin, size: sz), display: true, animate: animated)
        applyingFrame = false
    }

    private func resizeKeepingAnchor() {
        let sz = boxSize()
        guard sz != frame.size else { return }
        var f = frame
        f.origin.y += f.size.height - sz.height      // keep the top edge steady as a caption appears or hides
        f.size = sz
        applyingFrame = true
        setFrame(f, display: true)
        applyingFrame = false
        SettingsStore.shared.widgetX = Double(f.origin.x)
        SettingsStore.shared.widgetY = Double(f.origin.y)
    }
}

struct DesktopWidgetView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject private var s = SettingsStore.shared
    @State private var hovering = false
    @State private var palette: AlbumPalette = .fallback

    private var playing: Bool { player.track?.isPlaying == true }
    private var scale: CGFloat { CGFloat(s.widgetScale) }
    private var paused: Bool { s.lockPauseFade && player.track != nil && !playing }

    var body: some View {
        VStack(spacing: 8 * scale) {
            ZStack {
                switch s.widgetStyle {
                case 1: sleeve
                case 2: aura
                default: turntable
                }
            }
            .frame(width: 220 * scale, height: 220 * scale)
            .scaleEffect(paused ? 0.95 : 1.0)
            .opacity(paused ? 0.76 : 1.0)

            if s.widgetShowTitle {
                VStack(spacing: 2 * scale) {
                    Text(player.track?.title ?? "Nothing playing")
                        .font(.system(size: 13 * scale, weight: .semibold)).lineLimit(1)
                    Text(player.track?.artist ?? "Play something in Spotify or Music")
                        .font(.system(size: 11 * scale)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10 * scale).padding(.vertical, 6 * scale)
                .frame(width: 210 * scale)
                .background(RoundedRectangle(cornerRadius: 10 * scale).fill(.black.opacity(0.45)))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { player.send("playpause") }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
                        s.widgetStyle = (s.widgetStyle + 1) % 3
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11 * scale, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(6 * scale)
                        .background(Circle().fill(.black.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .offset(x: -6 * scale, y: 6 * scale)
                .help("Switch desktop style")
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: paused)
        .animation(.easeOut(duration: 0.2), value: hovering)
        .task(id: player.track?.artworkURL) {
            palette = await CoverLoader.palette(for: player.track?.artworkURL)
        }
    }

    private var cover: some View {
        CachedCover(url: player.track?.artworkURL, maxSide: 700)
    }

    private var turntable: some View {
        let k = scale
        return ZStack {
            RoundedRectangle(cornerRadius: 22 * k, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.22, green: 0.15, blue: 0.11),
                                              Color(red: 0.11, green: 0.08, blue: 0.06)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 22 * k, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 16 * k, y: 6 * k)

            SpinningRecord(url: player.track?.artworkURL, size: 178 * k, playing: playing)
                .offset(x: -8 * k, y: 2 * k)

            // Tonearm pivot and wand: swings onto the record while playing, rests at the edge when paused.
            ZStack(alignment: .top) {
                Circle().fill(Color(white: 0.28)).frame(width: 20 * k, height: 20 * k)
                    .overlay(Circle().stroke(.white.opacity(0.3)))
                Capsule().fill(Color(white: 0.82))
                    .frame(width: 4.5 * k, height: 112 * k)
                    .offset(y: 8 * k)
                RoundedRectangle(cornerRadius: 2 * k).fill(Color(white: 0.65))
                    .frame(width: 8 * k, height: 16 * k)
                    .offset(x: -2 * k, y: 114 * k)
            }
            .rotationEffect(.degrees(playing ? 24 : -10), anchor: .top)
            .offset(x: 82 * k, y: -78 * k)
            .animation(.spring(response: 0.75, dampingFraction: 0.7), value: playing)

            Circle().fill(playing ? Color.green : Color.red.opacity(0.6))
                .frame(width: 6 * k, height: 6 * k)
                .shadow(color: playing ? .green : .clear, radius: 4 * k)
                .offset(x: -88 * k, y: 88 * k)
        }
        .frame(width: 220 * k, height: 220 * k)
    }

    private var sleeve: some View {
        let k = scale
        return ZStack {
            SpinningRecord(url: player.track?.artworkURL, size: 164 * k, playing: playing)
                .offset(x: (playing || hovering) ? 34 * k : 14 * k)
                .shadow(color: .black.opacity(0.35), radius: 10 * k)
            cover
                .frame(width: 164 * k, height: 164 * k)
                .clipShape(RoundedRectangle(cornerRadius: 6 * k, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6 * k, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 14 * k, y: 4 * k)
                .offset(x: -22 * k)
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.78), value: playing || hovering)
    }

    private var aura: some View {
        let k = scale
        return ZStack {
            RadialGradient(colors: [palette.tint.opacity(0.75), palette.secondary.opacity(0.35), .clear],
                           center: .center, startRadius: 8 * k, endRadius: 108 * k)
                .scaleEffect(playing ? 1.08 : 0.96)
            cover
                .frame(width: 122 * k, height: 122 * k)
                .clipShape(RoundedRectangle(cornerRadius: 16 * k, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16 * k, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 1))
                .shadow(color: palette.tint.opacity(0.45), radius: 22 * k)
        }
        .animation(.easeInOut(duration: 1.2), value: playing)
    }
}
