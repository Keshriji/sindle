// WordScaleEngine.swift — Orbit lyric style
import SwiftUI

/// Font size (em, in points) for a word `offset` places from the word being sung.
/// Sizes are fractions of the view height, measured from the reference video.
enum WordScaleEngine {
    static let active: CGFloat = 0.105
    static func em(offset d: Int, height h: CGFloat) -> CGFloat {
        switch d {
        case 0:  return active * h
        case -1: return 0.050 * h
        case ..<(-1): return 0.040 * h
        default: // upcoming: shrink steadily along the orbit
            return max(0.020, 0.052 * exp(-0.085 * CGFloat(d - 1))) * h
        }
    }

    /// Heavier type the nearer a word is to the focal point.
    static func weight(forEmFraction f: CGFloat) -> Font.Weight {
        if f > 0.085 { return .heavy }
        if f > 0.055 { return .bold }
        if f > 0.034 { return .semibold }
        return .medium
    }
}
