import CoreGraphics
import Foundation

// LyricsLayoutEngine: where each word sits and how big it is. Pure geometry, no drawing.
//
// The stage has three places, measured from the reference video: the word before (small, high), the word being sung
// (huge, centred), the word after (small, low). The animator moves a continuous "d" for every word: d = 0 is the big
// place, d = -1 the one before, d = +1 the one after. Everything here is a function of d, so a word halfway through a
// move is halfway between two places in size, height, brightness and reflectiveness all at once.

struct ChromeSlot {
    var y: CGFloat          // centre of the word's line, in points from the top
    var em: CGFloat         // font size in points
    var alpha: Float
    var dim: Float          // 0 = full chrome, 1 = most subdued
}

final class LyricsLayoutEngine {
    // The numbers below come from measuring the reference: a short word tops out near a fifth of the screen width per
    // em, a long one shrinks to fill about nine tenths of it; the small words are about a third of the big size.
    var bigMaxShare: CGFloat = 0.21         // biggest em, as a share of the view width
    var bigFitShare: CGFloat = 0.88         // a word never grows wider than this share of the view (room for the overshoot)
    var bigMaxHeightShare: CGFloat = 0.22   // and never taller than this share of the view height (the reference's tallest word is about a seventh of the screen)
    var smallShare: CGFloat = 0.072
    var smallFitShare: CGFloat = 0.60
    var yPrev: CGFloat = 0.33
    var yCurrent: CGFloat = 0.55
    var yNext: CGFloat = 0.77
    var yBeyond: CGFloat = 0.08             // spacing of the words that are two or more places away
    var prevAlpha: Float = 0.58
    var nextAlpha: Float = 0.74
    var smallDim: Float = 0.55

    private(set) var size: CGSize = .zero

    func resize(_ s: CGSize) { size = s }

    /// Font size in points for a word of the given width (in em) when it is the one being sung.
    func bigEm(widthEm: CGFloat) -> CGFloat {
        let w: CGFloat = max(size.width, 1)
        let byWidth: CGFloat = bigFitShare * w / max(widthEm, 0.5)
        return min(bigMaxShare * w, byWidth, bigMaxHeightShare * size.height)
    }

    func smallEm(widthEm: CGFloat) -> CGFloat {
        let w: CGFloat = max(size.width, 1)
        return min(smallShare * w, smallFitShare * w / max(widthEm, 0.5))
    }

    /// The slot for a word `d` places from the front.
    func slot(d: Double, widthEm: CGFloat) -> ChromeSlot {
        let h: CGFloat = size.height
        let a: Double = abs(d)
        let ac: Double = min(a, 1)
        let s: Double = ac * ac * (3 - 2 * ac)

        let big: CGFloat = bigEm(widthEm: widthEm)
        let small: CGFloat = smallEm(widthEm: widthEm)
        let em: CGFloat = big + (small - big) * CGFloat(s)

        var y: CGFloat
        if d <= -1 {
            y = yPrev + CGFloat(d + 1) * yBeyond
        } else if d <= 0 {
            y = yPrev + (yCurrent - yPrev) * CGFloat(d + 1)
        } else if d <= 1 {
            y = yCurrent + (yNext - yCurrent) * CGFloat(d)
        } else {
            y = yNext + CGFloat(d - 1) * yBeyond
        }

        let rest: Float = d < 0 ? prevAlpha : nextAlpha
        var alpha: Float = 1 + (rest - 1) * Float(s)
        if a > 1 { alpha = rest * Float(max(0, 1 - (min(a, 2) - 1))) }

        return ChromeSlot(y: y * h, em: em, alpha: alpha, dim: smallDim * Float(a > 1 ? 1 : s))
    }
}
