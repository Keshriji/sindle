import Foundation
import CoreGraphics

// Fly Through 2: lock-screen lyric style 8.
//
// The look, measured from the reference video:
//  - Every word lives in a tiny 3D scene. A vanishing point sits at the bottom edge of the system clock.
//  - Upcoming words wait far away (small, grey) near that point, in a queue.
//  - The next word flies towards you along a radial path (it grows and moves away from the point) and lands.
//  - It holds, sharp, creeping a little closer. Then it is pushed past the camera: it grows, drops, drifts sideways,
//    smears and fades, while the next word is already flying in.
//
// Everything here is a pure function of the playback position, so seeking, pausing and track changes need no
// special handling: the right word is simply wherever the maths puts it at that moment.
//
// Files:  FlyThrough2Timeline.swift (this)  words, timing, camera maths (Fly2TimelineEngine, LyricsTransitionAnimator)
//         FlyThrough2Text.swift             fonts and glyph textures (KineticWordRenderer)
//         FlyThrough2Metal.swift            shaders and the renderer (DirectionalBlurShader, WordDistortionShader,
//                                           CosmicParticleRenderer)
//         FlyThrough2View.swift             SwiftUI (KineticLyricsView, LyricsDisplayFrame, LyricsMetadataView)

// MARK: - the numbers

enum Fly2Spec {
    // Where things are, as shares of the screen.
    static let vpX: CGFloat = 0.50              // vanishing point: centred, at the bottom edge of the system clock
    static let vpY: CGFloat = 0.237
    static let bigFont: CGFloat = 0.175         // em of a word in front, as a share of the screen height (measured 0.16 to 0.19)
    static let maxWidth: CGFloat = 0.78         // a word never gets wider than this share of the screen width
    static let restYMin: Double = 0.25          // a word in front sits this far below the vanishing point (share of height)
    static let restYMax: Double = 0.31
    static let restSpreadX: Double = 0.24       // and this far to either side (share of width, total spread)
    static let tracking: CGFloat = -0.035       // letter spacing in em: the reference letters almost touch

    // Entry: a word starts flying in `tIn` before its time and lands on it.
    static let tInMax: Double = 0.35
    static let tInMin: Double = 0.09
    static let tInGap: Double = 1.0             // the next word starts flying in the moment the previous one lands (measured)
    static let entryPower: Double = 1.45        // ease-out strength, fitted to the tracked entry of a word in the reference
    // Hold: nearly still; the camera creeps closer, and the landing settles with a tiny elastic wobble.
    static let holdPush: Double = 0.06
    static let holdPushTime: Double = 1.2
    static let holdMax: Double = 2.6            // a word that is not followed by another leaves after this long
    static let settleAmp: Double = 0.0          // no landing wobble: it read as the word coming close and backing off
    static let settleDecay: Double = 0.10
    static let settlePeriod: Double = 0.20
    // Exit: starts when the next word starts to fly in; grows, drops, drifts, smears, fades.
    static let tOut: Double = 0.20              // measured: a word is gone about 0.2 s after it starts to leave
    static let exitScale: Double = 2.0
    static let exitScalePower: Double = 1.3
    static let exitDrop: Double = 0.22          // extra drop, share of the screen height (accelerating)
    static let exitRadialY: Double = 0.40       // how much of the growth also moves the word away from the vanishing point
    static let exitRadialX: Double = 0.80
    static let exitSide: Double = 0.07          // share of the screen width, away from the vanishing point
    static let exitRotDeg: Double = 2.0
    static let exitStretchY: Double = 0.25      // word gets taller while leaving ...
    static let exitSqueezeX: Double = 0.05      // ... and a little narrower
    static let enterStretchY: Double = 0.07
    // The queue: size and brightness of the next words, farthest last (measured: the next word is a quarter size).
    static let queueScale: [Double] = [1.0, 0.25, 0.19, 0.15, 0.12, 0.12]
    static let queueAlpha: [Double] = [1.0, 0.64, 0.42, 0.25, 0.0, 0.0]
    // In the last moments before a word flies in, the queue swells towards these (the next word is about half size).
    static let queueScaleNear: [Double] = [1.0, 0.50, 0.32, 0.22, 0.15, 0.12]
    static let queueAlphaNear: [Double] = [1.0, 0.85, 0.55, 0.35, 0.0, 0.0]
    static let anticipation: Double = 0.9       // seconds before the next word lands that the swelling starts
    static let queueFadeNear: Double = 2.5      // the queue fades away when the next word is more than this many seconds off ...
    static let queueFadeFar: Double = 5.0       // ... and is gone beyond this
    // Motion blur: how long the virtual shutter stays open, in seconds (times the Settings strength).
    static let shutterEnter: Double = 0.050
    static let shutterExit: Double = 0.045
    static let shutterHold: Double = 0.010
    static let samplesEnter: Int = 8
    static let samplesExit: Int = 14
    static let samplesHold: Int = 3
    // The 3D camera follows the words: while a word flies in, the whole scene shifts and rolls a little (near things more).
    static let cameraPan: Double = 0.25         // share of the sideways move of the next word
    static let cameraRoll: Double = 0.018       // radians at the middle of a transition
}

