import SwiftUI
import AppKit

/// "Sweep": the rim glow from the reference recording, measured frame by frame.
///
/// What the reference does (30 fps, 14 s, measured, not guessed):
///  - A neon line sits on the very edge of the screen and follows the notch cut-out (a thin line round the notch, bloom on the screen side).
///  - Only part of the rim is lit: one bright arc about half the perimeter long. The rest is dark.
///  - The arc travels round the screen counter-clockwise, about 0.21 laps a second on average, but NOT at a steady speed: its head and
///    tail lunge forward on every beat, slow, and slip back a little, so it stretches and shrinks like an inchworm (see SweepMotion).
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

    @State private var motion = SweepMotion()

    private var notchW: CGFloat {
        guard let screen = NSScreen.main, screen.auxiliaryTopLeftArea != nil else { return 0 }
        return IslandPanel.notchWidth
    }
    private var notchD: CGFloat { NSScreen.main?.safeAreaInsets.top ?? 0 }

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
        let frame = motion.step(k: k, t: t)
        let beat = frame.beat
        let scale = thick / 1.2
        let swell = 1 + 0.30 * beat                    // thickness grows a little on the beat
        let shape = ScreenOutline(notchWidth: notchW, notchDepth: notchD, corner: 12)
        let palette = Self.palette(from: colour, onLight: onLight)

        let mask = AngularGradient(gradient: Gradient(stops: maskStops(centre: frame.centre, half: frame.half, beat: beat)),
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
    private func maskStops(centre: Double, half: Double, beat: Double) -> [Gradient.Stop] {
        let n = 96
        var stops: [Gradient.Stop] = []
        stops.reserveCapacity(n + 1)
        for i in 0...n {
            let f = Double(i) / Double(n)
            var d = f - centre
            d -= d.rounded()                           // -0.5 ... 0.5, the distance from the arc's centre in laps
            // Ragged, wandering ends, in the arc's own frame so they travel with it. A strong beat stretches the arc a little.
            let ragged = 0.020 * Self.noise(d * 3.0, t * 0.8, 0.0) + 0.012 * Self.noise(d * 9.0, t * 2.3, 1.7)
            let reach = half + 0.010 * beat + ragged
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

/// The motion of the arc, and the smoothed beat pulse. Plain class held in @State: updating it does not redraw anything by itself.
///
/// Measured in the reference (head and tail of the lit arc tracked on every frame, 14 s):
///  - the arc as a whole drifts counter-clockwise at 0.214 laps/s,
///  - but its two ends do NOT move steadily. Each one lunges forward, slows, stops and even slips back a little, over and over:
///    speeds swing between about +0.9 laps/s (forward) and -0.3 (back). The arc therefore stretches and shrinks like an inchworm,
///    between 0.30 and 0.59 of a lap long (average 0.45, standard deviation 0.056), and
///  - the tail follows the head, about 0.2 to 0.3 s behind. The lunges come about 1.6 times a second, which is the beat of the music.
/// So each end is a springy follower of a steadily turning target. A detected beat kicks the head forward at once and the tail a
/// moment later; the springs overshoot and settle, which is the forward-and-back feel. Strong beats kick harder, weak ones gently.
/// Fitted to the measurements: spring 8 rad/s, damping 0.15, head kick 0.7, tail kick 0.6, tail delay 0.3 s (length spread 0.0565 against
/// 0.056 measured, head and tail speed spread 0.32 and 0.27 against 0.30 and 0.28).
final class SweepMotion {
    struct Frame { let beat: Double; let centre: Double; let half: Double }

    private static let omega = 8.0
    private static let zeta = 0.15
    private static let kickHead = 0.7
    private static let kickTail = 0.6
    private static let tailDelay = 0.30
    private static let baseLength = 0.446
    private static let revsPerSecond = 0.214

    // the pulse (fast attack, soft release) used for brightness and thickness
    private var env = 0.0
    // beat detection
    private var prevK = 0.0
    private var lastBeat = -10.0
    // the arc, in laps counter-clockwise
    private var turn = 0.30                       // where the target arc sits
    private var xh = 0.0, vh = 0.0                // head offset from its target and its speed
    private var xt = 0.0, vt = 0.0                // tail offset and speed
    private var queued: [(at: Double, s: Double)] = []
    private var last = -1.0

    func step(k: Double, t: Double) -> Frame {
        if last < 0 { last = t }
        let dt = min(0.1, max(0.0005, t - last))
        last = t
        let target = max(0, min(1, k))

        // The pulse: about 45 ms to rise, about 300 ms to fall, so close beats never stack into a flicker.
        let tau = target > env ? 0.045 : 0.30
        env += (target - env) * (1 - exp(-dt / tau))

        // A beat is a sharp rise in the energy. The jump decides how hard the arc is kicked.
        let onset = target - prevK
        prevK = target
        if onset > 0.10, target > 0.25, t - lastBeat > 0.22 {
            lastBeat = t
            let strength = max(0.3, min(1.1, onset))              // a hard beat kicks hard, a soft one gently
            vh += Self.kickHead * strength                       // the head lunges forward now
            queued.append((t + Self.tailDelay, strength))         // the tail follows a moment later
        }
        queued.removeAll { q in
            if q.at <= t { vt += Self.kickTail * q.s; return true }
            return false
        }

        // Two damped springs pull each end back to its place on the steadily turning arc; small steps keep them stable.
        var left = dt
        while left > 0 {
            let h = min(left, 1.0 / 120.0)
            left -= h
            vh += (-Self.omega * Self.omega * xh - 2 * Self.zeta * Self.omega * vh) * h
            vt += (-Self.omega * Self.omega * xt - 2 * Self.zeta * Self.omega * vt) * h
            xh = max(-0.25, min(0.25, xh + vh * h))
            xt = max(-0.25, min(0.25, xt + vt * h))
        }
        turn += Self.revsPerSecond * dt

        let head = turn + Self.baseLength / 2 + xh
        let tail = turn - Self.baseLength / 2 + xt
        // SwiftUI's angular gradient runs clockwise, the arc travels counter-clockwise, so the lap coordinate flips sign.
        let centre = -(head + tail) / 2
        let half = max(0.12, min(0.33, (head - tail) / 2))
        return Frame(beat: env, centre: centre - floor(centre), half: half)
    }
}