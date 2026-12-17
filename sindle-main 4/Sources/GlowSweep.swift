import SwiftUI
import AppKit

/// "Sweep": the rim glow from the reference recording, measured frame by frame.
///
/// What the reference does (30 fps, 14 s, measured, not guessed):
///  - A neon line sits on the very edge of the screen and follows the notch cut-out (a thin line round the notch, bloom on the screen side).
///  - Only part of the rim is lit: one bright arc about half the perimeter long. The rest is dark.
///  - The arc travels round the screen counter-clockwise, about 0.21 turns a second (one lap in roughly 4.7 s), at a steady speed.
///  - Its two ends are ragged and wander a little; the brightness inside it ripples between about 55 % and 100 %, and the ripples
///    travel with the arc.
///  - Colour is electric blue, drifting to cyan on one side and to indigo-violet on the other, fixed to the screen, not to the arc.
///  - Profile across the line: a solid core about 8 pt, then a bloom falling off over roughly 60 pt (79 % at 12 pt, 40 % at 20 pt,
///    20 % at 32 pt, 8 % at 58 pt).
/// Here the beat adds to this: the core brightens, the bloom and thickness swell and the arc stretches a little, with a quick attack and a
/// slow decay, so it follows the music instead of looping. The colour comes from the album cover (or your own colour).
struct GlowSweep: View {
    let colour: Color                 // album colour, custom colour or rainbow, chosen by the caller
    let k: Double                     // raw beat energy 0...1 from the audio meter (or the steady pulse)
    let t: Double                     // seconds
    let thick: CGFloat                // settings thickness; 1.2 is the default and matches the reference
    var spread: CGFloat = 1           // settings softness; 1 is the default
    var intensity: Double = 1
    var onLight = false

    @State private var env = SweepEnvelope()

    private var notchW: CGFloat {
        guard let screen = NSScreen.main, screen.auxiliaryTopLeftArea != nil else { return 0 }
        return IslandPanel.notchWidth
    }
    private var notchD: CGFloat { NSScreen.main?.safeAreaInsets.top ?? 0 }

    // Measured in the reference.
    private let revsPerSecond = 0.214                 // counter-clockwise
    private let halfArc = 0.245                       // of a lap, each side of the arc's centre
    private let edgeRamp = 0.040
    /// Brightness across the line, measured in the reference: (points in from the edge, share of full brightness).
    private static let profile: [(r: Double, v: Double)] = [
        (0, 1), (8, 1), (12, 0.79), (16, 0.56), (20, 0.40), (24, 0.31), (32, 0.20), (40, 0.145), (48, 0.10), (58, 0.08), (64, 0)
    ]
    private static func target(_ r: Double) -> Double {
        for i in 1..<profile.count where r <= profile[i].r {
            let a = profile[i - 1], b = profile[i]
            return a.v + (b.v - a.v) * (r - a.r) / (b.r - a.r)
        }
        return 0
    }
    /// Fourteen stacked strokes (depth into the screen in points, opacity). Stacked with normal compositing they reproduce the
    /// measured profile, and there are enough of them that no step shows between layers.
    private static let layers: [(depth: CGFloat, share: Double)] = {
        let d: [Double] = [6, 9, 12, 15, 18, 21, 24, 28, 32, 37, 42, 48, 55, 64]
        var out = [(depth: CGFloat, share: Double)](repeating: (0, 0), count: d.count)
        var keep = 1.0                                   // transparency already built up by the layers further out
        for j in stride(from: d.count - 1, through: 0, by: -1) {
            let lo = j == 0 ? 0.0 : d[j - 1]
            let want = 1 - GlowSweep.target((lo + d[j]) / 2)       // transparency this band should end with
            // Once the layers further out are fully opaque (the core), the inner ones add nothing.
            let a = keep < 0.000_001 ? 0 : max(0, min(1, 1 - want / keep))
            out[j] = (CGFloat(d[j]), a)
            keep = min(keep, want)
        }
        return out
    }()

