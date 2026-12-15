// LyricConstellationEngine.swift — Polaris
// Turns the song's words into a network and computes every frame from ONE number: the lyric progress
// (5.0 = word 5 is being sung, 5.4 = word 6 is 40% of the way in). Because nothing is stored between
// frames, seeking, pausing and track changes can never desynchronise it from the music.
//
//  • every word is a node; each new node joins the previous word plus 0–2 nearby/earlier nodes
//  • words are grouped into phrases; a phrase's network grows word by word, then collapses as the next begins
//  • the whole network is re-fitted as it grows, so it sometimes sprawls across the screen and
//    sometimes shrinks to a few nodes (or one) in the middle
import SwiftUI

final class LyricConstellationEngine {
    let words: [OrbitWordModel]
    private(set) var groups: [Range<Int>] = []
    private(set) var nodes: [ConstellationNode] = []

    // Tuning
    var maxNodesPerGroup = 22
    var maxLinesPerGroup = 4
    var phraseGap: TimeInterval = 1.6
    var typeScale: CGFloat = 1

    init(words: [OrbitWordModel]) {
        self.words = words
        buildGroups()
        buildNodes()
    }

    // MARK: - Build

    private func buildGroups() {
        guard !words.isEmpty else { return }
        var start = 0
        var firstLine = words[0].lineIndex
        for i in 1..<max(1, words.count) where i < words.count {
            let gap = words[i].start - words[i - 1].end
            let tooMany = i - start >= maxNodesPerGroup
            let newLine = words[i].lineIndex != words[i - 1].lineIndex
            let tooManyLines = newLine && words[i].lineIndex - firstLine >= maxLinesPerGroup
            if gap > phraseGap || tooMany || tooManyLines {
                groups.append(start..<i); start = i; firstLine = words[i].lineIndex
            }
        }
        groups.append(start..<words.count)
    }

    /// Deterministic pseudo-random in 0…1 (the same song always gets the same network).
    private func rnd(_ i: Int, _ salt: Int) -> CGFloat {
        var x = UInt64(truncatingIfNeeded: i &* 7919 &+ salt &* 104729 &+ 12345)
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        x = x ^ (x >> 31)
        return CGFloat(Double(x % 100_000) / 100_000.0)
    }

