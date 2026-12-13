import CoreGraphics
import Foundation

// DynamicTextScaler: how big, how bright and how sharp a word is for where it is on the orbit. Pure functions, all
// continuous, so nothing ever jumps.
//
// The size curve is the reference's signature: the word at the bottom is about 1.0, the next one already only about 0.6,
// the sides about 0.45 and the top about a quarter. It is built from a gentle cosine (bigger toward the viewer) plus a
// narrow spike for the word that is arriving at the bottom.

struct DynamicTextScaler {
    /// Size of a word at angle `beta` from the bottom, as a share of the active size.
    func scale(beta: Double) -> Double {
        let b: Double = abs(beta)
        let gentle: Double = (1 + cos(b)) / 2
        let k: Double = b / 0.49
        let spike: Double = exp(-k * k)
        return 0.26 + 0.40 * gentle + 0.34 * spike
    }

    /// Size of a word that has passed the bottom and is flying toward the viewer.
    func flyScale(u: Double) -> Double {
        1 + 1.6 * min(-u, 1.3)
    }

    /// Opacity by rank: bright at the bottom, thinning toward the top where the words are tiny and faint.
    func alpha(u: Double) -> Double {
        if u < 0 {
            let t: Double = min(-u / 0.75, 1)
            return 1 - t * t * (3 - 2 * t)
        }
        let table: [(Double, Double)] = [(0, 1), (1, 0.9), (2, 0.66), (3, 0.5), (4, 0.34), (5, 0.18), (5.6, 0)]
        for i in 1..<table.count where u <= table[i].0 {
            let a: (Double, Double) = table[i - 1]
            let b: (Double, Double) = table[i]
            let t: Double = (u - a.0) / (b.0 - a.0)
            return a.1 + (b.1 - a.1) * t
        }
        return 0
    }

    /// Depth blur: a mip level. The word being sung is perfectly sharp; those further round are a little softer.
    func lod(beta: Double, u: Double) -> Double {
        if u <= 0 { return 0 }
        let t: Double = min(abs(beta) / Double.pi, 1)
        return 1.6 * t * t * (3 - 2 * t) * min(u, 1)
    }

    /// How much of the 3D thickness shows: the word being sung has depth, the others are flat.
    func depth(u: Double) -> Double {
        if u <= 0 { return max(0, 1 + u * 1.5) }
        return max(0, 1 - u * 1.6)
    }

    /// The biggest font size, in points, that keeps a word of this width inside its share of the orbit:
    /// the active word may span about 120 degrees of the outer ring (and 80 percent of the screen width); the others
    /// must stay within the room their side of the ring gives them, which is what keeps neighbours from colliding.
    func fontCap(u: Double, widthEm: CGFloat, rho: CGFloat, screenWidth: CGFloat) -> CGFloat {
        let w: CGFloat = max(widthEm, 0.5)
        let activeCap: CGFloat = min(2.09 * rho, 0.80 * screenWidth) / w
        let armCap: CGFloat = 1.25 * rho / w
        let t: Double = min(max(u, 0), 1)
        let s: CGFloat = CGFloat(t * t * (3 - 2 * t))
        return activeCap + (armCap - activeCap) * s
    }
}
