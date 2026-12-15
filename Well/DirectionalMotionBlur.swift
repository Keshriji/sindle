import Foundation
import CoreGraphics

// DirectionalMotionBlur: the blur is not a style applied to a word, it is measured from how the word actually moved
// during a short exposure (the position a moment ago against now). A word sliding sideways smears sideways, one
// moving up or down smears vertically, and a word standing still is perfectly sharp. The zoom (radial) part of the
// blur is ZoomBlurEffect. Strength is the setting; 0 turns all blur off.

enum DirectionalMotionBlur {
    /// The smear in points (the trail points back toward where the word was), limited to a readable length.
    static func vector(now: CGPoint, before: CGPoint, em: Double, gain: Double) -> SIMD2<Float> {
        if gain <= 0.001 { return SIMD2<Float>(0, 0) }
        var dx: Double = Double(now.x - before.x) * gain
        var dy: Double = Double(now.y - before.y) * gain
        let len: Double = (dx * dx + dy * dy).squareRoot()
        let maxLen: Double = em * 1.2
        if len > maxLen {
            dx *= maxLen / len
            dy *= maxLen / len
        }
        return SIMD2<Float>(Float(dx), Float(dy))
    }
}
