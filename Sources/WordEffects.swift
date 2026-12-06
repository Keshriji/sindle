import SwiftUI
import MetalKit

// The eight effects in Needle's word shader.
//
// The fragment maths lives in WordShaderSource.swift. This file only decides, per effect, which uniforms to fill
// (`fx`, `barInk`, `barText`, `stroke`, ...) — the same job Needle's Swift does before a draw. The shader is an
// exact transcription; the driver curves here are approximations (Needle's per-effect builders are not yet recovered).

enum WordEffect: Int, CaseIterable, Identifiable, Equatable {
    case chrome = 2
    case flythrough = 6
    case tunnel = 11
    case spiral = 12
    case globe = 13
    case zoom = 15
    case waveform = 19
    case collage = 20

    var id: Int { rawValue }

    /// Stable Settings/Lyrics selection, separate from the shader's internal effect identifier.
    /// Styles 0–5 are the original SwiftUI looks; these shader styles occupy 6–13.
    var lyricStyle: Int { 6 + (Self.allCases.firstIndex(of: self) ?? 0) }

    static func fromLyricStyle(_ style: Int) -> Self? {
        let index = style - 6
        guard Self.allCases.indices.contains(index) else { return nil }
        return Self.allCases[index]
    }

    var title: String {
        switch self {
        case .chrome: return "Chrome"
        case .flythrough: return "Flythrough"
        case .tunnel: return "Tunnel"
        case .spiral: return "Spiral"
        case .globe: return "Globe"
        case .zoom: return "Zoom"
        case .waveform: return "Waveform"
        case .collage: return "Collage"
        }
    }

    var caption: String {
        switch self {
        case .chrome: return "Liquid metal that mirrors the room"
        case .flythrough: return "The word, soft and flying past"
        case .tunnel: return "Words wound round a tunnel"
        case .spiral: return "A ribbon of words turning out"
        case .globe: return "The word painted on a turning globe"
        case .zoom: return "One huge word rushing in from the back"
        case .waveform: return "The word riding a wave"
        case .collage: return "Torn paper with the word on it"
        }
    }

