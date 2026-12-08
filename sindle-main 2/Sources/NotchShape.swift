import SwiftUI

/// The island's outline. Attached to the notch, the top corners flare outwards in a concave curve (`ear`), the way the notch
/// itself meets the top edge of the screen, so the island looks like a part of it rather than a box stuck underneath.
/// Floating, there is no notch to join, so the top corners are ordinary rounded corners (`top`). The bottom corners are
/// always rounded (`bottom`). All three animate, so the flare grows as the island opens.
struct NotchShape: Shape {
    var ear: CGFloat
    var top: CGFloat
    var bottom: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(ear, AnimatablePair(top, bottom)) }
        set { ear = newValue.first; top = newValue.second.first; bottom = newValue.second.second }
    }

    func path(in r: CGRect) -> Path {
        let k: CGFloat = 0.5523                                  // a quarter circle as a cubic curve
        let e: CGFloat = max(0, min(ear, r.width / 4, r.height / 4))
        let b: CGFloat = max(0, min(bottom, (r.width - 2 * e) / 2, r.height - e))
        var p = Path()
        if e > 0.5 {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            // the right-hand flare: out of the top edge and down into the side
            p.addCurve(to: CGPoint(x: r.maxX - e, y: r.minY + e),
                       control1: CGPoint(x: r.maxX - k * e, y: r.minY),
                       control2: CGPoint(x: r.maxX - e, y: r.minY + e - k * e))
            p.addLine(to: CGPoint(x: r.maxX - e, y: r.maxY - b))
            p.addCurve(to: CGPoint(x: r.maxX - e - b, y: r.maxY),
                       control1: CGPoint(x: r.maxX - e, y: r.maxY - b + k * b),
                       control2: CGPoint(x: r.maxX - e - b + k * b, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + e + b, y: r.maxY))
            p.addCurve(to: CGPoint(x: r.minX + e, y: r.maxY - b),
                       control1: CGPoint(x: r.minX + e + b - k * b, y: r.maxY),
                       control2: CGPoint(x: r.minX + e, y: r.maxY - b + k * b))
            p.addLine(to: CGPoint(x: r.minX + e, y: r.minY + e))
            p.addCurve(to: CGPoint(x: r.minX, y: r.minY),
                       control1: CGPoint(x: r.minX + e, y: r.minY + e - k * e),
                       control2: CGPoint(x: r.minX + k * e, y: r.minY))
            p.closeSubpath()
        } else {
            let t: CGFloat = max(0, min(top, r.width / 2, r.height / 2))
            p.move(to: CGPoint(x: r.minX + t, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + t),
                       control1: CGPoint(x: r.maxX - t + k * t, y: r.minY),
                       control2: CGPoint(x: r.maxX, y: r.minY + t - k * t))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - b))
            p.addCurve(to: CGPoint(x: r.maxX - b, y: r.maxY),
                       control1: CGPoint(x: r.maxX, y: r.maxY - b + k * b),
                       control2: CGPoint(x: r.maxX - b + k * b, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + b, y: r.maxY))
            p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - b),
                       control1: CGPoint(x: r.minX + b - k * b, y: r.maxY),
                       control2: CGPoint(x: r.minX, y: r.maxY - b + k * b))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + t))
            p.addCurve(to: CGPoint(x: r.minX + t, y: r.minY),
                       control1: CGPoint(x: r.minX, y: r.minY + t - k * t),
                       control2: CGPoint(x: r.minX + t - k * t, y: r.minY))
            p.closeSubpath()
        }
        return p
    }
}
