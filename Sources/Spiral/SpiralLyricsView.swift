import SwiftUI
import AppKit
import QuartzCore
import Metal

// Spiral: lock-screen lyric style 9. The words travel on a ring in 3D. The word being sung is huge at the bottom,
// bent along the ring; the words still to come curl away round a smaller ring above it, smaller and fainter the
// further they are, and each one is turned to follow the circle.
//
//   LyricsTimelineEngine      which word is being sung (shared with Chrome; pure logic)
//   SpiralOrbitEngine         the geometry: rings, sides, angles
//   DynamicTextScaler         size, brightness, blur and thickness by position
//   WordPerspectiveEngine     one word's complete pose
//   OrbitalMotionAnimator     the spring that carries the whole orbit forward, and the motion blur from its speed
//   OrbitalWordRenderer       Metal: word textures, pipelines, drawing
//   DepthBlurShader           the shaders: bend, motion blur, depth blur, thickness, glow
//   SpiralDisplayFrame        the thin glowing display outline
//   SpiralStageController     (below) calls them in order once a frame
//
// The playback clock is the player's own position (lockLivePos), as in every other lyric style. Pause, resume, seek
// and track changes are detected by ChromePlayhead from that number. Words are never hardcoded: they all come from the
// track's lyrics.

// MARK: - the controller

final class SpiralStageController {
    let timeline = LyricsTimelineEngine()
    let playhead = ChromePlayhead()
    let orbit = SpiralOrbitEngine()
    let perspective: WordPerspectiveEngine
    let animator = OrbitalMotionAnimator()

    var position: () -> Double = { 0 }
    var playing: () -> Bool = { false }
    var size: CGSize = .zero
    var scale: CGFloat = 2
    weak var layer: CAMetalLayer?

    private var widths: [String: CGFloat] = [:]

    init() {
        perspective = WordPerspectiveEngine(orbit: orbit)
    }

    func configure(lines: [LyricLine]) {
        timeline.configure(lines: lines)
        playhead.reset()
        animator.snap(to: -1)
    }

    func resetClock() {
        playhead.reset()
        animator.snap(to: -1)
    }

    private func widthEm(_ text: String) -> CGFloat {
        if let w = widths[text] { return w }
        let w: CGFloat = OrbitalTypeface.advanceEm(text)
        if widths.count > 600 { widths.removeAll() }
        widths[text] = w
        return w
    }

    /// One frame: read the clock, advance the engines, draw.
    func tick(wall: Double) {
        guard let layer = layer, let renderer = OrbitalWordRenderer.shared, size.width > 8, size.height > 8 else { return }
        let blurGain: Double = SettingsStore.shared.spiralBlur

        let clock = playhead.update(raw: position(), playing: playing(), wall: wall)
        let words: [ChromeWord] = timeline.words
        orbit.resize(size)

        if words.isEmpty {
            renderer.render(SpiralFrame(words: [], geometry: orbit.geometry, scale: scale, ring: 1), into: layer)
            return
        }

        let state: ChromeTimelineState = timeline.state(at: clock.position + animator.leadTime)
        let target: Int = state.current ?? -1
        animator.update(target: target, gap: target >= 0 ? timeline.gapBefore(target) : 1, event: clock.event, wall: wall)

        // keep the words about to be needed rasterised (cached, so this is a lookup after the first time)
        let from: Int = max(0, target - 1)
        let to: Int = min(words.count - 1, target + 6)
        if from <= to {
            for i in from...to { _ = renderer.glyph(words[i].text) }
        }

        let poses: [OrbitalPose] = animator.poses(perspective: perspective, count: words.count,
                                                  widthEm: { self.widthEm(words[$0].text) },
                                                  resting: state.resting ? state.restAmount : 0, blurGain: blurGain)
        var drawn: [SpiralDrawWord] = []
        drawn.reserveCapacity(poses.count)
        for pose in poses where pose.index >= 0 && pose.index < words.count {
            drawn.append(SpiralDrawWord(text: words[pose.index].text, pose: pose))
        }
        renderer.render(SpiralFrame(words: drawn, geometry: orbit.geometry, scale: scale, ring: Float(animator.calm)), into: layer)
    }
}

// MARK: - the surface

/// A view whose layer is a CAMetalLayer, redrawn from a plain timer (SwiftUI timelines and display links can stall in a
/// window moved into the lock-screen layer; a timer in the common run-loop mode keeps going). It draws only while the
/// view is in a visible window, so a hidden or minimised stage costs nothing.
final class SpiralMetalView: NSView {
    let controller: SpiralStageController
    private let metalLayer: CAMetalLayer = CAMetalLayer()
    private var timer: Timer?

    init(controller: SpiralStageController) {
        self.controller = controller
        super.init(frame: .zero)
        metalLayer.device = OrbitalWordRenderer.shared?.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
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

struct SpiralMetalSurface: NSViewRepresentable {
    let controller: SpiralStageController
    let position: () -> Double
    let playing: () -> Bool

    func makeNSView(context: Context) -> SpiralMetalView {
        let v = SpiralMetalView(controller: controller)
        controller.position = position
        controller.playing = playing
        return v
    }

    func updateNSView(_ view: SpiralMetalView, context: Context) {
        controller.position = position
        controller.playing = playing
    }

    static func dismantleNSView(_ view: SpiralMetalView, coordinator: ()) {
        view.stop()
    }
}

// MARK: - the view the lock screen uses

struct SpiralLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    var showFrame: Bool = true
    @State private var controller = SpiralStageController()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        ZStack {
            SpiralMetalSurface(controller: controller,
                               position: { lockLivePos(track) },
                               playing: { track?.isPlaying ?? false })
            if lyrics.lines.isEmpty {
                Text("No synced lyrics found")
                    .font(.system(size: size.height * 0.032, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
                    .offset(y: size.height * 0.22)
            }
            if showFrame { SpiralDisplayFrame(size: size) }
        }
        .frame(width: size.width, height: size.height)
        .onAppear { controller.configure(lines: lyrics.lines) }
        .onChange(of: lyrics.lines) { _, new in controller.configure(lines: new) }
        .onChange(of: trackKey) { _, _ in controller.resetClock() }
    }
}
