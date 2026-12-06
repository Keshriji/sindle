import SwiftUI
import MetalKit

// The eight independently implemented word treatments available in Spindle.
//
// WordShaderSource.swift contains the material and projection math; this view supplies each style's uniforms and
// places surrounding words in the playhead-driven layouts.

enum WordEffect: Int, CaseIterable, Identifiable, Equatable {
    case chrome = 0
    case flythrough = 1
    case tunnel = 2
    case spiral = 3
    case globe = 4
    case zoom = 5
    case waveform = 6
    case collage = 7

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
            let clock = Float((t * 0.12).truncatingRemainder(dividingBy: 2 * Double.pi))
            u.fx = SIMD4<Float>(1.0, clock, 1, 0)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .flythrough:
            // Focus follows the word through the stack: crisp in the centre, softer as it approaches/leaves.
            // Radius breathes slowly so the blurred pass feels like a continuous flight, not a static duplicate.
            let amount = Float(min(1, max(0, pose.defocus)))
            let radius = 12 + 6 * Float(0.5 + 0.5 * sin(t * 0.7))
            u.fx = SIMD4<Float>(amount, radius, 0, 0)
            return [WordQuad(texture: art.texture, uniforms: u)]

        case .tunnel:
            // Keep the word wrapped around the tube while the tube turns slowly beneath the lyric stream.
            let phase = Float((t * 0.16).truncatingRemainder(dividingBy: 2 * Double.pi) + pose.turn * 0.22)
            let zoom = 0.07 + 0.025 * Float(0.5 + 0.5 * sin(t * 0.55))
            u.fx = SIMD4<Float>(max(w / 6, 24), zoom, phase, 0)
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
            // Rotate the shared longitude gently; Globe's neighboring tokens are laid out in bowed rows below.
            let spin = t * 0.42 + pose.turn * 0.35
            u.fx = SIMD4<Float>(Float(sin(spin)), Float(cos(spin)), 0, 0)
            u.stroke = SIMD4<Float>(0, 0.10, 0, 0)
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

/// Shader lyric stage. The playhead drives the word positions; the material shader supplies the per-style
/// surface treatment, while Flythrough and Tunnel also arrange surrounding words into their moving layouts.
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
                    if effect == .globe {
                        Circle()
                            .fill(RadialGradient(colors: [.white.opacity(0.055), .clear],
                                                 center: .center, startRadius: size.height * 0.08,
                                                 endRadius: size.height * 0.24))
                            .overlay {
                                Circle().stroke(
                                    AngularGradient(colors: [.white.opacity(0.12), .white.opacity(0.58),
                                                             .white.opacity(0.18), .white.opacity(0.42),
                                                             .white.opacity(0.12)], center: .center),
                                    lineWidth: max(1, size.height * 0.0025))
                            }
                            .frame(width: min(size.width * 0.92, size.height * 0.48),
                                   height: min(size.width * 0.92, size.height * 0.48))
                            .blendMode(.screen)
                            .allowsHitTesting(false)
                    }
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
        if effect == .flythrough { return flythroughStack(at: pos, current: cur) }
        if effect == .tunnel { return tunnelRing(current: cur) }
        if effect == .globe { return globeRows(current: cur) }

