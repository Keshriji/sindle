import Foundation
import CoreGraphics

// WordPositionAnimator: where a word is, in em (multiples of its own font size) from the centre of the stage, and its
// tiny rotation. The reference is almost entirely centred: the preview waits on top of the word being sung (above it when
// that word is very narrow, like "I"), and drops to the centre as it grows. Rotation is a degree or two while a word is in
// motion and exactly zero when it settles.

enum WordPositionAnimator {
    /// Offset of a word that is waiting or coming in.
    static func entryOffset(_ m: LyricsWordModel, tau: Double) -> CGPoint {
        if m.liftEm <= 0 { return .zero }
        // waits above the narrow word, then drops to the centre as it grows
        // it waits above the narrow word, rises a little as it grows, then drops to the centre and lands at ~0.4 s
        let rise: Double = 0.73 + 0.27 * WordScaleAnimator.smooth((tau + 0.14) / 0.20)
        let y: Double = -m.liftEm * rise * (1 - WordScaleAnimator.smooth((tau - 0.10) / 0.30))
        return CGPoint(x: 0, y: y)
    }

    /// Rotation in radians: a short, small turn while a zoom is under way.
    static func rotation(_ m: LyricsWordModel, tau: Double, te: Double?) -> Double {
        var r: Double = 0
        if tau > 0 && (m.kind == .zoom || m.kind == .ghost) {
            r += m.side * 0.018 * (1 - WordScaleAnimator.easeOut(tau / (0.30 * m.speed), 2))
        }
        if let te = te, m.exitMode == .through {
            r += m.side * 0.026 * WordScaleAnimator.smooth(te / (0.23 * m.exitSpeed))
        }
        return r
    }
}
