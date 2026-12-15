import Foundation
import CoreGraphics

// OrbitalMotionAnimator: the continuous movement of the orbit.
//
// One damped spring drives `front`, the index of the word at the bottom, as a continuous number. When the timeline says
// a new word has started the target becomes its index and the spring pulls front there with a small overshoot (the
// elastic settle). Every word's place is u = index - front, so one spring moves the whole orbit and each word travels
// along its own path: in from its side, through the bottom, out past the viewer.
//
// The spring's velocity is also what drives the blur: a word is smeared along the direction it is actually moving, by
// how far it moved during a short exposure, so fast words smear a lot, slow ones not at all, and a settled word is
// perfectly sharp.
//
// A seek, a track change or a very big jump snaps to the right word at once; skipped transitions are not replayed.

final class OrbitalMotionAnimator {
    // omega 19 and zeta 0.70: first peak near 230 ms, about 4.6 percent overshoot, settled in roughly 300 ms.
    var omega: Double = 19.0
    var zeta: Double = 0.70
    /// The move starts a little before the word's timestamp so the word is settled on its beat.
    var leadTime: Double = 0.04
    var snapDistance: Double = 4.5
    /// Length of the simulated shutter, in seconds.
    var exposure: Double = 0.06

    private(set) var front: Double = -1
    private(set) var velocity: Double = 0
    private(set) var target: Int = -1
    private var curOmega: Double = 19
    private var curZeta: Double = 0.7
    private var lastWall: Double?

    func snap(to index: Int) {
        front = Double(index)
        velocity = 0
        target = index
    }

    /// Call once per frame. `gap` is the time since the previous word began, so quick passages get a quicker spring.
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
                let quick: Double = min(max(0.3 / max(gap, 0.05), 1), 2.4)
                curOmega = omega * pow(quick, 0.8)
                curZeta = min(zeta + (quick - 1) * 0.15, 0.92)
            }
        }

        var left: Double = dt
        let h: Double = 1.0 / 480.0
        while left > 1e-6 {
            let s: Double = min(h, left)
            let acc: Double = -curOmega * curOmega * (front - Double(target)) - 2 * curZeta * curOmega * velocity
            velocity += acc * s
            front += velocity * s
            left -= s
        }
    }

    /// 1 when the orbit is still, falling to 0 while it moves: the faint rings are only drawn when things are settled.
    var calm: Double {
        let v: Double = abs(velocity)
        let t: Double = min(max((v - 0.25) / 1.15, 0), 1)
        return 1 - t * t * (3 - 2 * t)
    }

    /// Everything to draw this frame, far words first, the word flying past the viewer last (on top).
    func poses(perspective: WordPerspectiveEngine, count: Int, widthEm: (Int) -> CGFloat, resting: Double,
               blurGain: Double) -> [OrbitalPose] {
        if count == 0 { return [] }
        let lo: Int = max(0, Int(floor(front)) - 1)
        let hi: Int = min(count - 1, Int(floor(front)) + 6)
        if lo > hi { return [] }
        var out: [OrbitalPose] = []
        for k in lo...hi {
            let u: Double = Double(k) - front
            if u < -perspective.orbit.flyOutRanks || u > 5.6 { continue }
            let w: CGFloat = widthEm(k)
            var pose: OrbitalPose = perspective.pose(index: k, u: u, widthEm: w)
            if pose.alpha < 0.004 { continue }
            if k == target { pose.alpha *= Float(1 - resting) }
            if blurGain > 0.001 && abs(velocity) > 0.02 {
                // where this word was one exposure ago: front was behind by velocity * exposure
                let before: OrbitalPose = perspective.pose(index: k, u: u + velocity * exposure, widthEm: w)
                pose.blur = perspective.smear(now: pose, previous: before, gain: blurGain, maxLength: pose.em * 1.6)
            }
            out.append(pose)
        }
        out.sort { (a: OrbitalPose, b: OrbitalPose) -> Bool in
            let ka: Double = a.u >= 0 ? -a.u : 100 - a.u
            let kb: Double = b.u >= 0 ? -b.u : 100 - b.u
            return ka < kb
        }
        return out
    }
}
