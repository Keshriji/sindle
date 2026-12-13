import CoreGraphics
import Foundation

// WordPerspectiveEngine: turns "word k is u places from the front" into everything the renderer needs: where it sits on
// the orbit, how big it is, how bright, how soft, how thick. It is the only place that combines the orbit geometry with
// the size rules, and it holds no state, so it can be asked about any moment (the animator asks twice per word to
// measure how fast it is moving).

struct OrbitalPose {
    var index: Int
    var u: Double
    var beta: Double            // angle of the word's centre from the bottom of the ring
    var rho: CGFloat            // radius of the path under the word's middle, points
    var em: CGFloat             // font size, points
    var alpha: Float
    var lod: Float              // depth blur
    var depth: Float            // 3D thickness, 0 to 1
    var center: CGPoint         // where the middle of the word is on screen
    var blur: SIMD2<Float> = SIMD2<Float>(0, 0)     // motion smear in points: x along the baseline, y toward the top of the letters
    var isActive: Bool
}

final class WordPerspectiveEngine {
    let orbit: SpiralOrbitEngine
    let scaler: DynamicTextScaler

    init(orbit: SpiralOrbitEngine, scaler: DynamicTextScaler = DynamicTextScaler()) {
        self.orbit = orbit
        self.scaler = scaler
    }

    func pose(index: Int, u: Double, widthEm: CGFloat) -> OrbitalPose {
        let g: SpiralGeometry = orbit.geometry
        let beta: Double = orbit.beta(u: u, index: index, widthEm: widthEm)
        let rho: CGFloat = orbit.rho(beta: beta, u: u)

        let rel: Double = u < 0 ? scaler.flyScale(u: u) : scaler.scale(beta: beta)
        var em: CGFloat = g.emActive * CGFloat(rel)
        let cap: CGFloat = scaler.fontCap(u: u, widthEm: widthEm, rho: u < 0 ? g.rhoOut : rho, screenWidth: g.size.width)
        if u >= 0 && em > cap { em = cap }                   // long words shrink to fit their room, never overflow

        return OrbitalPose(index: index, u: u, beta: beta, rho: rho, em: em,
                           alpha: Float(scaler.alpha(u: u)),
                           lod: Float(scaler.lod(beta: beta, u: u)),
                           depth: Float(scaler.depth(u: u)),
                           center: orbit.point(beta: beta, rho: rho),
                           isActive: abs(u) < 0.5)
    }

    /// The motion smear of a word that was at `previous` an instant ago, expressed along the word's own axes.
    func smear(now: OrbitalPose, previous: OrbitalPose, gain: Double, maxLength: CGFloat) -> SIMD2<Float> {
        let dx: CGFloat = now.center.x - previous.center.x
        let dy: CGFloat = now.center.y - previous.center.y
        // the baseline direction and the direction toward the top of the letters, at the word's own angle
        let tx: CGFloat = CGFloat(cos(now.beta)), ty: CGFloat = CGFloat(-sin(now.beta))
        let ux: CGFloat = CGFloat(-sin(now.beta)), uy: CGFloat = CGFloat(-cos(now.beta))
        var bx: CGFloat = (dx * tx + dy * ty) * CGFloat(gain)
        var by: CGFloat = (dx * ux + dy * uy) * CGFloat(gain)
        let len: CGFloat = (bx * bx + by * by).squareRoot()
        if len > maxLength {
            bx *= maxLength / len
            by *= maxLength / len
        }
        return SIMD2<Float>(Float(bx), Float(by))
    }
}
