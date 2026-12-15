import Foundation
import CoreGraphics

// WordTransitionAnimator: moves the words between the three places and shakes the letters as they land.
//
// One damped spring drives a continuous number, `front`, which is the index of the word in the big place. When the
// timeline says a new word has started, the target becomes that word's index and the spring pulls `front` to it with a
// small overshoot. Every word's place is d = index - front, so one spring moves them all together: the new word grows
// up from the next place, the old one shrinks into the previous place, the one after fades in. Because it is a real
// spring, two words in quick succession never jerk: the second target simply redirects the motion already under way.
//
// A seek, a track change or a very big jump snaps to the right word at once: the transitions that were skipped are
// not replayed.

struct ChromeLetterMotion {
    var dx: Float = 0           // points
    var dy: Float = 0
    var rot: Float = 0          // radians
}

struct ChromePose {
    var wordIndex: Int
    var d: Double
    var slot: ChromeSlot
    var echo: Int               // 0 = the word itself, 1 and 2 = fading trail copies behind it
    var sinceLand: Double       // seconds since this word became the big one; huge for the others
    var isFront: Bool
}

final class WordTransitionAnimator {
    // Spring: omega 21.5 and zeta 0.62 give a first peak near 190 ms, about 8 percent overshoot of the move, and a
    // settle in roughly 300 ms (the brief asked for 180 to 350 ms).
    var omega: Double = 21.5
    var zeta: Double = 0.62
    /// How much of the spring's overshoot also shows as extra size on the landing word (0.55 gives about 4 to 5 percent).
    var popGain: Double = 0.55
    /// The move starts a touch before the word's timestamp so its peak lands on the beat.
    var leadTime: Double = 0.05
    /// A jump bigger than this many words is a seek, not a step.
    var snapDistance: Double = 3.5

    private(set) var front: Double = -1
    private var velocity: Double = 0
    private(set) var target: Int = -1
    private var landWall: Double = -1e9
    private var curOmega: Double = 21.5
    private var curZeta: Double = 0.62
    private var lastWall: Double?
    private var history: [(t: Double, f: Double)] = []

    // MARK: driving

    func snap(to index: Int) {
        front = Double(index)
        velocity = 0
        target = index
        landWall = -1e9
        history.removeAll()
    }

    /// Call once per frame. `gap` is the time between the new word and the one before it, so fast passages get a
    /// quicker, tighter spring.
    func update(target newTarget: Int, gap: Double, event: ChromeClockEvent, wall: Double) {
        let dt: Double = min(max(wall - (lastWall ?? wall - 1.0 / 60.0), 0), 0.1)
        lastWall = wall

        if event == .seek || event == .trackChanged {
            snap(to: newTarget)
        } else if newTarget != target {
            if abs(Double(newTarget) - front) > snapDistance {
                snap(to: newTarget)
            } else {
                target = newTarget
                landWall = wall
                let quick: Double = min(max(0.34 / max(gap, 0.05), 1), 2.4)
                curOmega = omega * pow(quick, 0.8)
                curZeta = min(zeta + (quick - 1) * 0.2, 0.9)
            }
        }

        var left: Double = dt
        let h: Double = 1.0 / 480.0
        while left > 1e-6 {
            let step: Double = min(h, left)
            let acc: Double = -curOmega * curOmega * (front - Double(target)) - 2 * curZeta * curOmega * velocity
            velocity += acc * step
            front += velocity * step
            left -= step
        }
        history.append((wall, front))
        while let first = history.first, wall - first.t > 0.25 { history.removeFirst() }
    }

    private func frontAt(_ t: Double) -> Double {
        var best: Double = front
        for sample in history.reversed() {
            best = sample.f
            if sample.t <= t { break }
        }
        return best
    }

    // MARK: poses