@inline(__always) func fly2Smooth(_ u: Double) -> Double {
    let x: Double = min(max(u, 0), 1)
    return x * x * (3 - 2 * x)
}

@inline(__always) func fly2Sstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    fly2Smooth((x - a) / (b - a))
}

/// A repeatable "random" number between 0 and 1 for word `k`: the same word always lands in the same place.
func fly2Unit(_ k: Int, _ salt: Int) -> Double {
    let v: Double = sin(Double(k) * 12.9898 + Double(salt) * 78.233) * 43758.5453
    return v - floor(v)
}

// MARK: - words

struct Fly2Word {
    let id: Int
    let text: String
    let start: Double           // the moment the word is sung, and the moment it has landed
    let tIn: Double             // how long before that it starts flying in
    let rx: Double              // where it rests, relative to the vanishing point (share of width)
    let ry: Double              // (share of height)
    let sign: Double            // +1 if it rests to the right of the vanishing point: it leaves to the right
    let fit: Double             // 1, or less for a word too long for the screen
    let hasBadge: Bool          // a trailing "?" is drawn as the white circle badge of the reference
}

enum Fly2Words {
    /// One word per entry with its own time. A line's words share the line's time, weighted by length. Per-word
    /// stamps (`<01:23.45>word`, the enhanced LRC form) are used when a lyric source provides them.
    static func build(_ lines: [LyricLine], aspect: Double) -> [Fly2Word] {
        struct Raw { var text: String; var start: Double }
        var raws: [Raw] = []
        for (i, line) in lines.enumerated() {
            var tokens: [(String, Double?)] = []
            var pending: Double? = nil
            for tok in line.s.split(separator: " ") {
                var t: String = String(tok)
                while t.hasPrefix("<"), let close = t.firstIndex(of: ">") {
                    let inner: String = String(t[t.index(after: t.startIndex)..<close])
                    if let v = parseStamp(inner) { pending = v }
                    t = String(t[t.index(after: close)...])
                }
                if let lt = t.firstIndex(of: "<") { t = String(t[..<lt]) }
                if t.isEmpty { continue }
                tokens.append((t, pending))
                pending = nil
            }
            if tokens.isEmpty { continue }
            let start: Double = line.t
            let end: Double = i + 1 < lines.count ? lines[i + 1].t : start + 4
            let avail: Double = max(0.6, (end - start) * 0.92)
            var weights: [Double] = []
            for tok in tokens {
                var letters: Int = 0
                for ch in tok.0 where ch.isLetter || ch.isNumber { letters += 1 }
                weights.append(0.12 + 0.045 * Double(max(letters, 1)))
            }
            let total: Double = weights.reduce(0, +)
            // A long gap before the next line is not filled: the words are sung in the first part of it.
            let span: Double = min(avail, max(1.0, total * 1.6))
            var acc: Double = 0
            for (g, tok) in tokens.enumerated() {
                raws.append(Raw(text: tok.0, start: tok.1 ?? (start + span * acc / total)))
                acc += weights[g]
            }
        }
        // Times only move forward.
        for k in 1..<max(raws.count, 1) where k < raws.count {
            if raws[k].start < raws[k - 1].start + 0.04 { raws[k].start = raws[k - 1].start + 0.04 }
        }

        var out: [Fly2Word] = []
        let em: Double = Double(Fly2Spec.bigFont)
        for (k, r) in raws.enumerated() {
            let gap: Double = k > 0 ? r.start - raws[k - 1].start : 9
            let tIn: Double = min(Fly2Spec.tInMax, max(Fly2Spec.tInMin, Fly2Spec.tInGap * gap))
            let badge: Bool = r.text.count > 1 && r.text.hasSuffix("?")
            let chars: Double = Double(max(r.text.count, 1)) + (badge ? 0.6 : 0)
            let wFrac: Double = chars * 0.57 * em / max(aspect, 0.5)            // estimated width, share of the screen width
            let fit: Double = min(1, Double(Fly2Spec.maxWidth) / max(wFrac, 0.01))
            let half: Double = wFrac * fit / 2
            let rx0: Double = (fly2Unit(k, 1) - 0.5) * Fly2Spec.restSpreadX
            let centre: Double = min(max(0.5 + rx0, 0.05 + half), max(0.5, 0.95 - half))
            let rx: Double = centre - 0.5
            let ry: Double = Fly2Spec.restYMin + fly2Unit(k, 2) * (Fly2Spec.restYMax - Fly2Spec.restYMin)
            out.append(Fly2Word(id: k, text: r.text, start: r.start, tIn: tIn, rx: rx, ry: ry,
                                sign: rx >= 0 ? 1 : -1, fit: fit, hasBadge: badge))
        }
        return out
    }

