import SwiftUI
import AppKit
import QuartzCore
import Metal

// Chrome: lock-screen lyric style 8. Big inflated liquid-chrome words, one at a time, with the word before and the
// word after small above and below it.
//
//   LyricsTimelineEngine      which word is being sung (pure logic, no drawing)
//   LyricsLayoutEngine        where the three places are and how big a word is in each
//   WordTransitionAnimator    the spring that moves words between the places, and the letter shake
//   ChromeReflectionAnimator  the moving light on the metal and the rare glints
//   ChromeWordRenderer        Metal: glyph textures, pipelines, drawing
//   ChromeMaterialShader      the chrome itself
//   ChromeStageController     (below) calls them in order once a frame
//
// The playback clock is the player's own position (lockLivePos: the last reading plus the time since, plus the timing
// offset from Settings), the same source every other lyric style uses. Pause, resume, seek and track changes are
// detected by ChromePlayhead from that number.

// MARK: - the controller

final class ChromeStageController {
    let timeline = LyricsTimelineEngine()
    let playhead = ChromePlayhead()
    let layout = LyricsLayoutEngine()
    let animator = WordTransitionAnimator()
    let reflections = ChromeReflectionAnimator()

    var position: () -> Double = { 0 }
    var playing: () -> Bool = { false }
    var colourFor: (Int) -> Color = { _ in Color(white: 0.95) }
    var size: CGSize = .zero
    var scale: CGFloat = 2
    weak var layer: CAMetalLayer?

    private var widths: [String: CGFloat] = [:]
    private var widthFace: Int = -1

    func configure(lines: [LyricLine]) {
        timeline.configure(lines: lines)
        playhead.reset()
        widths.removeAll()
    }

    func resetClock() { playhead.reset() }

    private func widthEm(_ text: String, face: Int) -> CGFloat {
        if face != widthFace {
            widths.removeAll()
            widthFace = face
        }
        if let w = widths[text] { return w }
        let w: CGFloat = ChromeTypeface.advanceEm(text, face: face)
        widths[text] = w
        return w
    }

    private func tintFor(_ colour: Color) -> SIMD4<Float> {
        let ns: NSColor = NSColor(colour).usingColorSpace(.sRGB) ?? NSColor.white
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.12 { return SIMD4<Float>(1, 1, 1, 0) }           // white: plain silver
        return SIMD4<Float>(Float(ns.redComponent), Float(ns.greenComponent), Float(ns.blueComponent), Float(min(0.85, s * 1.1)))
    }

    /// One frame: read the clock, advance the engines, draw.
    func tick(wall: Double) {
        guard let layer = layer, let renderer = ChromeWordRenderer.shared, size.width > 8, size.height > 8 else { return }
        let settings: SettingsStore = SettingsStore.shared
        let face: Int = settings.chromeFace
        let shake: Double = settings.chromeShake
        let shine: Double = settings.chromeShine
        let sparkles: Double = settings.chromeSparkles

        let clock = playhead.update(raw: position(), playing: playing(), wall: wall)
        let words: [ChromeWord] = timeline.words
        layout.resize(size)

        if words.isEmpty {
            renderer.render(ChromeFrame(words: [], size: size, scale: scale), face: face, into: layer)
            return
        }

        let state: ChromeTimelineState = timeline.state(at: clock.position + animator.leadTime)
        let target: Int = state.current ?? -1
        animator.update(target: target, gap: target >= 0 ? timeline.gapBefore(target) : 1, event: clock.event, wall: wall)

        // build the textures for the words about to be needed
        let from: Int = max(0, target - 1)
        let to: Int = min(words.count - 1, target + 5)
        if from <= to {
            for i in from...to { _ = renderer.entry(words[i].text, face: face) }
        }

        let poses: [ChromePose] = animator.poses(layout: layout, count: words.count,
                                                 widthEm: { self.widthEm(words[$0].text, face: face) }, wall: wall,
                                                 resting: state.resting ? state.restAmount : 0, echoes: true)
        var drawn: [ChromeDrawWord] = []
        for pose in poses {
            let word: ChromeWord = words[pose.wordIndex]
            guard let entry = renderer.entry(word.text, face: face) else { continue }
            var reflection: ChromeReflection = reflections.reflection(
                wordKey: word.id, wall: wall, sinceLand: pose.sinceLand, d: pose.d, candidates: entry.field.sparkles,
                shine: shine, sparkleRate: sparkles, pulse: word.trigger == .pulse)
            if pose.echo > 0 { reflection.sparkles = [] }
            let dim: Float = pose.slot.dim
            let seed: Int = word.id * 7 + 1
            let active: Double = pose.echo > 0 ? 0 : (abs(pose.d) < 0.5 ? 1 : 0.2)
            let sinceLand: Double = pose.sinceLand
            let em: CGFloat = pose.slot.em
            let animator: WordTransitionAnimator = self.animator
            drawn.append(ChromeDrawWord(
                text: word.text, key: word.id,
                centerX: size.width / 2, centerY: pose.slot.y, em: em,
                alpha: pose.slot.alpha, dim: dim, tint: tintFor(colourFor(word.id)),
                depth: 0.012 * (1 - dim), bloom: 1 - dim * 0.5, curvature: 1,
                reflection: reflection,
                letters: { i in
                    animator.letterMotion(seed: seed, letter: i, sinceLand: sinceLand, wall: wall, amount: shake, em: em, active: active)
                }))
        }
        renderer.render(ChromeFrame(words: drawn, size: size, scale: scale), face: face, into: layer)
    }
}

