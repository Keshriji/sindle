import Foundation
import Accelerate

/// A single biquad (direct-form II transposed) filter.
struct Biquad {
    // Coefficients (normalized).
    var b0: Double = 1, b1: Double = 0, b2: Double = 0
    var a1: Double = 0, a2: Double = 0
    // State.
    var z1: Double = 0, z2: Double = 0

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    mutating func reset() { z1 = 0; z2 = 0 }

    /// Low shelf: boosts/cuts lows below `fc`.
    static func lowShelf(fc: Double, gainDB: Double, q: Double = 0.707, sampleRate: Double) -> Biquad {
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2 * Double.pi * fc / sampleRate
        let cosw = cos(w0), sinw = sin(w0)
        let alpha = sinw / (2 * q)
        let sqA = sqrt(A)
        var b0 = A * ((A + 1) - (A - 1) * cosw + 2 * sqA * alpha)
        var b1 = 2 * A * ((A - 1) - (A + 1) * cosw)
        var b2 = A * ((A + 1) - (A - 1) * cosw - 2 * sqA * alpha)
        var a0 = (A + 1) + (A - 1) * cosw + 2 * sqA * alpha
        var a1 = -2 * ((A - 1) + (A + 1) * cosw)
        var a2 = (A + 1) + (A - 1) * cosw - 2 * sqA * alpha
        b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
        return Biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    /// Peaking EQ: boosts/cuts around `fc`.
    static func peaking(fc: Double, gainDB: Double, q: Double = 1.0, sampleRate: Double) -> Biquad {
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2 * Double.pi * fc / sampleRate
        let cosw = cos(w0), sinw = sin(w0)
        let alpha = sinw / (2 * q)
        var b0 = 1 + alpha * A
        var b1 = -2 * cosw
        var b2 = 1 - alpha * A
        var a0 = 1 + alpha / A
        var a1 = -2 * cosw
        var a2 = 1 - alpha / A
        b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
        return Biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    /// High shelf: boosts/cuts highs above `fc`.
    static func highShelf(fc: Double, gainDB: Double, q: Double = 0.707, sampleRate: Double) -> Biquad {
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2 * Double.pi * fc / sampleRate
        let cosw = cos(w0), sinw = sin(w0)
        let alpha = sinw / (2 * q)
        let sqA = sqrt(A)
        var b0 = A * ((A + 1) + (A - 1) * cosw + 2 * sqA * alpha)
        var b1 = -2 * A * ((A - 1) + (A + 1) * cosw)
        var b2 = A * ((A + 1) + (A - 1) * cosw - 2 * sqA * alpha)
        var a0 = (A + 1) - (A - 1) * cosw + 2 * sqA * alpha
        var a1 = 2 * ((A - 1) - (A + 1) * cosw)
        var a2 = (A + 1) - (A - 1) * cosw - 2 * sqA * alpha
        b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
        return Biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }
}

/// Five-band EQ chain: Sub, Low, Mid, Presence, Air.
final class EQChain {
    let sampleRate: Double
    private var sub: Biquad
    private var low: Biquad
    private var mid: Biquad
    private var presence: Biquad
    private var air: Biquad

    init(sampleRate: Double = 48000) {
        self.sampleRate = sampleRate
        sub = Biquad.lowShelf(fc: 60, gainDB: 0, sampleRate: sampleRate)
        low = Biquad.peaking(fc: 250, gainDB: 0, sampleRate: sampleRate)
        mid = Biquad.peaking(fc: 1000, gainDB: 0, sampleRate: sampleRate)
        presence = Biquad.peaking(fc: 4000, gainDB: 0, sampleRate: sampleRate)
        air = Biquad.highShelf(fc: 12000, gainDB: 0, sampleRate: sampleRate)
    }

    func update(gains: (sub: Double, low: Double, mid: Double, presence: Double, air: Double)) {
        sub = Biquad.lowShelf(fc: 60, gainDB: gains.sub, sampleRate: sampleRate)
        low = Biquad.peaking(fc: 250, gainDB: gains.low, sampleRate: sampleRate)
        mid = Biquad.peaking(fc: 1000, gainDB: gains.mid, sampleRate: sampleRate)
        presence = Biquad.peaking(fc: 4000, gainDB: gains.presence, sampleRate: sampleRate)
        air = Biquad.highShelf(fc: 12000, gainDB: gains.air, sampleRate: sampleRate)
    }

    func reset() {
        sub.reset(); low.reset(); mid.reset(); presence.reset(); air.reset()
    }

    func process(_ x: Double) -> Double {
        var y = sub.process(x)
        y = low.process(y)
        y = mid.process(y)
        y = presence.process(y)
        y = air.process(y)
        return y
    }

    /// Process a buffer in place (mono or first channel).
    func process(buffer: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        for i in 0..<frames {
            let idx = i * channels
            let y = process(Double(buffer[idx]))
            buffer[idx] = Float(y)
        }
    }
}
