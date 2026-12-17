import CoreGraphics
import Foundation

// SpiralOrbitEngine: the geometry of the orbit. No drawing, no timing.
//
// What the reference does, measured from its frames:
//   * Words sit on a circle in the upper middle of the screen. The word being sung is at the bottom of a big outer ring; the words still
//     to come sit on a smaller inner ring, so the path is a spiral that tightens away from the viewer.
//   * Each word has a side, fixed by its index in the song (even words on the left, odd on the right), and slides to the
//     bottom along that side. So consecutive words arrive from alternating sides.
//   * A word `u` places from the front sits about 45 degrees times u from the bottom.
//   * Letters follow the circle, tops toward the centre: horizontal at the bottom, rotated on the sides, upside down at
//     the top.
//   * A word that has just been sung flies on past the viewer: down, bigger, and gone.
//
// Everything is a function of u (the word's continuous distance from the front), so a word halfway through a move is
// halfway in angle, radius, size, brightness and sharpness at once.

struct SpiralGeometry {
    var size: CGSize
    var center: CGPoint
    var base: CGFloat           // the length everything scales from
    var rhoOut: CGFloat         // radius of the outer ring (the active word's)
    var rhoIn: CGFloat          // radius of the inner ring (the upcoming words')
    var emActive: CGFloat       // font size of the word being sung, in points

    init(size: CGSize) {
        self.size = size
        base = max(min(size.height, size.width * 0.66), 1)
        center = CGPoint(x: size.width * 0.5, y: size.height * 0.42)
        rhoOut = base * 0.27
        rhoIn = base * 0.14
        emActive = base * 0.105
    }
}

final class SpiralOrbitEngine {
    /// Radians between neighbouring ranks (45 degrees).
    var step: Double = 0.785
    /// How quickly the radius falls from the outer ring to the inner one as a word leaves the bottom (radians).
    var radiusFalloff: Double = 0.61
    /// How far past the viewer a finished word flies, in ranks.
    var flyOutRanks: Double = 1.3

    private(set) var geometry: SpiralGeometry = SpiralGeometry(size: CGSize(width: 1280, height: 800))

    func resize(_ s: CGSize) {
        if s.width > 1 && s.height > 1 && s != geometry.size { geometry = SpiralGeometry(size: s) }
    }

    /// Even words come in from the left (angle negative), odd words from the right.
    func side(of index: Int) -> Double { index % 2 == 0 ? -1 : 1 }

    /// Wide words are pushed a little further round so they do not crowd the one ahead of them (radians). It depends only
    /// on the word itself, so it never changes while the word is on screen.
    func spread(widthEm: CGFloat) -> Double {
        min(max((Double(widthEm) - 3.0) * 0.04, -0.05), 0.15)
    }

    /// The angle of the word's centre from the bottom of the ring, radians, positive to the right.
    func beta(u: Double, index: Int, widthEm: CGFloat) -> Double {
        if u <= 0 { return 0 }
        let s: Double = min(u, 1)
        let smooth: Double = s * s * (3 - 2 * s)
        return side(of: index) * (step * u + spread(widthEm: widthEm) * smooth)
    }

    /// The radius of the path at this angle: the outer ring at the bottom, easing to the inner ring.
    func rho(beta: Double, u: Double) -> CGFloat {
        let g: SpiralGeometry = geometry
        if u < 0 {
            // flying past the viewer: outward and down
            let t: Double = min(-u, flyOutRanks)
            return g.rhoOut * CGFloat(1 + 0.55 * t)
        }
        let k: Double = beta / radiusFalloff
        let boost: Double = exp(-k * k)
        return g.rhoIn + (g.rhoOut - g.rhoIn) * CGFloat(boost)
    }

    /// Screen position of a point on the path.
    func point(beta: Double, rho: CGFloat) -> CGPoint {
        CGPoint(x: geometry.center.x + CGFloat(sin(beta)) * rho, y: geometry.center.y + CGFloat(cos(beta)) * rho)
    }
}
