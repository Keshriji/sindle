import SwiftUI
import AppKit
import QuartzCore
import Metal

// Well: lock-screen lyric style 10. One big word at a time at the exact centre, in bold white. Each change is a camera
// move: the old word is flown through (it zooms toward you and smears) while the new one grows from a tiny size, with
// a quick push-in, a slow push while the word is held, motion blur measured from the real movement, and short ghosted
// overlaps. The layer draws only the words: no background, frame, notch or clock, so the app's own background shows.
//
//   LyricsTimelineEngine            which word is being sung (shared with Chrome and Spiral; pure logic)
//   LyricsWordModel                 one word's timing and how it comes in and goes out
//   LyricsTransitionCoordinator     picks the transition for each change
//   WordScaleAnimator               size over a word's life
//   WordPositionAnimator            sideways slide, the lift of a word that follows a narrow one, tiny rotation
//   TypographyCameraController      punch-in, pull-back, slow push, drift
//   GhostWordTransition             the short-lived duplicates
//   SecondaryWordRenderer           the occasional small word above the main one
//   DirectionalMotionBlur           blur measured from the word's movement
//   ZoomBlurEffect                  the radial blur, and the shader
//   TypographyTransformEngine       combines all of it into layers for a given time
//   WellWordRenderer             Metal: word textures, drawing
//   KineticSingleWordLyricsView     (below) the controller, the surface and the SwiftUI view
//
// Everything is a function of the playback time, so pause freezes the picture, resume continues, a seek lands on the
// right frame at once and nothing is replayed. The time is the player's own (lockLivePos), as in every other style.

// MARK: - the controller

final class KineticStageController {
    let timeline = LyricsTimelineEngine()
    let playhead = ChromePlayhead()
    let engine = TypographyTransformEngine()

    var position: () -> Double = { 0 }
    var playing: () -> Bool = { false }
    var colors: AdaptiveLyricsGlowEngine? = nil
    var size: CGSize = .zero
    var scale: CGFloat = 2
    weak var layer: CAMetalLayer?

    /// The zoom into a word starts this long before its timestamp, so the word is readable at the moment it is sung.
    var leadTime: Double = 0.12

    private var widths: [String: CGFloat] = [:]
    private var widthFace: Int = -1

    func configure(lines: [LyricLine]) {
        timeline.configure(lines: lines)
        playhead.reset()
    }

    func resetClock() { playhead.reset() }

    private func widthEm(_ text: String, face: Int) -> CGFloat {
        if face != widthFace {
            widths.removeAll()
            widthFace = face
        }
        if let w = widths[text] { return w }
        let w: CGFloat = KineticTypeface.advanceEm(text, face: face)
        if widths.count > 600 { widths.removeAll() }
        widths[text] = w
        return w
    }

    /// One frame: read the clock, build the layers for that time, draw.
    func tick(wall: Double) {
        guard let layer = layer, let renderer = WellWordRenderer.shared, size.width > 8, size.height > 8 else { return }
        let settings: SettingsStore = SettingsStore.shared
        let face: Int = settings.wellFace
        let lyricColor: OrbitRGB = colors?.frame(at: Date()).palette.innerGlowColor ?? OrbitRGB.white

        let clock = playhead.update(raw: position(), playing: playing(), wall: wall)
        let words: [ChromeWord] = timeline.words
        let t: Double = clock.position + leadTime
        let state: ChromeTimelineState = timeline.state(at: t)

        guard let current = state.current else {
            renderer.render([], scale: scale, face: face, color: lyricColor, into: layer)
            return
        }

        // rasterise the words about to be needed now, not in the middle of a transition
        let to: Int = min(words.count - 1, current + 3)
        for i in max(0, current - 1)...to { _ = renderer.glyph(words[i].text, face: face) }

        let layers: [KineticLayer] = engine.layers(at: t, words: words, current: current, size: size,
                                                   cameraGain: settings.wellCamera, blurGain: settings.wellBlur,
                                                   widthEm: { self.widthEm($0, face: face) })
        renderer.render(layers, scale: scale, face: face, color: lyricColor, into: layer)
    }
}

// MARK: - the surface

/// A transparent view whose layer is a CAMetalLayer, redrawn from a plain timer (SwiftUI timelines and display links can
/// stall in a window moved into the lock-screen layer; a timer in the common run-loop mode keeps going). It draws only
/// while it is in a visible window.
final class KineticMetalView: NSView {
    let controller: KineticStageController
    private let metalLayer: CAMetalLayer = CAMetalLayer()
    private var timer: Timer?

    init(controller: KineticStageController) {
        self.controller = controller
        super.init(frame: .zero)
        metalLayer.device = WellWordRenderer.shared?.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false                                   // transparent: the app's background shows through
        metalLayer.maximumDrawableCount = 3
        layer = metalLayer
        wantsLayer = true
        controller.layer = metalLayer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { start() } else { stop() }
    }

    override func layout() {
        super.layout()
        let scale: CGFloat = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        controller.size = bounds.size
        controller.scale = scale
    }

    func start() {
        stop()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self = self, let w = self.window, w.isVisible, !w.isMiniaturized, !self.isHiddenOrHasHiddenAncestor else { return }
            self.controller.tick(wall: CACurrentMediaTime())
        }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit { timer?.invalidate() }
}

struct KineticMetalSurface: NSViewRepresentable {
    let controller: KineticStageController
    let position: () -> Double
    let playing: () -> Bool

    func makeNSView(context: Context) -> KineticMetalView {
        let v = KineticMetalView(controller: controller)
        controller.position = position
        controller.playing = playing
        return v
    }

    func updateNSView(_ view: KineticMetalView, context: Context) {
        controller.position = position
        controller.playing = playing
    }

    static func dismantleNSView(_ view: KineticMetalView, coordinator: ()) {
        view.stop()
    }
}

// MARK: - the view the lock screen uses

struct KineticSingleWordLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    @State private var controller = KineticStageController()
    @StateObject private var colors = AdaptiveLyricsGlowEngine()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        ZStack {
            KineticMetalSurface(controller: controller,
                                position: { lockLivePos(track) },
                                playing: { track?.isPlaying ?? false })
            if lyrics.lines.isEmpty {
                Text("No synced lyrics found")
                    .font(.system(size: size.height * 0.032, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear {
            controller.configure(lines: lyrics.lines)
            controller.colors = colors
        }
        .onChange(of: lyrics.lines) { _, new in controller.configure(lines: new) }
        .onChange(of: trackKey) { _, _ in controller.resetClock() }
        .task(id: track?.artworkURL) { await loadArtwork() }
    }

    private func loadArtwork() async {
        guard let url = track?.artworkURL else {
            colors.updateArtwork(nil, key: trackKey)
            return
        }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let img = NSImage(data: data) {
            colors.updateArtwork(img, key: trackKey)
        }
    }
}
