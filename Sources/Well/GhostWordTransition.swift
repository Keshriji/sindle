import Foundation
import CoreGraphics

// GhostWordTransition: the faint duplicate that trails a word for an instant during a change. Every ghost is a temporary
// extra layer: it fades out within about a third of a second and is never kept, so no permanent duplicate text exists.

struct GhostEcho {
    var offset: CGPoint         // em, from the word
    var scale: Double
    var alpha: Double
}

enum GhostWordTransition {
    static func echoes(_ m: LyricsWordModel, tau: Double, te: Double?) -> [GhostEcho] {
        var out: [GhostEcho] = []
        // a faint copy just behind a word that is arriving
        if m.kind == .zoom || m.kind == .ghost || m.kind == .reveal {
            let u: Double = tau / (0.36 * m.speed)
            if u < 1 {
                let strength: Double = m.kind == .ghost ? 0.42 : 0.24
                out.append(GhostEcho(offset: CGPoint(x: 0.035, y: 0.02), scale: 0.96,
                                     alpha: strength * (1 - WordScaleAnimator.smooth(u))))
            }
        }
        // a copy left behind by a word that is leaving
        if let te = te, m.exitMode == .through {
            let u: Double = te / WordScaleAnimator.exitDuration(m.exitMode, next: m.nextKind, speed: m.exitSpeed)
            if u < 1 {
                if m.nextKind == .ghost {
                    out.append(GhostEcho(offset: CGPoint(x: -0.06, y: 0.035), scale: 0.88, alpha: 0.38 * (1 - u)))
                } else if m.nextKind == .directional {
                    out.append(GhostEcho(offset: CGPoint(x: -0.14, y: 0), scale: 1.0, alpha: 0.30 * (1 - u)))
                }
            }
        }
        return out
    }
}
