import Foundation
import CoreGraphics

// WordPositionAnimator: where a word is, in em (multiples of its own font size) from the centre of the stage, and its
// tiny rotation. The reference is almost entirely centred, so only the directional transition moves words sideways;
// the rotation is a degree or two while a word is in motion and returns to exactly zero when it settles.

enum WordPositionAnimator {
    /// Offset while coming in.
    static func entryOffset(_ m: LyricsWordModel, tau: Double) -> CGPoint {
        var x: Double = 0
        var y: Double = 0
        if m.kind == .directional {
            x = -0.30 * (1 - WordScaleAnimator.easeOut(tau / (0.28 * m.speed), 3))
        }
        if m.liftEm > 0 {
            // starts above the narrow word before it, then drops to the centre as it grows
            y = -m.liftEm * (1 - WordScaleAnimator.easeOut((tau - 0.04) / 0.40, 2.4))
        }
        return CGPoint(x: x, y: y)
    }

    /// Offset while leaving.
    static func exitOffset(_ m: LyricsWordModel, te: Double) -> CGPoint {
        if m.exitMode == .through && m.nextKind == .directional {
            let u: Double = min(max(te / (0.22 * m.exitSpeed), 0), 1)
            return CGPoint(x: 0.34 * u * u, y: 0)
        }
        return .zero
    }

    /// Rotation in radians: a short, small turn on the way in and out (zoom transitions only).
    static func rotation(_ m: LyricsWordModel, tau: Double, te: Double?) -> Double {
        var r: Double = 0
        if m.kind == .zoom || m.kind == .ghost {
            r += m.side * 0.022 * (1 - WordScaleAnimator.easeOut(tau / (0.35 * m.speed), 2))
        }
        if let te = te, m.exitMode == .through, m.nextKind == .zoom || m.nextKind == .ghost {
            r += m.side * 0.030 * WordScaleAnimator.smooth(te / (0.24 * m.exitSpeed))
        }
        return r
    }
}