    /// Everything to draw this frame, back to front. `widthEm` gives a word's width so its size can be fitted.
    func poses(layout: LyricsLayoutEngine, count: Int, widthEm: (Int) -> CGFloat, wall: Double,
               resting: Double, echoes: Bool) -> [ChromePose] {
        if count == 0 { return [] }
        var out: [ChromePose] = []
        let sinceLand: Double = wall - landWall
        let lo: Int = max(0, Int(floor(front)) - 2)
        let hi: Int = min(count - 1, Int(ceil(front)) + 3)
        if lo > hi { return [] }

        // trailing copies: while things move, the moving words leave two faint echoes, like the ghosting in the reference
        if echoes {
            for (n, delay) in [0.064, 0.032].enumerated() {
                let past: Double = frontAt(wall - delay)
                let moved: Double = abs(front - past)
                if moved < 0.05 { continue }
                let fade: Double = min(1, moved * 6) * (n == 0 ? 0.17 : 0.34)
                for k in max(0, target - 1)...min(count - 1, target + 1) {
                    let d: Double = Double(k) - past
                    var slot: ChromeSlot = layout.slot(d: d, widthEm: widthEm(k))
                    slot.alpha *= Float(fade)
                    out.append(ChromePose(wordIndex: k, d: d, slot: slot, echo: n + 1, sinceLand: 1e9, isFront: false))
                }
            }
        }

        var main: [ChromePose] = []
        for k in lo...hi {
            let d: Double = Double(k) - front
            var slot: ChromeSlot = layout.slot(d: d, widthEm: widthEm(k))
            if k == target {
                let over: Double = max(front - Double(target), 0)
                slot.em *= CGFloat(1 + popGain * over)
                slot.alpha *= Float(1 - resting)
            }
            main.append(ChromePose(wordIndex: k, d: d, slot: slot, echo: 0,
                                   sinceLand: k == target ? sinceLand : 1e9, isFront: k == target))
        }
        main.sort { abs($0.d) > abs($1.d) }
        return out + main
    }

    // MARK: letter shake

    /// The small physical vibration of one letter. Points and radians; `amount` is the Settings multiplier.
    /// Three layers: a damped wobble right after landing (settles in about 300 ms), a barely-there continuous drift,
    /// and a short intermittent shiver every few seconds. Each letter has its own phase so they never move as one.
    func letterMotion(seed: Int, letter: Int, sinceLand: Double, wall: Double, amount: Double, em: CGFloat,
                      active: Double) -> ChromeLetterMotion {
        if amount <= 0.001 || active <= 0.001 { return ChromeLetterMotion() }
        let amp: Double = Double(min(1, em / 170)) * amount * active
        let ph: Double = ChromeHash.unit(seed, letter * 7 + 3) * 2 * Double.pi
        let f: Double = 11 + 5 * ChromeHash.unit(seed, letter * 7 + 5)
        let tau: Double = 2 * Double.pi

        var dx: Double = 0
        var dy: Double = 0
        var rot: Double = 0

        // landing: about 1.2 pt of wobble and half a degree, dying away with a 110 ms time constant
        if sinceLand >= 0 && sinceLand < 1.5 {
            let e: Double = exp(-sinceLand / 0.11)
            dx += 1.2 * amp * e * sin(tau * f * sinceLand + ph)
            dy += amp * e * (0.95 * cos(tau * f * 0.93 * sinceLand + ph * 1.3) + 0.6)
            rot += 0.0087 * amp * e * sin(tau * f * sinceLand + ph + 1.1)
        }

        // idle: continuous and extremely subtle
        let idle: Double = 0.22 * amp
        dx += idle * (sin(tau * 0.55 * wall + ph) + 0.5 * sin(tau * 1.3 * wall + 2 * ph))
        dy += idle * cos(tau * 0.47 * wall + ph * 1.7)
        rot += 0.0016 * amp * sin(tau * 0.7 * wall + ph)

        // intermittent shiver: 0.28 s every 2.4 to 4 s
        let period: Double = 2.4 + 1.6 * ChromeHash.unit(seed, 99)
        let local: Double = (wall + ChromeHash.unit(seed, 98) * period).truncatingRemainder(dividingBy: period)
        if local < 0.28 {
            let s: Double = sin(Double.pi * local / 0.28)
            let env: Double = s * s
            dx += 0.7 * amp * env * sin(tau * 17 * local + ph)
            dy += 0.5 * amp * env * cos(tau * 19 * local + ph * 0.7)
            rot += 0.0044 * amp * env * sin(tau * 15 * local + ph)
        }
        return ChromeLetterMotion(dx: Float(dx), dy: Float(dy), rot: Float(rot))
    }
}