    var body: some View {
        let beat = env.step(k: k, t: t)
        let scale = thick / 1.2
        let swell = 1 + 0.30 * beat                    // thickness grows a little on the beat
        let shape = ScreenOutline(notchWidth: notchW, notchDepth: notchD, corner: 12)
        let palette = Self.palette(from: colour, onLight: onLight)

        let centre = Self.wrap(0.0 - revsPerSecond * t + 0.62)         // starts bottom-left, travels counter-clockwise
        let mask = AngularGradient(gradient: Gradient(stops: maskStops(centre: centre, beat: beat)),
                                   center: .center, angle: .degrees(0))
        let ink = AngularGradient(gradient: Gradient(stops: palette), center: .center, angle: .degrees(0))

        Group {
            ZStack {
                ForEach(0..<Self.layers.count, id: \.self) { i in
                    shape.stroke(ink,
                                 style: StrokeStyle(lineWidth: Self.layers[i].depth * 2 * scale * spread * CGFloat(swell), lineCap: .round, lineJoin: .round))
                        .opacity(min(1, Self.layers[i].share * (Self.layers[i].share > 0.98 ? 0.96 : (0.95 + 0.25 * beat))))     // the bloom swells on the beat, the core is already full
                }
            }
            .drawingGroup()                             // the bloom is flattened once on the GPU, then masked
            .blur(radius: 1.2)                          // takes the last trace of stepping out of the falloff
            .mask(Rectangle().fill(mask))
        }
        .blendMode(onLight ? .normal : .plusLighter)
        .opacity(min(1, intensity))
        .allowsHitTesting(false)
    }

    // MARK: the lit arc

    /// Brightness (0...1) around the screen, 96 samples. Position 0 is 3 o'clock and the lap runs clockwise (SwiftUI's angular gradient).
    private func maskStops(centre: Double, beat: Double) -> [Gradient.Stop] {
        let n = 96
        var stops: [Gradient.Stop] = []
        stops.reserveCapacity(n + 1)
        for i in 0...n {
            let f = Double(i) / Double(n)
            var d = f - centre
            d -= d.rounded()                           // -0.5 ... 0.5, the distance from the arc's centre in laps
            // Ragged, wandering ends, in the arc's own frame so they travel with it. A strong beat stretches the arc a little.
            let ragged = 0.020 * Self.noise(d * 3.0, t * 0.8, 0.0) + 0.012 * Self.noise(d * 9.0, t * 2.3, 1.7)
            let reach = halfArc + 0.025 * beat + ragged
            let m = (reach - abs(d)) / edgeRamp
            let edge = Self.smooth(m)
            // The brightness ripples inside the arc and the ripples travel with it. The beat lifts the whole arc.
            let ripple = 0.62 + 0.38 * (0.5 + 0.5 * Self.noise(d * 5.0, t * 0.55, 3.1))
            let lift = 0.90 + 0.30 * beat
            let a = max(0, min(1, edge * ripple * lift))
            stops.append(Gradient.Stop(color: Color.white.opacity(a), location: f))
        }
        return stops
    }

    // MARK: colour

    /// Electric, saturated and bright, from the cover's colour: cyan-leaning on the right, indigo-leaning on the left, as in the reference.
    private static func palette(from c: Color, onLight: Bool) -> [Gradient.Stop] {
        let ns = NSColor(c).usingColorSpace(.sRGB) ?? NSColor(calibratedRed: 0.25, green: 0.5, blue: 1, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let sat = max(0.62, min(1, s))
        let br: CGFloat = onLight ? 0.78 : 1
        func col(_ shift: CGFloat) -> Color {
            var hh = h + shift
            hh -= floor(hh)
            return Color(hue: Double(hh), saturation: Double(sat), brightness: Double(br))
        }
        let cyan = col(-0.035), base = col(0), violet = col(0.06)
        return [
            .init(color: cyan,   location: 0.00),      // right edge
            .init(color: base,   location: 0.25),      // bottom
            .init(color: violet, location: 0.50),      // left edge
            .init(color: base,   location: 0.75),      // top
            .init(color: cyan,   location: 1.00)
        ]
    }

    // MARK: small maths

    private static func wrap(_ x: Double) -> Double { x - floor(x) }
    private static func smooth(_ x: Double) -> Double { let c = max(0, min(1, x)); return c * c * (3 - 2 * c) }
    /// A smooth wandering value between -1 and 1 (sum of sines, no random numbers, so it is the same every frame).
    private static func noise(_ x: Double, _ t: Double, _ seed: Double) -> Double {
        0.55 * sin(2 * .pi * x * 0.7 + t * 1.3 + seed)
        + 0.30 * sin(2 * .pi * x * 1.9 - t * 1.9 + 2.1 * seed)
        + 0.15 * sin(2 * .pi * x * 3.7 + t * 2.7 + 0.7 * seed)
    }
}

/// Turns the raw beat energy into a controlled pulse: a fast but smooth rise and a softer fall, so close beats do not stack into a flicker.
/// Plain class held in @State: updating it does not redraw anything by itself.
final class SweepEnvelope {
    private var value = 0.0
    private var last = 0.0

    func step(k: Double, t: Double) -> Double {
        let dt = min(0.1, max(0.0005, t - last))
        last = t
        let target = max(0, min(1, k))
        let tau = target > value ? 0.045 : 0.30        // attack about 45 ms, release about 300 ms
        value += (target - value) * (1 - exp(-dt / tau))
        return value
    }
}