    private static func parseStamp(_ s: String) -> Double? {
        let parts: [Substring] = s.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { return nil }
        return m * 60 + sec
    }
}

// MARK: - one word, seen through the camera at one instant

enum Fly2Phase { case queue, enter, hold, exit }

struct Fly2Pose {
    var x: Double = 0.5             // where it is, as shares of the screen width ...
    var y: Double = 0.5             // ... and height
    var s: Double = 1               // size relative to a word in front
    var sx: Double = 1              // stretch: tall and narrow while moving fast
    var sy: Double = 1
    var rot: Double = 0             // radians
    var alpha: Double = 1
    var defocus: Double = 0         // 0 sharp, 1 soft: a word nearing the camera goes out of focus
    var persp: Double = 0           // slight keystone distortion
    var d: Double = 0               // distance in words from the front (0 in front, 1 next, ...)
    var exitX: Double = 0           // 0 to 1 while leaving
    var phase: Fly2Phase = .queue
}

// MARK: - the timeline engine

/// Which words are where at playback position `t`. Pure functions: no state, no replaying of missed animations.
final class Fly2TimelineEngine {
    let words: [Fly2Word]
    let aspect: Double
    var cameraAmount: Double = 1
    private let starts: [Double]

    init(lines: [LyricLine], aspect: Double) {
        self.aspect = max(aspect, 0.5)
        words = Fly2Words.build(lines, aspect: aspect)
        starts = words.map { $0.start }
    }

    var isEmpty: Bool { words.isEmpty }

