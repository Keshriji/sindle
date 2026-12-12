import SwiftUI
import MetalKit

// The eight effects in Needle's word shader.
//
// The fragment maths lives in WordShaderSource.swift. This file only decides, per effect, which uniforms to fill
// (`fx`, `barInk`, `barText`, `stroke`, ...) — the same job Needle's Swift does before a draw. The shader is an
// exact transcription; the driver curves here are approximations (Needle's per-effect builders are not yet recovered).

enum WordEffect: Int {
    case chrome = 2
    case flythrough = 6
    case tunnel = 11
    case spiral = 12
    case globe = 13
    case zoom = 15
    case waveform = 19
    case collage = 20

    /// The quads this effect wants for one word: the word itself, plus anything the fragment draws behind it.
    func quads(base: WordUniforms, art: WordRenderer.Entry, scale: Float) -> [WordQuad] {
        let t = Date.timeIntervalSinceReferenceDate
        let w = base.halfSize.x * 2, h = base.halfSize.y * 2
        var u = base
        u.effect = SIMD4<Float>(Float(rawValue), Float(t), 0, 0)
        var behind: [WordQuad] = []

        switch self {
        case .zoom:
            // the word's own travel rides `fx`, its defocus `barInk.x`; without them the shader draws it plain
            u.fx = SIMD4<Float>(0.5, 0.3, 0.2, 0.1)
            u.barInk.x = 0.8

        case .chrome:
            // tall: how deep the metal is, clock: the turning, lit: being sung, dark: the studio at night
            u.fx = SIMD4<Float>(1.0, Float(t * 0.12), 1, 0)

        case .flythrough:
            // amount: how soft it flies, radius: how wide the five taps spread, in texels
            u.fx = SIMD4<Float>(0.80 + 0.14 * Float(sin(t * 0.9)),
                                13 + 5 * Float(0.5 + 0.5 * sin(t * 0.7)), 0, 0)

        case .tunnel:
            // the wall's radius (a third of the word, so half the tunnel shows), down it, round it
            u.fx = SIMD4<Float>(max(w / 3, 60), 0.8, 0.5, 0)

        case .spiral:
            // the ribbon is drawn by the effect itself, on a quad over the whole screen; the word sits inside
            var ring = u
            ring.halfSize = SIMD2<Float>(base.viewport.x * 0.46, base.viewport.y * 0.46)
            ring.center = SIMD2<Float>(base.viewport.x * 0.5, base.viewport.y * 0.5)
            ring.barInk = SIMD4<Float>(base.viewport.y * 0.10, base.viewport.y * 0.13, Float(t * 0.2), 0)
            ring.barText = SIMD4<Float>(base.viewport.y * 0.035, base.viewport.y * 0.045, 3.0, 0)
            ring.fx = SIMD4<Float>(2.5, 0, Float(t * 0.45), 2.4)
            ring.stroke = SIMD4<Float>(0, 2.5, 0, 6.0)
            ring.misc = SIMD4<Float>(0.55, base.misc.y * 0.85, 0, 0)
            behind = [WordQuad(texture: art.texture, uniforms: ring)]
            u.effect = .zero                                     // and the word itself, plain, on top of it
            u.misc = SIMD4<Float>(base.misc.x, base.misc.y * 0.92, 0, 0)

        case .globe:
            // a full sphere, its front pole facing us: uv runs -1..1 from the middle
            let side = min(base.viewport.x, base.viewport.y) * 0.45
            u.halfSize = SIMD2<Float>(side, side)
            u.center = SIMD2<Float>(base.viewport.x * 0.5, base.viewport.y * 0.5)
            u.uvRect = SIMD4<Float>(-1, -1, 1, 1)
            u.barInk = SIMD4<Float>(0, 1, 0, 0)                  // the axis, through the poles
            u.barText = SIMD4<Float>(0.3, 0.6, 2.0, 0)           // longitude step, latitude step, eye
            u.fx = SIMD4<Float>(0, 0, 1, 0)                      // place: the front pole
            u.misc = SIMD4<Float>(0.55, base.misc.y, 0, 0)
            u.stroke = SIMD4<Float>(0, 0.10, 0, Float(t * 0.23) * 0.15)   // stroke: the spin

        case .waveform:
            // the wave's three amplitudes ride `fx`, the bend its fourth; barText.y is where the bend is zero
            u.fx = SIMD4<Float>(Float(5 + 3 * (0.5 + 0.5 * sin(t * 0.5))), 4, 2, 6.0)
            u.barInk = SIMD4<Float>(Float(t * 0.6), Float(t * 0.9), Float(t * 1.3), 0)
            u.barText = SIMD4<Float>(0, base.center.x, 0, 0)

        case .collage:
            // a torn scrap of paper the size of the word, a shadow under it, and the word cut into it
            u.misc = SIMD4<Float>(0.55, base.misc.y, 1, 0)          // bar: draw the paper
            u.barInk = SIMD4<Float>(0.10, 0.095, 0.085, 0)          // the paper's colour
            u.fx = SIMD4<Float>(w * 0.49, h * 0.52, 9 * scale, 9 * scale)
            u.stroke = SIMD4<Float>(0, 6, 0, 3.7)                   // glow: the cast's blur, stroke: the seed
        }

        return behind + [WordQuad(texture: art.texture, uniforms: u)]
    }
}