// MARK: - the surface

/// A view whose layer is a CAMetalLayer, redrawn from a plain timer. SwiftUI's own timelines (and a display link) can
/// stall for a window moved into the lock-screen layer; a timer in the common run-loop mode keeps going.
final class ChromeMetalView: NSView {
    let controller: ChromeStageController
    private let metalLayer: CAMetalLayer = CAMetalLayer()
    private var timer: Timer?

    init(controller: ChromeStageController) {
        self.controller = controller
        super.init(frame: .zero)
        metalLayer.device = ChromeWordRenderer.shared?.device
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
            self?.controller.tick(wall: CACurrentMediaTime())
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

struct ChromeMetalSurface: NSViewRepresentable {
    let controller: ChromeStageController
    let position: () -> Double
    let playing: () -> Bool
    let colourFor: (Int) -> Color

    func makeNSView(context: Context) -> ChromeMetalView {
        let v = ChromeMetalView(controller: controller)
        controller.position = position
        controller.playing = playing
        controller.colourFor = colourFor
        return v
    }

    func updateNSView(_ view: ChromeMetalView, context: Context) {
        controller.position = position
        controller.playing = playing
        controller.colourFor = colourFor
    }

    static func dismantleNSView(_ view: ChromeMetalView, coordinator: ()) {
        view.stop()
    }
}

// MARK: - the view the lock screen uses

struct ChromeLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @State private var controller = ChromeStageController()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        ZStack {
            ChromeMetalSurface(controller: controller,
                               position: { lockLivePos(track) },
                               playing: { track?.isPlaying ?? false },
                               colourFor: colourFor)
            if lyrics.lines.isEmpty {
                Text("No synced lyrics found")
                    .font(.system(size: size.height * 0.04, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear { controller.configure(lines: lyrics.lines) }
        .onChange(of: lyrics.lines) { _, new in controller.configure(lines: new) }
        .onChange(of: trackKey) { _, _ in controller.resetClock() }
    }
}

// MARK: - the backdrop

/// Extremely dark navy, with a faint cool light behind the word that breathes with the music, so the chrome has
/// something to stand against. The cover stays out of it: the metal is the picture.
struct ChromeBackdrop: View {
    let url: URL?
    let audio: AudioLevel

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 20.0) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let level: Double = live ? audio.level : 0.3 + 0.1 * sin(t * 1.1)
                ZStack {
                    LinearGradient(colors: [Color(red: 0.012, green: 0.014, blue: 0.034), Color(red: 0.02, green: 0.024, blue: 0.058)],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [Color(red: 0.30, green: 0.38, blue: 0.62).opacity(0.05 + 0.07 * level), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.55), startRadius: 0, endRadius: g.size.width * 0.5)
                    RadialGradient(colors: [.clear, Color.black.opacity(0.55)], center: .center,
                                   startRadius: g.size.height * 0.35, endRadius: g.size.height * 0.85)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
    }
}