    /// How many words have started by `t` (the index of the first word that has not).
    func landedCount(_ t: Double) -> Int {
        var lo = 0
        var hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The sum of every word's entry progress: a smooth "front of the queue" that rises by one as each word lands.
    func front(_ t: Double) -> Double {
        let c: Int = landedCount(t)
        var f: Double = Double(c)
        var j: Int = c
        while j < words.count, words[j].start - words[j].tIn < t {
            f += LyricsTransitionAnimator.entryProgress(words[j], t)
            j += 1
        }
        return f
    }

    /// When word `i` starts leaving: when the next one starts flying in, or after the longest hold.
    func exitStart(_ i: Int) -> Double {
        let w: Word = words[i]
        let next: Double = i + 1 < words.count ? words[i + 1].start - words[i + 1].tIn : Double.infinity
        return min(max(next, w.start), w.start + Fly2Spec.holdMax)
    }
    typealias Word = Fly2Word

    /// Indices worth drawing at `t`: the words that may still be leaving, and the queue.
    func visible(_ t: Double) -> Range<Int> {
        let c: Int = landedCount(t)
        let lo: Int = max(0, c - 5)
        let hi: Int = min(words.count, c + 6)
        return lo < hi ? lo..<hi : 0..<0
    }

    func pose(_ i: Int, _ t: Double) -> Fly2Pose? {
        LyricsTransitionAnimator.pose(self, i, t)
    }

    /// How much is moving at `t`, 0 (everything still) to 1 (a word leaving while the next flies in). Drives the
    /// burst of star streaks: in the reference they appear only while words change.
    func energy(_ t: Double) -> Double {
        var e: Double = 0
        for i in visible(t) {
            let x0: Double = exitStart(i)
            if t > x0 {
                let x: Double = (t - x0) / Fly2Spec.tOut
                if x < 1.3 { e += fly2Sstep(0, 0.25, x) * (1 - fly2Sstep(0.8, 1.3, x)) }
            }
        }
        var j: Int = landedCount(t)
        while j < words.count, words[j].start - words[j].tIn < t {
            e += 0.5 * sin(Double.pi * LyricsTransitionAnimator.entryProgress(words[j], t))
            j += 1
        }
        return min(e, 1)
    }

    /// The camera's tracking move: during a word's flight the scene shifts sideways against the move and rolls a few
    /// tenths of a degree, then settles. Returns the sideways shift (share of the width, for a word in front) and the roll.
    func camera(_ t: Double) -> (pan: Double, roll: Double) {
        if cameraAmount <= 0 { return (0, 0) }
        var pan: Double = 0
        var roll: Double = 0
        var j: Int = landedCount(t)
        while j < words.count, words[j].start - words[j].tIn < t {
            let w: Fly2Word = words[j]
            let dlt: Double = w.rx - (j > 0 ? words[j - 1].rx : 0)
            let b: Double = sin(Double.pi * LyricsTransitionAnimator.entryProgress(w, t))
            pan -= Fly2Spec.cameraPan * dlt * b
            roll += Fly2Spec.cameraRoll * (dlt >= 0 ? 1 : -1) * b
            j += 1
        }
        return (pan * cameraAmount, roll * cameraAmount)
    }
}

// MARK: - the transition animator

/// The curves: entry, hold, exit, and the queue. See the file header for the picture.
enum LyricsTransitionAnimator {
    static func entryProgress(_ w: Fly2Word, _ t: Double) -> Double {
        let u: Double = min(max((t - (w.start - w.tIn)) / w.tIn, 0), 1)
        return 1 - pow(1 - u, Fly2Spec.entryPower)
    }

    /// Size and brightness of a word `d` places back in the queue, by linear steps between the measured values.
    /// `ant` (0 to 1) is how close the next word is to flying in: 0 far away, 1 about to.
    static func queue(_ d: Double, ant: Double) -> (scale: Double, alpha: Double) {
        let n: Int = Fly2Spec.queueScale.count
        let dd: Double = min(max(d, 0), Double(n - 1) - 0.001)
        let i: Int = Int(dd)
        let f: Double = dd - Double(i)
        func tab(_ t: [Double]) -> Double { t[i] + (t[i + 1] - t[i]) * f }
        let sc: Double = tab(Fly2Spec.queueScale) + (tab(Fly2Spec.queueScaleNear) - tab(Fly2Spec.queueScale)) * ant
        let al: Double = tab(Fly2Spec.queueAlpha) + (tab(Fly2Spec.queueAlphaNear) - tab(Fly2Spec.queueAlpha)) * ant
        return (sc, al)
    }