    /// Distance in screen-ish units (x layout units are ~2× wider than y units on screen).
    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot((a.x - b.x) * 2.08, (a.y - b.y) * 0.5) }

    private func buildNodes() {
        nodes = []
        for (gi, range) in groups.enumerated() {
            for i in range {
                let l = i - range.lowerBound
                let salt = gi * 31 + 7
                // Try several candidate spots near this word's place along the chain and keep the one that
                // sits furthest from the existing nodes (so the network stays open and readable) while
                // staying within reach of the previous word.
                let baseX = CGFloat(l) * 0.05
                var pos = CGPoint(x: baseX, y: 0.5)
                var bestScore = -CGFloat.greatestFiniteMagnitude
                for t in 0..<8 {
                    let cand = CGPoint(x: baseX + (rnd(i, salt + 10 + t * 3) - 0.5) * 0.24,
                                       y: 0.06 + 0.88 * rnd(i, salt + 11 + t * 3))
                    guard l > 0 else { pos = CGPoint(x: baseX, y: 0.2 + 0.6 * rnd(i, salt + 1)); break }
                    var minD = CGFloat.greatestFiniteMagnitude
                    for j in range.lowerBound..<i { minD = min(minD, dist(nodes[j].layout, cand)) }
                    let dPrev = dist(nodes[i - 1].layout, cand)
                    let score = minD - max(0, dPrev - 0.30) * 2 - max(0, 0.10 - dPrev) * 3
                    if score > bestScore { bestScore = score; pos = cand }
                }

                var parents: [Int] = []
                if l > 0 {
                    parents.append(i - 1)
                    // 0–2 extra links to the nearest recent nodes → compact triangles
                    let r = rnd(i, salt + 3)
                    let extra = r < 0.35 ? 0 : (r < 0.90 ? 1 : 2)
                    let lo = max(range.lowerBound, i - 8)
                    let candidates = (lo..<(i - 1)).sorted { dist(nodes[$0].layout, pos) < dist(nodes[$1].layout, pos) }
                    for c in candidates.prefix(extra) { parents.append(c) }
                    // rarely, a long angular reach back across the network
                    if l > 8 && rnd(i, salt + 4) < 0.10 {
                        let far = range.lowerBound + Int(rnd(i, salt + 5) * CGFloat(l - 8))
                        if !parents.contains(far) { parents.append(far) }
                    }
                }
                nodes.append(ConstellationNode(index: i, group: gi, local: l, layout: pos, parents: parents,
                                               labelSide: Int(rnd(i, salt + 6) * 4) % 4,
                                               bigPlacement: { let v = rnd(i, salt + 7); return v < 0.68 ? 0 : (v < 0.84 ? 1 : 2) }()))
            }
        }
    }

    // MARK: - Fitting

    private struct Fit { var lcx: CGFloat; var lcy: CGFloat; var s: CGFloat }

    /// Natural size: layout x 0…1 ≈ 1.2 × width, y 0…1 ≈ 0.46 × height.
    private func natural(_ size: CGSize) -> (CGFloat, CGFloat) { (size.width * 1.3, size.height * 0.50) }

    /// Fit for "word at local index kk is being sung" (nodes up to kk+1 are showing).
    private func fit(_ range: Range<Int>, _ kk: Int, _ size: CGSize) -> Fit {
        let n = range.count
        let v = min(n, max(1, kk + 2))
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = minX, maxY = maxX
        for i in range.lowerBound..<(range.lowerBound + v) {
            let p = nodes[i].layout
            minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let (nx, ny) = natural(size)
        let bw = (maxX - minX) * nx, bh = (maxY - minY) * ny
        var s: CGFloat = 1
        if bw > size.width * 0.62 { s = min(s, size.width * 0.62 / bw) }
        if bh > size.height * 0.42 { s = min(s, size.height * 0.42 / bh) }
        return Fit(lcx: (minX + maxX) / 2, lcy: (minY + maxY) / 2, s: max(0.45, s))
    }

    private func smooth(_ a: Double, _ b: Double, _ x: Double) -> CGFloat {
        let t = min(1, max(0, (x - a) / (b - a))); return CGFloat(t * t * (3 - 2 * t))
    }

    // MARK: - One frame

    func frame(progress p: Double, size: CGSize) -> ConstellationFrame {
        var out = ConstellationFrame()
        guard !words.isEmpty, size.width > 1 else { return out }
        let W = size.width, H = size.height
        let (nx, ny) = natural(size)
        let hScale = H / 900

        for (gi, range) in groups.enumerated() {
            let first = range.lowerBound, last = range.upperBound - 1
            let aIn = gi == 0 ? 1 : smooth(Double(first) - 0.8, Double(first) - 0.1, p)
            let aOut = gi == groups.count - 1 ? 1 : 1 - smooth(Double(last) + 0.25, Double(last) + 0.95, p)
            let ga = aIn * aOut
            if ga < 0.01 { continue }

            // smooth re-fit between the two whole-word states around p
            let base = floor(p), f = CGFloat(p - base)
            let kk = Int(base) - first
            let fa = fit(range, kk, size), fb = fit(range, kk + 1, size)
            let T = Fit(lcx: OrbitMath.lerp(fa.lcx, fb.lcx, f), lcy: OrbitMath.lerp(fa.lcy, fb.lcy, f), s: OrbitMath.lerp(fa.s, fb.s, f))
            func px(_ lp: CGPoint) -> CGPoint {
                CGPoint(x: W * 0.47 + (lp.x - T.lcx) * nx * T.s, y: H * 0.47 + (lp.y - T.lcy) * ny * T.s)
            }

            // positions (nodes glide out from their parent as they appear)
            var spawn: [Int: CGFloat] = [:]
            var pos: [Int: CGPoint] = [:]
            for i in range {
                let sp = smooth(Double(i) - 1.8, Double(i) - 0.8, p)
                if sp <= 0 { continue }
                let n = nodes[i]
                let from = n.parents.first.map { nodes[$0].layout } ?? n.layout
                let lp = CGPoint(x: OrbitMath.lerp(from.x, n.layout.x, sp), y: OrbitMath.lerp(from.y, n.layout.y, sp))
                spawn[i] = sp; pos[i] = px(lp)
            }

            for i in range {
                guard let sp = spawn[i], let pt = pos[i] else { continue }
                let n = nodes[i]
                let d = CGFloat(Double(i) - p)
                let act = max(0, 1 - abs(d))
                let a = act * act * (3 - 2 * act)
                let ring: CGFloat = d < -1 ? 0 : d < 0 ? 1 + d : d < 1 ? 1 - 0.5 * d : d < 2 ? 0.5 * (2 - d) : 0

                out.nodes.append(ConstellationDrawNode(index: i, position: pt, alpha: ga * min(1, sp * 1.6),
                                                       activeness: a, ring: ring, offset: d))

                // edges grow from the parent toward this node
                for par in n.parents {
                    guard let pp = pos[par] else { continue }
                    let end = CGPoint(x: OrbitMath.lerp(pp.x, pt.x, sp), y: OrbitMath.lerp(pp.y, pt.y, sp))
                    let da = CGFloat(Double(par) - p)
                    let touches = abs(d) < 0.8 || abs(da) < 0.8
                    let ghost = d > 0.5
                    out.edges.append(ConstellationDrawEdge(a: pp, b: end, alpha: ga * min(1, sp * 1.4) * (ghost ? 0.55 : 0.92),
                                                           selected: touches))
                }

                // label: a word stays large for a while after it is sung, then settles into a small label
                let sa: CGFloat = d >= 0 ? max(0, 1 - d) : pow(max(0, 1 + d / 2.2), 1.2)
                let size01 = sa * sa * (3 - 2 * sa)
                let em: CGFloat = {
                    let small = 0.024 * H * typeScale
                    let wpe = OrbitTextMetrics.shared.widthPerEm(words[i].text)
                    let big = max(0.035 * H, min(0.052 * H * typeScale, 0.40 * W / max(1, wpe)))
                    return OrbitMath.lerp(small, big, size01)
                }()
                let w = OrbitTextMetrics.shared.widthPerEm(words[i].text) * em
                let s = hScale
                let smallOff: CGPoint = {
                    switch n.labelSide {
                    case 0: return CGPoint(x: w / 2 + 7 * s, y: 14 * s)
                    case 1: return CGPoint(x: -w / 2 - 7 * s, y: 14 * s)
                    case 2: return CGPoint(x: 0, y: -16 * s)
                    default: return CGPoint(x: 0, y: 18 * s)
                    }
                }()
                let bigOff: CGPoint = {
                    switch n.bigPlacement {
                    case 1: return CGPoint(x: w / 2 + 0.055 * H, y: 0.004 * H)
                    case 2: return CGPoint(x: 0, y: -0.085 * H)
                    default: return CGPoint(x: 0, y: 0.085 * H)
                    }
                }()
                var c = CGPoint(x: pt.x + OrbitMath.lerp(smallOff.x, bigOff.x, size01), y: pt.y + OrbitMath.lerp(smallOff.y, bigOff.y, size01))
                let margin = 0.02 * W
                c.x = min(max(c.x, w / 2 + margin), W - w / 2 - margin)
                c.y = min(max(c.y, 0.05 * H), 0.97 * H)
                // sung words fade slowly; the next word waits as a dim ghost
                let op: CGFloat = d < 0 ? max(0.62, 1 + 0.045 * d) : (d < 1 ? 1 : 0.65)
                out.labels.append(LyricNodeLabel(index: i, text: words[i].text, center: c, em: em,
                                                 opacity: ga * min(1, sp * 1.6) * op, activeness: size01))
            }
        }
        return out
    }
}
