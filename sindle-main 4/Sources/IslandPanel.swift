import SwiftUI
import AppKit

/// Borderless, transparent window pinned to the top-centre of the screen.
///
/// Two bugs came from this window being a fixed 560 x 250 box:
///  - the wide dashboard is 660 wide, so it overflowed; and SwiftUI then quietly stretched the window to fit it,
///    which left the next, smaller card 50 points off-centre;
///  - a big transparent box over the menu bar caught the pointer when you only passed near the notch.
/// Now the window is sized from the island itself (`fit`), kept centred, and SwiftUI is told not to resize it.
extension Notification.Name { static let spindlePointer = Notification.Name("spindlePointer") }

final class IslandPanel: NSPanel {
    static weak var current: IslandPanel?

    /// Width of the camera housing, read from the free space either side of it. Used so the island's
    /// left and right "wings" sit outside the notch instead of behind it.
    static var notchWidth: CGFloat {
        guard let s = NSScreen.main, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea,
              s.frame.width > l.width + r.width else { return 190 }
        return s.frame.width - l.width - r.width
    }

    /// The window NEVER changes size or position. It is as big as the largest island (dashboard at the biggest
    /// Size setting, plus room for a pop-up) and pinned to the top-centre. Resizing it while the island animated
    /// was what made the island swing left and right: the window jumped, the SwiftUI content sprang after it.
    /// With a fixed window the island is simply centred inside it and nothing else can move it.
    private static var fixedSize: CGSize {
        let widest = max(IslandView.dashWidth, IslandView.compactWidth, IslandView.licenceWidth, notchWidth + 260)
        let tallest = max(IslandView.dashHeight, IslandView.licenceHeight) + 10
        return CGSize(width: ceil(widest * 1.3 + 48), height: ceil(tallest * 1.3 + 28))
    }
    private var hit = CGSize(width: 200, height: 40)     // the island's own size on screen right now
    private var pointerTimer: Timer?
    private var pointerInside = false

    init(player: NowPlaying, weather: WeatherStore, lyrics: LyricsStore, status: StatusStore, tools: Tools, audio: AudioLevel) {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        isMovable = false
        ignoresMouseEvents = true                // only the island itself takes the pointer (see `trackPointer`)
        let host = NSHostingView(rootView: IslandView(player: player, weather: weather, lyrics: lyrics, status: status, tools: tools, audio: audio))
        host.sizingOptions = []                 // the content must never resize this window
        contentView = host
        Self.current = self
        reposition()
        pointerTimer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.trackPointer() }
        RunLoop.main.add(pointerTimer!, forMode: .common)
    }

    /// The island tells the window how big it is so that only that area catches the mouse. The window itself stays put.
    func fit(width: CGFloat, height: CGFloat) {
        hit = CGSize(width: width, height: height)
        trackPointer()
    }

    /// The window is much bigger than a closed island, and a transparent window still blocks clicks to the menu bar
    /// underneath. So it ignores the mouse except while the pointer is on the island, and a notification tells the
    /// island when the pointer arrives (a window that ignores the mouse cannot report hovering by itself).
    private func trackPointer() {
        guard let screen = NSScreen.main else { return }
        let f = screen.frame
        let box = CGRect(x: f.midX - hit.width / 2, y: f.maxY - hit.height, width: hit.width, height: hit.height)
            .insetBy(dx: -6, dy: -6)
        let inside = box.contains(NSEvent.mouseLocation) || NSEvent.pressedMouseButtons != 0 && isKeyWindow
        if ignoresMouseEvents == inside { ignoresMouseEvents = !inside }
        if inside != pointerInside {
            pointerInside = inside
            NotificationCenter.default.post(name: .spindlePointer, object: inside)
        }
    }

    func reposition() {
        guard let screen = NSScreen.main else { return }
        let f = screen.frame, size = Self.fixedSize
        setFrame(NSRect(x: (f.midX - size.width / 2).rounded(), y: f.maxY - size.height, width: size.width, height: size.height),
                 display: true)
    }

    override var canBecomeKey: Bool { true }   // lets text fields (notes, tasks) take typing
}
