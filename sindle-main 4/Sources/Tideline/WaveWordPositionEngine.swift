// WaveWordPositionEngine.swift — Tideline
// Lays the words out as one line riding the wave. The word being sung is centred, large and lifted above
// the line; words before it climb in size toward it; words after it are small and sit on the wave.
// Every word leans with the wave's tangent. Uses OrbitLyricsTimelineEngine's `progress` (5.0 = word 5 sung).
import SwiftUI

struct WaveWordPose: Identifiable {
    let id: Int
    let text: String
    var x: CGFloat, y: CGFloat
    var rotation: CGFloat      // radians
    var em: CGFloat            // font size (pt)
    var opacity: CGFloat
    var offset: CGFloat        // j − progress: 0 = being sung, <0 sung, >0 coming
}

struct WaveWordPositionEngine {
    let wave: LyricsWaveEngine
    var typeScale: CGFloat = 1
    var gapEm: CGFloat = 0.28
    var anchorX: CGFloat = 0.5           // where the sung word is centred (fraction of width)

    /// Font size (fraction of height) by signed offset from the sung word, piecewise linear.
    static func emFraction(_ d: CGFloat) -> CGFloat {
        let pts: [(CGFloat, CGFloat)] = [(-5, 0.030), (-4, 0.032), (-3, 0.038), (-2, 0.052), (-1, 0.074),
                                         (0, 0.100), (1, 0.036), (2, 0.034), (3, 0.032), (8, 0.030)]
        if d <= pts[0].0 { return pts[0].1 }
        for i in 1..<pts.count where d <= pts[i].0 {
            let (a, b) = (pts[i - 1], pts[i]); let t = (d - a.0) / (b.0 - a.0)
            return a.1 + (b.1 - a.1) * t
        }
        return pts[pts.count - 1].1
    }

    static func baseOpacity(_ d: CGFloat) -> CGFloat {
        if d >= 0 { return d < 1 ? 1 - 0.12 * d : max(0.62, 0.88 - 0.05 * (d - 1)) }
        return max(0.50, 1 + 0.15 * d)       // 0 → 1, −1 → .85, −2 → .70, −3 → .55
    }

    private func em(_ d: Int) -> CGFloat { Self.emFraction(CGFloat(d)) * wave.size.height * typeScale }

    /// x of each visible word's centre when word `k` is the one being sung.
    private func layout(state k: Int, words: [OrbitWordModel]) -> [Int: CGFloat] {
        var out: [Int: CGFloat] = [:]
        let W = wave.size.width
        let cx = W * anchorX
        func width(_ j: Int, _ e: CGFloat) -> CGFloat { OrbitTextMetrics.shared.widthPerEm(words[j].text) * e }

        var rightEdge = cx, leftEdge = cx
        var prevEm = em(0)
        if k >= 0 && k < words.count {
            out[k] = cx
            let w = width(k, em(0)); rightEdge = cx + w / 2; leftEdge = cx - w / 2
        }
        var j = k + 1
        while j < words.count && j <= k + 16 {
            let e = em(j - k), w = width(j, e)
            let c = rightEdge + gapEm * max(e, prevEm) + w / 2
            out[j] = c; rightEdge = c + w / 2; prevEm = e
            if c - w / 2 > W * 1.05 { break }
            j += 1
        }
        prevEm = em(0)
        j = k - 1
        while j >= 0 && j >= k - 16 {
            let e = em(j - k), w = width(j, e)
            let c = leftEdge - gapEm * max(e, prevEm) - w / 2
            out[j] = c; leftEdge = c - w / 2; prevEm = e
            if c + w / 2 < -W * 0.05 { break }
            j -= 1
        }
        return out
    }

    private func edgeFade(_ x: CGFloat) -> CGFloat {
        let W = wave.size.width
        return OrbitMath.smoothstep(0.015 * W, 0.12 * W, x) * (1 - OrbitMath.smoothstep(0.88 * W, 0.985 * W, x))
    }

    func poses(progress p: Double, words: [OrbitWordModel], time t: Double, energy: CGFloat) -> [WaveWordPose] {
        guard !words.isEmpty else { return [] }
        let H = wave.size.height
        let k = Int(floor(p)); let f = CGFloat(p - Double(k))
        let a = layout(state: k, words: words), b = layout(state: k + 1, words: words)
        var out: [WaveWordPose] = []
        let lo = max(0, k - 16), hi = min(words.count - 1, k + 17)
        guard lo <= hi else { return [] }
        for j in lo...hi {
            guard let xa = a[j] ?? b[j], let xb = b[j] ?? a[j] else { continue }
            let x = OrbitMath.lerp(xa, xb, f)
            let d = CGFloat(Double(j) - p)
            let e = Self.emFraction(d) * H * typeScale
            let op = Self.baseOpacity(d) * edgeFade(x)
            guard op > 0.01 else { continue }
            let activeness = max(0, 1 - abs(d))
            let sung = max(0, 1 - abs(d + 1))
            let lift = 0.020 * H * activeness + 0.008 * H * sung
            let waveY = wave.primaryY(atX: x, t: t, energy: energy)
            let y = waveY - (0.42 * e + lift)
            let lean = wave.slopeAngle(atX: x, t: t, energy: energy) * (1 - 0.65 * activeness)
            out.append(WaveWordPose(id: words[j].id, text: words[j].text, x: x, y: y, rotation: lean,
                                    em: e, opacity: op, offset: d))
        }
        return out
    }
}
