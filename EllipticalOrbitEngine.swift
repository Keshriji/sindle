// EllipticalOrbitEngine.swift — Orbit lyric style
// Places every word. Upcoming words are packed along the ellipse by their real width (so they never
// overlap), the word being sung sits at the focal point, and sung words drop to the lower right.
// Between two whole-word states each word is blended, so movement is continuous.
import SwiftUI
import AppKit

final class OrbitTextMetrics {
    static let shared = OrbitTextMetrics()
    private var cache: [String: CGFloat] = [:]
    /// Width of `text` in em, measured in the bold system face (close enough across weights for packing).
    func widthPerEm(_ text: String) -> CGFloat {
        if let w = cache[text] { return w }
        let font = NSFont.systemFont(ofSize: 100, weight: .bold)
        let w = NSAttributedString(string: text, attributes: [.font: font]).size().width / 100
        cache[text] = w
        return w
    }
}

struct EllipticalOrbitEngine {
    var geometry: OrbitGeometry
    var typeScale: CGFloat = 1
    var gapEm: CGFloat = 0.42        // space between neighbouring words on the orbit, in em
    var lookAhead = 15               // how many upcoming words are on the orbit

    private struct Slot {
        var theta: CGFloat?
        var x: CGFloat, y: CGFloat, rotation: CGFloat, em: CGFloat, opacity: CGFloat
    }

    // MARK: slots for a whole-word state k ("word k is being sung")

    private func upcomingSlots(after k: Int, words: [OrbitWordModel]) -> [Int: Slot] {
        var out: [Int: Slot] = [:]
        var theta = geometry.startAngle
        var prevHalf: CGFloat = 0
        var j = max(0, k + 1)
        let last = min(words.count - 1, k + lookAhead + 1)
        while j <= last {
            let d = j - k
            let em = WordScaleEngine.em(offset: d, height: geometry.size.height) * typeScale
            let w = OrbitTextMetrics.shared.widthPerEm(words[j].text) * em
            if d > 1 { theta += (prevHalf + w / 2 + gapEm * em) / geometry.arcSpeed(theta) }
            let p = geometry.point(theta)
            out[j] = Slot(theta: theta, x: p.x, y: p.y,
                          rotation: WordRotationEngine.upcoming(geometry, angle: theta),
                          em: em, opacity: WordOpacityEngine.upcoming(offset: d, angle: theta))
            prevHalf = w / 2
            j += 1
        }
        return out
    }

    private func slot(_ j: Int, state k: Int, upcoming: [Int: Slot]) -> Slot {
        let d = j - k
        let h = geometry.size.height
        if d >= 1 {
            if let s = upcoming[j] { return s }
            let p = geometry.point(geometry.startAngle)               // not on the orbit yet: invisible
            return Slot(theta: nil, x: p.x, y: p.y, rotation: 0, em: 0.02 * h, opacity: 0)
        }
        if d == 0 {
            return Slot(theta: nil, x: geometry.focal.x, y: geometry.focal.y, rotation: WordRotationEngine.focal,
                        em: WordScaleEngine.em(offset: 0, height: h) * typeScale, opacity: WordOpacityEngine.active)
        }
        let a = d == -1 ? geometry.pastAngle : geometry.pastAngle2
        let p = geometry.point(a)
        return Slot(theta: nil, x: p.x, y: p.y, rotation: WordRotationEngine.past(geometry, angle: a),
                    em: WordScaleEngine.em(offset: d, height: h) * typeScale,
                    opacity: d == -1 ? WordOpacityEngine.justSung : 0)
    }

    // MARK: one frame

    func poses(progress p: Double, words: [OrbitWordModel]) -> [OrbitWordPose] {
        guard !words.isEmpty else { return [] }
        let k = Int(floor(p))
        let f = CGFloat(p - Double(k))
        let lo = max(0, k - 2), hi = min(words.count - 1, k + lookAhead)
        guard lo <= hi else { return [] }
        let a = upcomingSlots(after: k, words: words)
        let b = upcomingSlots(after: k + 1, words: words)
        var out: [OrbitWordPose] = []
        out.reserveCapacity(hi - lo + 1)
        for j in lo...hi {
            let sa = slot(j, state: k, upcoming: a)
            let sb = slot(j, state: k + 1, upcoming: b)
            var x: CGFloat, y: CGFloat
            var rot = OrbitMath.lerp(sa.rotation, sb.rotation, f)
            if let ta = sa.theta, let tb = sb.theta {
                // orbit → orbit: slide along the ellipse itself, not along a chord
                let th = OrbitMath.lerp(ta, tb, f)
                let pt = geometry.point(th)
                x = pt.x; y = pt.y
                rot = OrbitMath.lerp(sa.rotation, sb.rotation, f)
            } else {
                x = OrbitMath.lerp(sa.x, sb.x, f); y = OrbitMath.lerp(sa.y, sb.y, f)
            }
            let em = OrbitMath.lerp(sa.em, sb.em, f)
            let op = OrbitMath.lerp(sa.opacity, sb.opacity, f)
            guard op > 0.004, em > 1 else { continue }
            let focus = max(0, 1 - abs(CGFloat(j) - CGFloat(p)))
            out.append(OrbitWordPose(id: words[j].id, text: words[j].text, x: x, y: y,
                                     rotation: rot, em: em, opacity: op, focus: focus))
        }
        return out
    }
}