    static func pose(_ e: Fly2TimelineEngine, _ i: Int, _ t: Double) -> Fly2Pose? {
        guard i >= 0, i < e.words.count else { return nil }
        let w: Fly2Word = e.words[i]
        var p = Fly2Pose()
        let x0: Double = e.exitStart(i)

        if t > x0 {
            // EXIT: past the camera.
            let x: Double = (t - x0) / Fly2Spec.tOut
            if x >= 1 { return nil }
            let hold: Double = max(0, x0 - w.start)
            let sh: Double = 1 + Fly2Spec.holdPush * fly2Smooth(hold / Fly2Spec.holdPushTime)
            p.s = sh * pow(Fly2Spec.exitScale / sh, pow(x, Fly2Spec.exitScalePower))
            p.alpha = (1 - 0.85 * fly2Sstep(0.45, 1.0, x)) * (1 - fly2Sstep(0.85, 1.0, x))
            p.rot = w.sign * Fly2Spec.exitRotDeg * pow(x, 1.5) * Double.pi / 180
            p.sy = 1 + Fly2Spec.exitStretchY * pow(x, 1.3)
            p.sx = 1 - Fly2Spec.exitSqueezeX * x
            p.defocus = fly2Sstep(0.30, 1.0, x)
            p.persp = 0.10 * x
            p.exitX = x
            p.phase = .exit
            let grow: Double = p.s - 1
            p.x = Double(Fly2Spec.vpX) + w.rx * (1 + Fly2Spec.exitRadialX * grow) + w.sign * Fly2Spec.exitSide * pow(x, 2.1)
            p.y = Double(Fly2Spec.vpY) + w.ry * (1 + Fly2Spec.exitRadialY * grow) + Fly2Spec.exitDrop * pow(x, 2.1)
            p.d = 0
            applyCamera(&p, e, t)
            return p
        }

        let d: Double = max(0, Double(i + 1) - e.front(t))
        if d > 4.3 { return nil }
        p.d = d
        if d < 1e-6 {
            // HOLD: in front, sharp. The camera creeps closer; the landing settles with a small elastic wobble.
            let hold: Double = max(0, t - w.start)
            var sc: Double = 1 + Fly2Spec.holdPush * fly2Smooth(hold / Fly2Spec.holdPushTime)
            if hold < 0.6 {
                sc *= 1 + Fly2Spec.settleAmp * exp(-hold / Fly2Spec.settleDecay) * sin(2 * Double.pi * hold / Fly2Spec.settlePeriod)
            }
            p.s = sc
            p.phase = .hold
        } else {
            // Each word swells according to its OWN time to landing, so nothing jumps when another word lands.
            let wait: Double = w.start - t
            let q = queue(d, ant: fly2Smooth(1 - wait / Fly2Spec.anticipation))
            p.s = q.scale
            p.alpha = q.alpha
            if d < 1 {
                p.phase = .enter
                p.sy = 1 + Fly2Spec.enterStretchY * pow(d, 1.5)
                p.sx = 1 - 0.03 * d
                p.persp = 0.05 * d
            } else {
                p.phase = .queue
            }
            // The queue fades away when the next word is far off (an instrumental break).
            p.alpha *= 1 - fly2Sstep(Fly2Spec.queueFadeNear, Fly2Spec.queueFadeFar, wait)
        }
        p.x = Double(Fly2Spec.vpX) + w.rx * p.s
        p.y = Double(Fly2Spec.vpY) + w.ry * p.s
        applyCamera(&p, e, t)
        return p
    }

    /// The 3D camera: shift sideways (near words more than far ones: parallax) and roll the whole scene about the vanishing point.
    private static func applyCamera(_ p: inout Fly2Pose, _ e: Fly2TimelineEngine, _ t: Double) {
        let cam = e.camera(t)
        if cam.pan == 0 && cam.roll == 0 { return }
        p.x += cam.pan * p.s
        let dx: Double = (p.x - Double(Fly2Spec.vpX)) * e.aspect
        let dy: Double = p.y - Double(Fly2Spec.vpY)
        let c: Double = cos(cam.roll)
        let s: Double = sin(cam.roll)
        p.x = Double(Fly2Spec.vpX) + (dx * c - dy * s) / e.aspect
        p.y = Double(Fly2Spec.vpY) + dx * s + dy * c
        p.rot += cam.roll
    }

    /// How long the virtual shutter stays open for a word in this phase, and how many instants are sampled.
    static func shutter(_ phase: Fly2Phase) -> (time: Double, samples: Int) {
        switch phase {
        case .exit: return (Fly2Spec.shutterExit, Fly2Spec.samplesExit)
        case .enter: return (Fly2Spec.shutterEnter, Fly2Spec.samplesEnter)
        case .hold: return (Fly2Spec.shutterHold, Fly2Spec.samplesHold)
        case .queue: return (0, 1)
        }
    }
}