    /// The quads this effect wants for one word: the word itself, plus anything the fragment draws with it.
    func quads(base: WordUniforms, art: WordRenderer.Entry, pose: BloomPose, scale: Float) -> [WordQuad] {
        let t = Date().timeIntervalSinceReferenceDate
        let w = base.halfSize.x * 2, h = base.halfSize.y * 2
        var u = base
        u.effect = SIMD4<Float>(Float(rawValue), Float(t), 0, 0)

        switch self {
        case .zoom:
            // fx.xy = grow (zoom amount), fx.zw = offset; barInk.x = defocus (blur radius).
            // Without these the shader's travel test fails and it returns the original (no effect).
            u.fx = SIMD4<Float>(0.5, 0.3, 0.2, 0.1)
            u.barInk = SIMD4<Float>(0.8, u.barInk.y, u.barInk.z, u.barInk.w)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .chrome:
            // tall: how deep the metal is, clock: the turning, lit: being sung, dark: the studio at night
            u.fx = SIMD4<Float>(1.0, Float(t * 0.12), 1, 0)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .flythrough:
            // amount: how soft it flies, radius: how wide the five taps spread, in texels
            let amount = 0.80 + 0.14 * Float(sin(t * 0.9))
            let radius = 13 + 5 * Float(0.5 + 0.5 * sin(t * 0.7))
            u.fx = SIMD4<Float>(amount, radius, 0, 0)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .tunnel:
            // the wall's radius (about a sixth of the word, so half the tunnel shows), down it, round it
            u.fx = SIMD4<Float>(max(w / 6, 24), 0.09, 0.03, 0)
            return [WordQuad(texture: art.texture, uniforms: u)]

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
            var word = u
            word.effect = SIMD4<Float>(0, 0, 0, 0)
            word.misc = SIMD4<Float>(base.misc.x, base.misc.y * 0.92, 0, 0)
            return [WordQuad(texture: art.texture, uniforms: ring),
                    WordQuad(texture: art.texture, uniforms: word)]

        case .globe:
            // full sphere visible: uv runs -1..1 centred on the front pole
            let side = min(base.viewport.x, base.viewport.y) * 0.45
            u.halfSize = SIMD2<Float>(side, side)
            u.center = SIMD2<Float>(base.viewport.x * 0.5, base.viewport.y * 0.5)
            u.uvRect = SIMD4<Float>(-1, -1, 1, 1)
            let spin = Float(t * 0.23)
            u.barInk = SIMD4<Float>(0, 1, 0, 0)
            u.barText = SIMD4<Float>(0.3, 0.6, 2.0, 0)   // longitude step, latitude step, eye
            u.fx = SIMD4<Float>(0, 0, 1, 0)                  // place (camera), map the word
            u.stroke = SIMD4<Float>(0, 0.10, 0, Float(spin) * 0.15)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .waveform:
            // the wave's three amplitudes ride `fx`, the bend its fourth; barText.y is where the bend is zero
            let amp = 0.5 + 0.5 * sin(t * 0.5)
            u.fx = SIMD4<Float>(5 + 3 * Float(amp), 4, 2, 6.0)
            u.barInk = SIMD4<Float>(Float(t * 0.6), Float(t * 0.9), Float(t * 1.3), 0)
            u.barText = SIMD4<Float>(0, base.center.x, 0, 0)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .collage:
            // a torn scrap of paper the size of the word, a shadow under it, and the word cut into it
            u.misc = SIMD4<Float>(0.55, base.misc.y, 1, 0)          // bar: draw the paper
            u.barInk = SIMD4<Float>(0.10, 0.095, 0.085, 0)          // the paper's colour
            u.fx = SIMD4<Float>(w * 0.49, h * 0.52, 9 * scale, 9 * scale)
            u.stroke = SIMD4<Float>(0, 6, 0, 3.7)                   // glow: the cast's blur, stroke: the seed
            return [WordQuad(texture: art.texture, uniforms: u)]
        }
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

    @State private var words: [BloomWord]

    init(effect: WordEffect, lines: [LyricLine], livePosition: @escaping () -> Double,
         size: CGSize, colourFor: @escaping (Int) -> Color) {
        self.effect = effect
        self.lines = lines
        self.livePosition = livePosition
        self.size = size
        self.colourFor = colourFor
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

    private func onScreen() -> [WordOnScreen] {
        let pos: Double = livePosition()
        let cur: Int = BloomWords.current(words, at: pos)
        guard cur >= 0 else { return [] }
        let since: Double = max(0, pos - words[cur].start)
        var out: [WordOnScreen] = []
        if cur > 0, since < 0.28 {
            let w = words[cur - 1]
            out.append(WordOnScreen(w, font: font(w.text), now: calm(since: since, out: true),
                                   past: calm(since: since, out: true), effect: effect))
        }
        let w = words[cur]
        out.append(WordOnScreen(w, font: font(w.text), now: calm(since: since, out: false),
                               past: calm(since: since - 1.0 / 30, out: false), effect: effect))
        return out
    }

    /// A plain fade in and out: these effects do their own moving, so the word only has to arrive.
    private func calm(since: Double, out: Bool) -> BloomPose {
        let k: Double = out ? max(0, 1 - since / 0.28) : min(1, since / 0.22)
        return BloomPose(scale: 1, turn: 0, lean: 0, dx: 0, dy: 0, defocus: 0,
                         alpha: 0.92 * pow(k, out ? 1.4 : 1))
    }

    /// As wide as the room allows without the last letter being cut off, and never enormous.
    private func font(_ text: String) -> CGFloat {
        let chars: CGFloat = CGFloat(max(text.count, 2))
        return min(size.height * 0.18, size.width * 0.92 / (chars * 0.52))
    }
}
