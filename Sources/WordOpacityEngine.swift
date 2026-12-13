// WordOpacityEngine.swift — Orbit lyric style
import SwiftUI

/// Opacity depends on where a word is on the orbit, not on one global fade.
enum WordOpacityEngine {
    static let active: CGFloat = 1.0
    static let justSung: CGFloat = 0.55

    static func upcoming(offset d: Int, angle: CGFloat) -> CGFloat {
        let base = 0.9 * exp(-0.13 * CGFloat(d - 1))                              // 0.9 near … ~0.25 far
        let entering = 1 - OrbitMath.smoothstep(6.5, 10.0, CGFloat(d))           // fades in at the far end
        let tail = 1 - OrbitMath.smoothstep(OrbitMath.rad(330), OrbitMath.rad(395), angle) // dissolves before the lower right
        return base * entering * tail
    }
}
