// LyricsWaveEngine.swift — Tideline
// The flowing horizontal waveform: one primary trace (the words ride it) and three secondary traces
// that drift across it. Each is a sum of two travelling sines under a window that tapers to nothing at
// both ends. Purely a function of time, so it is identical at 60 and 120 Hz.
import SwiftUI

struct LyricsWaveEngine {
    let size: CGSize
    var centerY: CGFloat { size.height * 0.575 }
    var xStart: CGFloat { size.width * 0.04 }
    var xEnd: CGFloat { size.width * 0.96 }

    struct Trace { let amp: CGFloat; let k1: Double, w1: Double, p1: Double; let k2: Double, w2: Double, p2: Double }
    /// Index 0 is the primary wave; 1…3 are the secondary traces.
    static let traces: [Trace] = [
        Trace(amp: 0.016, k1: 1.10, w1: -0.90, p1: 0.0, k2: 2.30, w2: 1.30, p2: 1.0),
        Trace(amp: 0.020, k1: 0.80, w1: 0.70, p1: 2.1, k2: 1.90, w2: -1.10, p2: 0.4),
        Trace(amp: 0.014, k1: 1.40, w1: -0.60, p1: 4.0, k2: 2.70, w2: 0.90, p2: 2.2),
        Trace(amp: 0.024, k1: 0.60, w1: 0.45, p1: 5.3, k2: 1.60, w2: -0.80, p2: 3.1),
    ]

    private func envelope(_ u: CGFloat) -> CGFloat { pow(max(0, sin(.pi * u)), 0.7) }

    /// u: 0…1 along the wave. energy: 0…1 loudness (optional).
    func y(trace i: Int, u: CGFloat, t: Double, energy: CGFloat = 0) -> CGFloat {
        let tr = Self.traces[i]
        let phase1 = 2 * Double.pi * tr.k1 * Double(u) + tr.w1 * t + tr.p1
        let phase2 = 2 * Double.pi * tr.k2 * Double(u) + tr.w2 * t + tr.p2
        let wave = 0.62 * CGFloat(sin(phase1)) + 0.38 * CGFloat(sin(phase2))
        let breathing = 1 + 0.12 * CGFloat(sin(t * 0.5 + Double(i)))
        let gain = (0.85 + 0.9 * energy) * breathing
        return centerY + tr.amp * size.height * wave * envelope(u) * gain
    }

    func u(forX x: CGFloat) -> CGFloat { min(1, max(0, (x - xStart) / (xEnd - xStart))) }
    func x(forU u: CGFloat) -> CGFloat { xStart + (xEnd - xStart) * u }

    func primaryY(atX x: CGFloat, t: Double, energy: CGFloat) -> CGFloat { y(trace: 0, u: u(forX: x), t: t, energy: energy) }

    /// Angle of the primary wave at x, so words can lean with it.
    func slopeAngle(atX x: CGFloat, t: Double, energy: CGFloat) -> CGFloat {
        let d: CGFloat = 5
        let y0 = primaryY(atX: x - d, t: t, energy: energy), y1 = primaryY(atX: x + d, t: t, energy: energy)
        return max(-0.45, min(0.45, atan2(y1 - y0, 2 * d)))
    }

    func path(trace i: Int, t: Double, energy: CGFloat, segments: Int = 180) -> Path {
        var p = Path()
        for s in 0...segments {
            let u = CGFloat(s) / CGFloat(segments)
            let pt = CGPoint(x: x(forU: u), y: y(trace: i, u: u, t: t, energy: energy))
            if s == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}
