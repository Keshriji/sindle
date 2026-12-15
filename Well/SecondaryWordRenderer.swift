import Foundation
import CoreGraphics

// SecondaryWordRenderer: the occasional smaller word near the main one (in the reference, "gotta" above a large "I").
//
// Two things make secondary words:
//   * automatically, a word that follows a very narrow one starts above it (LyricsTransitionCoordinator sets `liftEm`
//     and WordPositionAnimator moves it), so the pair reads as a small word over a large one for an instant;
//   * explicitly, a lyric item that carries `secondary` text, drawn here as a much smaller, slightly dimmer line just
//     above the main word for as long as the main word is on screen.

enum SecondaryWordRenderer {
    /// The layer for the model's secondary text, positioned relative to the main word's layer. Nil when there is none.
    static func layer(for m: LyricsWordModel, main: KineticLayer) -> KineticLayer? {
        guard let text = m.secondary, !text.isEmpty else { return nil }
        var l: KineticLayer = main
        l.text = text
        l.em = main.em * 0.20
        l.center = CGPoint(x: main.center.x, y: main.center.y - main.em * 0.62)
        l.alpha = main.alpha * 0.8
        l.zoom = 0
        l.smear = SIMD2<Float>(0, 0)
        return l
    }
}
