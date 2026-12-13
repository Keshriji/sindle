// WordRotationEngine.swift — Orbit lyric style
import SwiftUI

/// Every word is turned to the tangent of the ellipse at its position, then kept readable.
enum WordRotationEngine {
    /// Upcoming words (top-left → top → right): the raw tangent, which runs −20° … +90°.
    /// Past the lower right it is capped so a fading tail word never turns upside down.
    static func upcoming(_ g: OrbitGeometry, angle: CGFloat) -> CGFloat {
        min(g.tangentAngle(angle), OrbitMath.rad(100))
    }

    /// Words that have just been sung sit on the lower arc, where the raw tangent points
    /// right-to-left; subtracting π keeps them upright (a few degrees of lean).
    static func past(_ g: OrbitGeometry, angle: CGFloat) -> CGFloat {
        g.tangentAngle(angle) - .pi
    }

    /// The word being sung stands flat.
    static let focal: CGFloat = 0
}
