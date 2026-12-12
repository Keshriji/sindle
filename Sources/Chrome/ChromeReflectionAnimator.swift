import Foundation
import simd

// ChromeReflectionAnimator: the life of the metal surface. It is independent of where the words are: the lyric position
// animation (WordTransitionAnimator) never reads or writes anything here, and this never moves a word.
//
// It produces, per word and per frame:
//   phase     slides the studio lights around the letters (the reflections drift across the curved surface)
//   lift      nudges the thin strip light up and down
//   tiltBias  tips the whole mirror a little, so a word that is moving catches the light differently
//   shine     brightens the highlights during a sweep
//   sparkles  rare four-point glints that bloom and fade on a curved edge
// Everything is a pure function of time and the word's own seed, so there is no state to reset after a seek.

struct ChromeSparkle {
    var uv: SIMD2<Float>        // where on the word's texture
    var size: Float             // in em
    var intensity: Float        // 0...1+
    var rotation: Float
}

struct ChromeReflection {
    var phase: Float = 0
    var lift: Float = 0
    var tiltBias: Float = 0
    var shine: Float = 1
    var sparkles: [ChromeSparkle] = []
}

final class ChromeReflectionAnimator {
    /// A light sweep takes between these many seconds (700 to 1400 ms).
    var sweepMin: Double = 0.7
    var sweepMax: Double = 1.4

    private func smooth(_ x: Double) -> Double {
        let t: Double = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// - Parameters:
    ///   - wordKey: stable number for the word, so it always shimmers the same way
    ///   - wall: wall-clock seconds; reflections keep moving while the song is paused
    ///   - sinceLand: seconds since the word became the big one (large for words that are not)
    ///   - d: the word's place (0 = big); a word in motion tips the mirror a little
    ///   - candidates: spots on the word's bevels where a glint looks natural
    ///   - shine: the Settings multiplier for highlight strength
    ///   - sparkleRate: the Settings multiplier for how often glints appear (0 = never)
    func reflection(wordKey: Int, wall: Double, sinceLand: Double, d: Double, candidates: [SIMD2<Float>],
                    shine: Double, sparkleRate: Double, pulse: Bool) -> ChromeReflection {
        let seed: Int = wordKey
        let active: Bool = abs(d) < 0.5
        var out = ChromeReflection()

        // slow drift: the lights wander a little all the time
        let drift: Double = 0.16 * sin(0.5 * wall + Double(seed) * 1.7) + 0.07 * sin(1.1 * wall + Double(seed) * 0.6)

        // sweep: a curved band of light crossing the letters; one as the word lands, then one every few seconds
        let period: Double = 4.2 + 2.6 * ChromeHash.unit(seed, 1)
        let sweepLen: Double = sweepMin + (sweepMax - sweepMin) * ChromeHash.unit(seed, 2)
        let clock: Double = active ? max(sinceLand, 0) : wall + Double(seed % 13) * 0.9
        let cycle: Double = clock.truncatingRemainder(dividingBy: period)
        var sweep: Double = 0
        var envelope: Double = 0
        if cycle < sweepLen {
            let p: Double = cycle / sweepLen
            let s: Double = sin(Double.pi * p)
            envelope = s * s
            sweep = 2.2 * (smooth(p) - 0.5) * envelope
        }

        out.phase = Float(drift + sweep)
        out.lift = Float(0.8 * sin(0.9 * wall + Double(seed)))
        out.tiltBias = Float(0.035 * sin(0.6 * wall + Double(seed) * 2.1) + 0.09 * min(max(d, -1), 1))
        out.shine = Float(shine * (1 + 0.30 * envelope * (active ? 1 : 0.4)))

        // glints: only on the big word, rare, each one blooms and fades on its own
        if active && sparkleRate > 0.01 && !candidates.isEmpty {
            var onset: Double = 0.07 + 0.08 * ChromeHash.unit(seed, 3)
            var n: Int = 0
            var list: [ChromeSparkle] = []
            if pulse && sinceLand >= 0.02 && sinceLand < 0.5 {
                let q: Double = (sinceLand - 0.02) / 0.48
                let e: Double = sin(Double.pi * q)
                let c: Int = Int(ChromeHash.unit(seed, 5) * Double(candidates.count)) % candidates.count
                list.append(ChromeSparkle(uv: candidates[c], size: 0.40, intensity: Float(1.25 * e * e), rotation: 0.1))
            }
            while n < 40 && onset <= sinceLand {
                let dur: Double = 0.35 + 0.35 * ChromeHash.unit(seed, 20 + n)
                if sinceLand < onset + dur {
                    let q: Double = (sinceLand - onset) / dur
                    let e: Double = sin(Double.pi * q)
                    let c: Int = Int(ChromeHash.unit(seed, 40 + n) * Double(candidates.count)) % candidates.count
                    let scale: Double = 0.7 + 0.5 * ChromeHash.unit(seed, 60 + n)
                    let rot: Double = (ChromeHash.unit(seed, 80 + n) - 0.5) * 0.3 + q * 0.25
                    list.append(ChromeSparkle(uv: candidates[c], size: Float(0.34 * scale), intensity: Float(e * e * sparkleRate.clamped(0, 1.5)),
                                              rotation: Float(rot)))
                }
                onset += (1.1 + 1.6 * ChromeHash.unit(seed, 10 + n)) / max(sparkleRate, 0.2)
                n += 1
            }
            out.sparkles = list
        }
        return out
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}
