import SwiftUI
import AppKit
import Combine

/// Borderless, transparent window pinned to the top-centre of the chosen display.
///
/// The window is sized from the island itself (`fit`), kept centred, and SwiftUI is told not to resize it.
final class IslandPanel: NSPanel {
    static weak var current: IslandPanel?

    static var targetScreen: NSScreen { ScreenResolver.screen(for: SettingsStore.shared.islandDisplay) }

    /// Width of the camera housing on the selected screen, read from the free space either side of it.
    static var notchWidth: CGFloat { ScreenResolver.notchWidth(on: targetScreen) }

    private var target = CGSize(width: IslandPanel.notchWidth + 160, height: 70)
    private var shrinkWork: DispatchWorkItem?
    private var desired = CGSize.zero
    private var bag = Set<AnyCancellable>()

    init(player: NowPlaying, weather: WeatherStore, lyrics: LyricsStore, status: StatusStore, tools: Tools, audio: AudioLevel) {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        isMovable = false
        applyLevel()
        let host = NSHostingView(rootView: IslandView(player: player, weather: weather, lyrics: lyrics, status: status, tools: tools, audio: audio))
        host.sizingOptions = []                 // the content must never resize this window
        contentView = host
        Self.current = self
        reposition()

        let s = SettingsStore.shared
        s.$islandDisplay.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            self.target.width = Self.notchWidth + 160
            self.reposition()
        }.store(in: &bag)
        s.$islandOnTop.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.applyLevel() }.store(in: &bag)
    }

    func applyLevel() {
        // "On Top" off lets full-screen/ordinary app windows cover the island; on keeps it above them.
        level = SettingsStore.shared.islandOnTop ? .statusBar : .floating
    }

    /// Resizes the window to hug the island plus room for its shadow, centred on the top edge. It grows at once
    /// (so the opening animation is never clipped) and shrinks only after the closing animation has finished.
    func fit(width: CGFloat, height: CGFloat) {
        let new = CGSize(width: ceil(width + 48), height: ceil(height + 28))
        desired = new
        shrinkWork?.cancel()
        shrinkWork = nil
        guard new != target else { return }
        if new.width >= target.width && new.height >= target.height {
            target = new
            reposition()
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.desired == new else { return }
                self.target = new
                self.reposition()
            }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
        }
    }

    func reposition() {
        let screen = Self.targetScreen
        let f = screen.frame
        // A floating island on a notchless external monitor hangs just under its menu bar.
        let top: CGFloat
        if SettingsStore.shared.floatingIsland && !ScreenResolver.hasNotch(screen) {
            top = screen.visibleFrame.maxY
        } else {
            top = f.maxY
        }
        setFrame(NSRect(x: f.midX - target.width / 2, y: top - target.height, width: target.width, height: target.height),
                 display: true)
    }

    override var canBecomeKey: Bool { true }   // lets text fields (notes, tasks) take typing
}