// MARK: - a stage for the effects that are not the zoom

/// The word for styles that show a shader effect of their own: it comes and goes with a short fade, and its
/// effect does the moving.
struct EffectWordStage: View {
    let effect: WordEffect
    let lines: [LyricLine]
    let livePosition: () -> Double
    let size: CGSize
    let colourFor: (Int) -> Color
    @ObservedObject var audio: AudioLevel

    @State private var words: [BloomWord]

    init(effect: WordEffect, lines: [LyricLine], livePosition: @escaping () -> Double,
         size: CGSize, colourFor: @escaping (Int) -> Color, audio: AudioLevel) {
        self.effect = effect
        self.lines = lines
        self.livePosition = livePosition
        self.size = size
        self.colourFor = colourFor
        self.audio = audio
        _words = State(initialValue: BloomWords.build(lines))
    }

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { _ in
            let cur: Int = BloomWords.current(words, at: livePosition())
            ZStack {
                if words.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.032, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else if cur >= 0 {
                    MetalWords(size: size, colourFor: colourFor, words: onScreen)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .onChange(of: lines) { _, new in words = BloomWords.build(new) }
    }

    /// The word being sung, and the one leaving while it goes.
    ///
    /// The first quarter second of each line is drawn nine times, each sample a little further back in time and
    /// faded, which is the short smear Needle's `LyricsEngine.render` puts on a line as it arrives: nine layout
    /// passes 0.03 s apart (0.05 s on style 2), every one of them at 0.283 of full weight. After that window a
    /// line is a single pass at full weight.
    private func onScreen() -> [WordOnScreen] {
        let pos: Double = livePosition()
        let cur: Int = BloomWords.current(words, at: pos)
        guard cur >= 0 else { return [] }

        // Needle runs the smear on a word as it starts: `render` asks for nine samples while the word is
        // younger than 0.26 s, and `draws` builds each from `1 - since / 0.1`.
        let sinceWord: Double = max(0, pos - words[cur].start)
        let entering: Bool = sinceWord < 0.26
        let samples: Int = entering ? 9 : 1
        let lead: Double = 0.03
        let driftStep: Double = lead / Double(samples)

        var out: [WordOnScreen] = []
        for i in 0..<samples {
            let when: Double = pos - driftStep * Double(i)
            let at: Int = BloomWords.current(words, at: when)
            guard at >= 0 else { continue }
            let since: Double = max(0, when - words[at].start)
            // the leaving word only once, on the newest sample
            if i == 0, at > 0, since < 0.28 {
                let gone = words[at - 1]
                var pose = calm(since: since, out: true)
                pose.alpha *= Double(Self.trailWeight)
                out.append(WordOnScreen(gone, font: font(gone.text), now: pose, past: pose, effect: effect))
            }
            let w = words[at]
            // how fully Needle says this word is on screen (`WordClock.shown`), and its 0.1 s arrival
            let shown: Double = BloomWords.shown(words, at: when, at)
            let arrival: Double = min(1, max(0, since / 0.1))
            guard shown > 0.002, arrival > 0.002 else { continue }
            var pose = calm(since: since, out: false)
            pose.alpha *= Double(Self.trailWeight) * shown * arrival
            out.append(WordOnScreen(w, font: font(w.text), now: pose,
                                    past: calm(since: since - 1.0 / 30, out: false), effect: effect))
        }
        return out
    }

    /// What each of the entering samples is worth: 0.28315 in the binary (`0x3e90f644`), one full word otherwise.
    private static let trailWeight: Float = 0x1.90f644p-2

    /// A plain fade in and out: these effects do their own moving, so the word only has to arrive.
    private func calm(since: Double, out: Bool) -> BloomPose {
        let k: Double = out ? max(0, 1 - since / 0.28) : min(1, since / 0.22)
        let level: Double = Double(audio.level)
        return BloomPose(scale: 1, turn: 0, lean: 0, dx: 0, dy: 0, defocus: 0,
                         alpha: (0.92 * pow(k, out ? 1.4 : 1)) * (0.75 + 0.25 * level))
    }

    /// As big as Needle's `layoutZoom` allows: a quarter of the screen tall, and 0.78 of its width for the
    /// word's own run, whichever is smaller. (The binary holds those two numbers: `height * 0.25`, and
    /// `width * 0.78` over the word's width at size one.)
    private func font(_ text: String) -> CGFloat {
        let chars: CGFloat = CGFloat(max(text.count, 2))
        return min(size.height * 0.25, size.width * 0.78 / (chars * 0.52))
    }
}
