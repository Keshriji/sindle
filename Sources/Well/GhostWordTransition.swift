import Foundation
import CoreGraphics

// GhostWordTransition: the faint duplicate that trails a word for an instant during a change. In the reference every
// change shows one: the leaving word has a second, slightly bigger and dimmer image as it starts to fly, and the arriving
// word keeps a dim copy just to its left for about half a second while it settles. Every ghost is a temporary extra
// layer that fades out and is never kept, so no permanent duplicate text exists. Ghosted changes show them stronger.

struct GhostEcho {
    var offset: CGPoint         // em, from the word
    var scale: Double
    var alpha: Double
}

enum GhostWordTransition {
    static func echoes(_ m: LyricsWordModel, tau: Double, te: Double?) -> [GhostEcho] {
        var out: [GhostEcho] = []
        let strong: Double = m.kind == .ghost ? 1.4 : 1.0
        // the dim copy left of a word that is growing into focus and settling
        if (m.kind == .zoom || m.kind == .ghost) && tau > 0 {
            let u: Double = tau / (0.50 * m.speed)
            if u < 1 {
                out.append(GhostEcho(offset: CGPoint(x: -0.045, y: 0.01), scale: 0.99, alpha: 0.42 * strong * (1 - WordScaleAnimator.smooth(u))))
            }
        }
        // the second image as the old word starts to fly
        if let te = te, m.exitMode == .through {
            let u: Double = te / 0.12
            if u < 1 {
                let k: Double = m.nextKind == .ghost ? 1.3 : 1.0
                out.append(GhostEcho(offset: CGPoint(x: -0.012, y: 0.015), scale: 1.05, alpha: min(0.42 * k, 0.6) * (1 - u)))
            }
        }
        return out
    }
}