        let since: Double = max(0, pos - words[cur].start)
        var out: [WordOnScreen] = []
        if cur > 0, since < 0.28 {
            let w = words[cur - 1]
            let pose = calm(since: since, out: true)
            out.append(WordOnScreen(w, font: font(w.text), now: pose, past: pose, effect: effect))
        }
        let w = words[cur]
        let now = calm(since: since, out: false)
        let past = calm(since: since - 1.0 / 30, out: false)
        out.append(WordOnScreen(w, font: font(w.text), now: now, past: past, effect: effect))
        return out
    }

    /// Place nearby tokens in three bowed rows so their words read as one curved, rotating globe.
    private func globeRows(current cur: Int) -> [WordOnScreen] {
        let width = Double(size.width)
        let height = Double(size.height)
        return (-7...7).compactMap { offset in
            let index = cur + offset
            guard words.indices.contains(index) else { return nil }
            let row = Int(floor(Double(offset + 2) / 5.0))
            let column = offset - row * 5
            let longitude = Double(column) / 2.6
            let depth = sqrt(max(0, 1 - longitude * longitude))
            let curve = -Double(row) * height * 0.075 * longitude * longitude
            let pose = BloomPose(scale: 0.62 + 0.25 * depth,
                                 turn: longitude * 0.12,
                                 dx: longitude * width * 0.37,
                                 dy: Double(row) * height * 0.09 + curve,
                                 defocus: (1 - depth) * 0.12,
                                 alpha: (row == 0 ? 0.96 : 0.68) * (0.68 + 0.32 * depth))
            let word = words[index]
            let pointSize = min(size.height * 0.064,
                                size.width * 0.12 / (CGFloat(max(word.text.count, 2)) * 0.52))
            return WordOnScreen(word, font: pointSize, now: pose, past: pose, effect: effect)
        }
    }

    /// The reference Flythrough stacks two dim words above the playhead and brings the next word toward
    /// the viewer from below. Interpolating these poses at the audio playhead keeps the movement in time
    /// with the lyric rather than with a free-running animation timer.
    private func flythroughStack(at pos: Double, current cur: Int) -> [WordOnScreen] {
        let h = Double(size.height)
        let since = max(0, pos - words[cur].start)
        let enter = smoothstep(since / 0.20)
        var out: [WordOnScreen] = []

        if cur + 1 < words.count {
            let next = words[cur + 1]
            let until = max(0, next.start - pos)
            let approach = smoothstep(1 - until / 0.65)
            let pose = BloomPose(scale: 1.18 + 0.68 * approach,
                                 dy: h * (0.16 + 0.11 * approach),
                                 defocus: 0.28 + 0.68 * approach,
                                 alpha: 0.48 + 0.42 * approach)
            out.append(WordOnScreen(next, font: font(next.text), now: pose, past: pose, effect: effect))
        }
        if cur >= 2 {
            let w = words[cur - 2]
            let pose = BloomPose(scale: 0.34, dy: -h * 0.205, defocus: 0.48, alpha: 0.34)
            out.append(WordOnScreen(w, font: font(w.text), now: pose, past: pose, effect: effect))
        }
        if cur > 0 {
            let w = words[cur - 1]
            let pose = BloomPose(scale: 0.53, dy: -h * 0.115, defocus: 0.20, alpha: 0.68)
            out.append(WordOnScreen(w, font: font(w.text), now: pose, past: pose, effect: effect))
        }
        let w = words[cur]
        let now = BloomPose(scale: 0.82 + 0.18 * enter,
                            dy: h * 0.035 * (1 - enter),
                            defocus: 0.36 * (1 - enter),
                            alpha: 0.72 + 0.28 * enter)
        let prior = BloomPose(scale: 0.82 + 0.18 * smoothstep(max(0, since - 1.0 / 30) / 0.20),
                              dy: h * 0.035 * (1 - smoothstep(max(0, since - 1.0 / 30) / 0.20)),
                              defocus: 0.36 * (1 - smoothstep(max(0, since - 1.0 / 30) / 0.20)),
                              alpha: now.alpha)
        out.append(WordOnScreen(w, font: font(w.text), now: now, past: prior, effect: effect))
        return out
    }

    /// Tunnel lyrics ride a receding oval: the active word sits at the near rim while adjacent words
    /// curve away on either side. The shader bends each glyph around the tube as the ring turns.
    private func tunnelRing(current cur: Int) -> [WordOnScreen] {
        let order = [-3, 3, -2, 2, -1, 1, 0]    // draw distant words first, playhead last
        return order.compactMap { d in
            let index = cur + d
            guard words.indices.contains(index) else { return nil }
            let angle = Double(d) * 0.52
            let depth = max(0, cos(angle))
            let pose = BloomPose(scale: 0.70 + 0.56 * depth,
                                 turn: -angle * 0.42,
                                 dx: sin(angle) * Double(size.width) * 0.28,
                                 dy: (0.17 - (1 - cos(angle)) * 0.20) * Double(size.height),
                                 defocus: (1 - depth) * 6,
                                 alpha: 0.50 + 0.48 * depth)
            let w = words[index]
            return WordOnScreen(w, font: font(w.text), now: pose, past: pose, effect: effect)
        }
    }

    private func smoothstep(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }

    /// A plain fade in and out for effects whose own shader provides the movement.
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
