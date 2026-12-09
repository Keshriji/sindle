import SwiftUI
import AppKit

// Web: lock-screen lyric style 7. A port of the approved preview page (web-effect.html); the numbers are the same.
//
//  Words    a white spider hangs at the right of a spider's web. Each word of the line lands on its own spot of the web:
//           a bright silk strand shoots from the spider to it, a ring pulses round it and its label turns bold. Earlier
//           words stay as small labels with a thinner strand. The last word of a line swells huge with a glow.
//  Spider   traced from the reference recording (WebSpiderData). Its horns unfold as the line goes on, a second horn
//           grows on each side, and a long walking leg grows out of its left side near the end.
//  Backdrop the album cover, softly blurred, with slow translucent colour taken from the cover drifting across it.
//
// Everything is measured in "design units" (the size the reference was drawn at) and scaled to the screen.

// MARK: - the numbers

enum WebSpec {
    /// Where words can sit, measured from the spider's chest. 0-4 outer ring, 5-8 middle ring, 9-11 inner ring, 12-14 near the spider.
    static let slots: [CGPoint] = [
        CGPoint(x: -165, y: -335), CGPoint(x: -360, y: -223), CGPoint(x: -453, y: -55), CGPoint(x: -437, y: 112), CGPoint(x: -285, y: 290),
        CGPoint(x: -280, y: -172), CGPoint(x: -353, y: -42), CGPoint(x: -340, y: 88), CGPoint(x: -222, y: 227),
        CGPoint(x: -197, y: -120), CGPoint(x: -248, y: -28), CGPoint(x: -240, y: 63),
        CGPoint(x: 10, y: -130), CGPoint(x: 110, y: 75), CGPoint(x: 150, y: -235)
    ]
    static let rings: [[Int]] = [[0, 1, 2, 3, 4], [5, 6, 7, 8], [9, 10, 11]]
    static let radials: [[Int]] = [[0], [1, 5, 9], [2, 6, 10], [3, 7, 11], [4, 8]]
    static let maxWords: Int = 15              // one web holds this many words; a longer line becomes two webs
    static let lead: Double = 0.6              // the web appears this long before its first word
    static let tail: Double = 1.1              // the last word stays huge for this long
    static let outro: Double = 0.55            // and then the web fades for this long
    static let fadeIn: Double = 0.35
    static let openTime: Double = 6.0          // the spider opens all its legs over this long, then keeps them open
    static let smallSize: CGFloat = 26
    static let bigSize: CGFloat = 42
    static let hugeSize: CGFloat = 114
    static let cream = Color(red: 1.0, green: 0.925, blue: 0.847)
}

struct WebWord {
    let text: String
    let start: Double
    let global: Int            // number of the word in the whole song, for the colour setting
}

struct WebLine {
    let words: [WebWord]
    let slots: [Int]
    let origin: Double         // the web appears
    let end: Double            // the web is gone
}

/// Small repeatable random numbers (the same generator as the preview page), so a line always gets the same layout.
struct WebRNG {
    var a: UInt32
    mutating func next() -> Double {
        a = a &+ 0x6D2B79F5
        var t: UInt32 = (a ^ (a >> 15)) &* (1 | a)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4294967296.0
    }
}

enum WebLayout {
    /// Which spot each word of the line takes: the first on the outer ring, the last near the middle, the rest shuffled.
    static func slots(seed: Int, count n: Int) -> [Int] {
        var r = WebRNG(a: UInt32(truncatingIfNeeded: seed &* 97 &+ 13))
        let outer: [Int] = [4, 3, 0, 1, 2]
        let ends: [Int] = [11, 10, 13, 11, 14]
        let first: Int = outer[min(4, Int(r.next() * 5))]
        var rest: [Int] = (0..<WebSpec.slots.count).filter { $0 != first }
        var i: Int = rest.count - 1
        while i > 0 {
            let j: Int = min(i, Int(r.next() * Double(i + 1)))
            rest.swapAt(i, j)
            i -= 1
        }
        let last: Int = ends[min(4, Int(r.next() * 5))]
        rest = rest.filter { $0 != last }
        var out: [Int] = [first]
        out.append(contentsOf: rest.prefix(max(0, n - 2)))
        if n > 1 { out.append(last) }
        return Array(out.prefix(n))
    }
}

// MARK: - the spider

enum WebSpider {
    static let body: Path = polygon(WebSpiderData.body)
    static let leftOuter: Path = polygon(WebSpiderData.leftOuterHorn)
    static let rightOuter: Path = polygon(WebSpiderData.rightOuterHorn)
    static let rootLeftInner: CGPoint = rightmost(WebSpiderData.leftHornStart)
    static let rootRightInner: CGPoint = leftmost(WebSpiderData.rightHornStart)
    static let rootLeftOuter: CGPoint = rightmost(WebSpiderData.leftOuterHorn)
    static let rootRightOuter: CGPoint = leftmost(WebSpiderData.rightOuterHorn)
    static let ink = Color(red: 0.082, green: 0.035, blue: 0.016)

    private static func rightmost(_ a: [CGPoint]) -> CGPoint {
        a.reduce(a[0]) { $1.x > $0.x ? $1 : $0 }
    }

    private static func leftmost(_ a: [CGPoint]) -> CGPoint {
        a.reduce(a[0]) { $1.x < $0.x ? $1 : $0 }
    }

    static func polygon(_ a: [CGPoint]) -> Path {
        var p = Path()
        for (i, q) in a.enumerated() {
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }

    /// A horn part-way between its first shape and its fully grown one.
    static func blend(_ a: [CGPoint], _ b: [CGPoint], _ s: Double) -> Path {
        let k = CGFloat(s)
        var p = Path()
        let n: Int = min(a.count, b.count)
        for i in 0..<n {
            let q = CGPoint(x: a[i].x + (b[i].x - a[i].x) * k, y: a[i].y + (b[i].y - a[i].y) * k)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }

    /// The walking leg, grown to the fraction `g` of its length, as a tapering shape.
    static func leg(_ g: Double) -> Path? {
        let pts = WebSpiderData.leg
        if pts.count < 2 { return nil }
        let total: Int = pts.count - 1
        let f: Double = g * Double(total)
        let k: Int = min(total, Int(f))
        let u: CGFloat = CGFloat(f - Double(k))
        var use: [(x: CGFloat, y: CGFloat, w: CGFloat)] = Array(pts[0...k])
        if k < total {
            let a = pts[k]
            let b = pts[k + 1]
            use.append((x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u, w: a.w + (b.w - a.w) * u))
        }
        let n: Int = use.count
        if n < 2 { return nil }
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for i in 0..<n {
            let a = use[max(0, i - 1)]
            let b = use[min(n - 1, i + 1)]
            var dx: CGFloat = b.x - a.x
            var dy: CGFloat = b.y - a.y
            let l: CGFloat = max(0.0001, hypot(dx, dy))
            dx /= l
            dy /= l
            let taper: CGFloat = min(1, CGFloat(n - i) / 3 + 0.35)
            let w: CGFloat = max(1.1, use[i].w / 2) * taper
            left.append(CGPoint(x: use[i].x - dy * w, y: use[i].y + dx * w))
            right.append(CGPoint(x: use[i].x + dy * w, y: use[i].y - dx * w))
        }
        var p = Path()
        for (i, q) in left.enumerated() {
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        for q in right.reversed() { p.addLine(to: q) }
        p.closeSubpath()
        return p
    }

    private static func smooth(_ v: Double) -> Double {
        let x: Double = min(1, max(0, v))
        return x * x * (3 - 2 * x)
    }

    private static func draw(_ c: GraphicsContext, _ path: Path, _ fill: GraphicsContext.Shading, _ alpha: Double) {
        var d = c
        d.opacity = alpha
        d.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 4.4, lineJoin: .round))
        d.fill(path, with: fill)
    }

    /// A horn that grows from its root and rocks a little when a word lands.
    private static func part(_ c: GraphicsContext, _ path: Path, root: CGPoint, k: Double, rock: Double,
                             fill: GraphicsContext.Shading, alpha: Double) {
        if k < 0.01 { return }
        var d = c
        d.translateBy(x: root.x, y: root.y)
        d.rotate(by: .radians(rock))
        d.scaleBy(x: CGFloat(k), y: CGFloat(k))
        d.translateBy(x: -root.x, y: -root.y)
        draw(d, path, fill, alpha * min(1, k * 1.6))
    }

    /// `p` is how far through the line the singer is (0...1); `wob` the shake of a word that has just landed.
    static func render(_ c: GraphicsContext, progress p: Double, wob: Double, alpha: Double) {
        let s: Double = smooth((p - 0.1) / 0.7)
        let t2: Double = smooth((p - 0.3) / 0.18)
        let t3: Double = smooth((p - 0.5) / 0.18)
        let g: Double = smooth((p - 0.6) / 0.32)
        let rock: Double = wob * 0.03
        let fill: GraphicsContext.Shading = .linearGradient(
            Gradient(colors: [Color(red: 0.965, green: 0.957, blue: 0.949), Color(red: 0.804, green: 0.796, blue: 0.796)]),
            startPoint: CGPoint(x: 0, y: -95), endPoint: CGPoint(x: 30, y: 95))
        if g > 0.01, let lp = leg(g) { draw(c, lp, fill, alpha) }
        part(c, blend(WebSpiderData.leftHornStart, WebSpiderData.leftHornFull, s), root: rootLeftInner, k: 1, rock: rock, fill: fill, alpha: alpha)
        part(c, blend(WebSpiderData.rightHornStart, WebSpiderData.rightHornFull, s), root: rootRightInner, k: 1, rock: rock, fill: fill, alpha: alpha)
        part(c, leftOuter, root: rootLeftOuter, k: t2, rock: rock, fill: fill, alpha: alpha)
        part(c, rightOuter, root: rootRightOuter, k: t3, rock: rock, fill: fill, alpha: alpha)
        draw(c, body, fill, alpha)
    }
}

// MARK: - the words and the web

final class WebStageModel {
    private(set) var lines: [WebLine] = []
    let head = MistPlayhead()

    var isEmpty: Bool { lines.isEmpty }

    func configure(lines src: [LyricLine]) {
        var out: [WebLine] = []
        var global: Int = 0
        var chunk: Int = 0
        for (i, line) in src.enumerated() {
            let texts: [String] = line.s.split(separator: " ").map(String.init)
            if texts.isEmpty { continue }
            let start: Double = line.t
            let end: Double = i + 1 < src.count ? src[i + 1].t : start + 4
            let span: Double = max(0.6, (end - start) * 0.92)
            let weights: [Double] = texts.map { Double(max($0.count, 2)) }
            let total: Double = weights.reduce(0, +)
            var all: [WebWord] = []
            var acc: Double = 0
            for (g, w) in texts.enumerated() {
                all.append(WebWord(text: w, start: start + span * acc / total, global: global + g))
                acc += weights[g]
            }
            global += texts.count
            var from: Int = 0
            while from < all.count {
                let part: [WebWord] = Array(all[from..<min(all.count, from + WebSpec.maxWords)])
                from += WebSpec.maxWords
                let last: Double = part[part.count - 1].start
                let isLastChunk: Bool = from >= all.count
                let stop: Double = isLastChunk ? end : last + 1.2
                out.append(WebLine(words: part,
                                   slots: WebLayout.slots(seed: chunk, count: part.count),
                                   origin: part[0].start - WebSpec.lead,
                                   end: min(stop, last + WebSpec.tail + WebSpec.outro)))
                chunk += 1
            }
        }
        lines = out
    }

    private func clamp(_ v: Double) -> Double { min(1, max(0, v)) }

    // MARK: silk

    /// One strand of silk from the spider's chest to a spot, thick at the spider and thin at the word.
    private func strand(_ c: inout GraphicsContext, to p: CGPoint, grown g: Double, width w: Double, alpha: Double, bow: Double) {
        if g <= 0 { return }
        let len: Double = max(1, Double(hypot(p.x, p.y)))
        let nx: Double = -Double(p.y) / len
        let ny: Double = Double(p.x) / len
        let cx: Double = Double(p.x) / 2 + nx * len * bow
        let cy: Double = Double(p.y) / 2 + ny * len * bow
        let steps: Int = 18
        var pts: [CGPoint] = []
        for i in 0...steps {
            let u: Double = g * Double(i) / Double(steps)
            let v: Double = 1 - u
            pts.append(CGPoint(x: v * v * -6 + 2 * v * u * cx + u * u * Double(p.x),
                               y: v * v * 2 + 2 * v * u * cy + u * u * Double(p.y)))
        }
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for i in 0...steps {
            let a: CGPoint = pts[max(0, i - 1)]
            let b: CGPoint = pts[min(steps, i + 1)]
            var dx: Double = Double(b.x - a.x)
            var dy: Double = Double(b.y - a.y)
            let l: Double = max(0.0001, hypot(dx, dy))
            dx /= l
            dy /= l
            let k: Double = 1 - Double(i) / Double(steps) * g
            let hw: Double = (0.7 + w * pow(k, 1.5)) / 2
            left.append(CGPoint(x: Double(pts[i].x) - dy * hw, y: Double(pts[i].y) + dx * hw))
            right.append(CGPoint(x: Double(pts[i].x) + dy * hw, y: Double(pts[i].y) - dx * hw))
        }
        var path = Path()
        for (i, q) in left.enumerated() {
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        for q in right.reversed() { path.addLine(to: q) }
        path.closeSubpath()
        c.fill(path, with: .color(WebSpec.cream.opacity(min(1, alpha * 0.85))))
    }

    // MARK: drawing

    func draw(_ ctx: inout GraphicsContext, size: CGSize, pos: Double, clock: Double, colourFor: (Int) -> Color) {
        if lines.isEmpty { return }
        var li: Int = -1
        for (i, l) in lines.enumerated() {
            if pos >= l.origin { li = i } else { break }
        }
        if li < 0 { return }
        let L: WebLine = lines[li]
        let n: Int = L.words.count
        var cur: Int = -1
        for i in 0..<n where pos >= L.words[i].start { cur = i }

        // The spider and the web belong to the whole song: they appear with the first line, stay between lines (the legs
        // do not close and start again), and only fade a little after the last line. The words and threads come and go per line.
        let firstLine: WebLine = lines[0]
        let lastLine: WebLine = lines[lines.count - 1]
        let presence: Double = clamp((pos - firstLine.origin) / 0.6) * (1 - clamp((pos - (lastLine.end + 3)) / 1.5))
        let unfold: Double = clamp((pos - firstLine.origin) / WebSpec.openTime)
        let fadeIn: Double = clamp((pos - L.origin) / WebSpec.fadeIn)
        let fo: Double = clamp((pos - (L.end - WebSpec.outro)) / WebSpec.outro)
        let a: Double = fadeIn * (1 - 0.85 * fo) * presence
        let s: CGFloat = min(size.width / 820, size.height / 760) * 0.95

        var c = ctx
        c.translateBy(x: size.width / 2 + 150 * s, y: size.height / 2 + 10 * s)
        c.scaleBy(x: s, y: s)
        c.opacity = max(a, 0.5 * presence)

        // the web: rings sag a little towards the spider, spokes run in to the middle
        var rings = Path()
        for r in WebSpec.rings {
            for i in 0..<(r.count - 1) {
                let p: CGPoint = WebSpec.slots[r[i]]
                let q: CGPoint = WebSpec.slots[r[i + 1]]
                rings.move(to: p)
                rings.addQuadCurve(to: q, control: CGPoint(x: (p.x + q.x) * 0.46, y: (p.y + q.y) * 0.46))
            }
        }
        c.stroke(rings, with: .color(WebSpec.cream.opacity(0.3)), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
        var spokes = Path()
        for r in WebSpec.radials {
            for (k, idx) in r.enumerated() {
                if k == 0 { spokes.move(to: WebSpec.slots[idx]) } else { spokes.addLine(to: WebSpec.slots[idx]) }
            }
            spokes.addLine(to: CGPoint(x: -10, y: 0))
        }
        c.stroke(spokes, with: .color(WebSpec.cream.opacity(0.2)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

        // the spots
        let used: Set<Int> = Set(L.slots)
        for k in 0..<WebSpec.slots.count where !used.contains(k) {
            let p: CGPoint = WebSpec.slots[k]
            c.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(WebSpec.cream.opacity(0.14)))
        }
        c.opacity = a
        for i in 0..<n {
            let p: CGPoint = WebSpec.slots[L.slots[i]]
            let r: CGFloat = i <= cur ? 6 : 5
            let al: Double = i <= cur ? 0.7 : 0.4
            c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(WebSpec.cream.opacity(al)))
        }

        // silk: the first strand drops towards the first word before it is sung
        if cur < 0 {
            let g: Double = clamp((pos - L.origin - 0.1) / (WebSpec.lead - 0.1))
            strand(&c, to: WebSpec.slots[L.slots[0]], grown: g, width: 4, alpha: 0.8, bow: 0.1)
        }
        if cur >= 0 {
            for i in 0...cur {
                let p: CGPoint = WebSpec.slots[L.slots[i]]
                let g: Double = clamp((pos - L.words[i].start) / 0.14)
                let age: Int = cur - i
                if age == 0 {
                    strand(&c, to: p, grown: g, width: 18, alpha: 0.16, bow: 0.2)
                    strand(&c, to: p, grown: g, width: 7.5, alpha: 0.95, bow: 0.2)
                } else {
                    let al: Double = max(0.14, 0.5 - 0.1 * Double(age))
                    strand(&c, to: p, grown: 1, width: 6.5, alpha: al, bow: 0.06)
                    strand(&c, to: p, grown: 1, width: 4.5, alpha: al * 0.7, bow: -0.05)
                    strand(&c, to: p, grown: 1, width: 3, alpha: al * 0.5, bow: 0.11)
                }
            }
            // the ring round the word being sung
            let p: CGPoint = WebSpec.slots[L.slots[cur]]
            let ag: Double = pos - L.words[cur].start
            let rr: CGFloat = CGFloat(17 + 16 * exp(-ag * 9))
            c.stroke(Path(ellipseIn: CGRect(x: p.x - rr, y: p.y - rr, width: 2 * rr, height: 2 * rr)),
                     with: .color(Color.white.opacity(0.9)), lineWidth: 2.5)
            c.fill(Path(ellipseIn: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)), with: .color(.white))
        }

        // labels
        for i in 0..<n {
            let p: CGPoint = WebSpec.slots[L.slots[i]]
            let dy: CGFloat = p.y < 0 ? -1 : 1
            var size: CGFloat = WebSpec.smallSize
            var al: Double = 0.32
            var y: CGFloat = p.y + dy * 34
            var glow: CGFloat = 0
            if i <= cur {
                let ag: Double = pos - L.words[i].start
                if i == cur {
                    let pop: CGFloat = CGFloat(1 + 0.25 * exp(-ag * 12))
                    size = WebSpec.bigSize * pop
                    al = 1
                    y = p.y + dy * 46
                    if i == n - 1 {
                        let k: Double = clamp(ag / 0.3)
                        let e: CGFloat = CGFloat(k * k * (3 - 2 * k))
                        size = WebSpec.bigSize + (WebSpec.hugeSize - WebSpec.bigSize) * e
                        y = p.y + (1 - e) * dy * 46 + e * (p.y > 0 ? 150 : -105)
                        glow = 46 * e
                    }
                } else {
                    let k: CGFloat = CGFloat(clamp((pos - L.words[i + 1].start) / 0.25))
                    size = WebSpec.bigSize - 16 * k
                    al = 1 - 0.45 * Double(k)
                    y = p.y + dy * (46 - 12 * k)
                }
            }
            let text = Text(L.words[i].text).font(.system(size: size, weight: .bold)).foregroundStyle(colourFor(L.words[i].global))
            let resolved = c.resolve(text)
            var d = c
            d.opacity = a * al
            if glow > 0 { d.addFilter(.shadow(color: Color.white.opacity(0.9), radius: glow / 2, x: 0, y: 0)) }
            d.draw(resolved, at: CGPoint(x: p.x, y: y), anchor: .center)
        }

        // the spider
        var sp = c
        sp.translateBy(x: 0, y: CGFloat(sin(clock * 1.7) * 4))
        let since: Double = cur >= 0 ? pos - L.words[cur].start : 9
        let wob: Double = cur >= 0 ? exp(-since * 9) * sin(since * 40) : 0
        WebSpider.render(sp, progress: unfold, wob: wob + 0.4 * sin(clock * 1.3), alpha: presence)
    }
}

struct WebStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @State private var model = WebStageModel()

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let pos: Double = model.head.filtered(lockLivePos(track, tl.date))
            let clock: Double = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                Canvas { ctx, sz in
                    model.draw(&ctx, size: sz, pos: pos, clock: clock, colourFor: colourFor)
                }
                if model.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.04, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onAppear { model.configure(lines: lyrics.lines) }
        .onChange(of: lyrics.lines) { _, new in model.configure(lines: new) }
    }
}

// MARK: - the cover as a background

enum WebPalette {
    static let fallback: [Color] = [
        Color(red: 0.94, green: 0.50, blue: 0.16), Color(red: 0.62, green: 0.22, blue: 0.08), Color(red: 0.98, green: 0.72, blue: 0.40),
        Color(red: 0.40, green: 0.14, blue: 0.06), Color(red: 0.88, green: 0.38, blue: 0.14), Color(red: 0.70, green: 0.30, blue: 0.10)
    ]

    /// A tiny soft copy of the cover and six of its colours (a 3 x 2 grid of averages, made more vivid).
    static func sample(_ img: NSImage) -> (soft: NSImage?, colours: [Color]) {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return (nil, fallback) }
        let w: Int = cg.width
        let h: Int = cg.height
        let m: Int = min(w, h)
        let crop: CGImage = cg.cropping(to: CGRect(x: (w - m) / 2, y: (h - m) / 2, width: m, height: m)) ?? cg
        let side: Int = 64
        guard let bc = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (nil, fallback) }
        bc.interpolationQuality = .high
        bc.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let raw = bc.data else { return (nil, fallback) }
        let px = raw.assumingMemoryBound(to: UInt8.self)
        var colours: [Color] = []
        for gy in 0..<2 {
            for gx in 0..<3 {
                var r: Double = 0
                var g: Double = 0
                var b: Double = 0
                var count: Double = 0
                for y in (gy * 32)..<(gy * 32 + 32) {
                    for x in (gx * 21)..<(gx * 21 + 21) {
                        let o: Int = (y * side + x) * 4
                        r += Double(px[o]); g += Double(px[o + 1]); b += Double(px[o + 2]); count += 1
                    }
                }
                r /= count * 255; g /= count * 255; b /= count * 255
                let mean: Double = (r + g + b) / 3
                let boost: (Double) -> Double = { min(1, max(0, mean + ($0 - mean) * 1.5)) }
                colours.append(Color(red: boost(r), green: boost(g), blue: boost(b)))
            }
        }
        var soft: NSImage? = nil
        if let out = bc.makeImage() { soft = NSImage(cgImage: out, size: NSSize(width: side, height: side)) }
        return (soft, colours)
    }
}

/// A fine film grain, made once.
enum WebGrain {
    static let tile: NSImage? = {
        let side: Int = 128
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = c.data else { return nil }
        let px = raw.assumingMemoryBound(to: UInt8.self)
        var rng = WebRNG(a: 7)
        for i in 0..<(side * side) {
            let v: UInt8 = UInt8(min(255, Int(rng.next() * 255)))
            let alpha: UInt8 = 26
            let pm: UInt8 = UInt8(Int(v) * Int(alpha) / 255)
            px[i * 4] = pm; px[i * 4 + 1] = pm; px[i * 4 + 2] = pm; px[i * 4 + 3] = alpha
        }
        guard let img = c.makeImage() else { return nil }
        return NSImage(cgImage: img, size: NSSize(width: side, height: side))
    }()
}

/// The Web style's background. On a Mac with Metal it is the shader in WebMetal.swift; the SwiftUI drawing below is the fallback.
struct WebBackdrop: View {
    let url: URL?
    let audio: AudioLevel
    @ObservedObject private var settings = SettingsStore.shared
    @StateObject private var hi = HiResCover()
    @State private var soft: NSImage? = nil
    @State private var palette: [Color] = WebPalette.fallback

    var body: some View {
        GeometryReader { g in
            if WebMetalView.isAvailable {
                WebMetalView(image: hi.image, audio: audio)
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
            } else {
                // no Metal on this Mac: the same look, drawn more simply
                LockTimeline(every: 1.0 / 30.0) { tl in
                    scene(g.size, tl.date.timeIntervalSinceReferenceDate * settings.webFlow)
                }
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
            }
        }
        .task(id: url) { await hi.load(url) }
        .onChange(of: hi.image) { _, img in
            guard let img else { return }
            let got = WebPalette.sample(img)
            soft = got.soft
            palette = got.colours
        }
    }

    @ViewBuilder
    private func coverLayer(_ size: CGSize, _ t: Double) -> some View {
        if let img = soft {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(1.3 + 0.1 * sin(t * 0.037))
                .rotationEffect(.radians(0.1 * sin(t * 0.05)))
                .offset(x: -0.06 * size.width * CGFloat(sin(t * 0.04)), y: 0.05 * size.height * CGFloat(cos(t * 0.031)))
                .clipped()
        } else {
            Color(red: 0.2, green: 0.09, blue: 0.04)
        }
    }

    private func scene(_ size: CGSize, _ t: Double) -> some View {
        let dark = Color(red: 0.04, green: 0.02, blue: 0.01)
        let level: Double = audio.level
        let colours: [Color] = palette
        return ZStack {
            Color(red: 0.047, green: 0.024, blue: 0.016)
            coverLayer(size, t)
            Canvas { ctx, sz in
                ctx.blendMode = .softLight
                for (i, col) in colours.enumerated() {
                    let a: Double = t * (0.03 + Double(i) * 0.007) + Double(i) * 1.9
                    let x: CGFloat = sz.width * CGFloat(0.5 + 0.42 * sin(a))
                    let y: CGFloat = sz.height * CGFloat(0.5 + 0.38 * cos(a * 0.83 + Double(i)))
                    let r: CGFloat = max(sz.width, sz.height) * CGFloat(0.36 + 0.08 * sin(a * 1.3))
                    let rect = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
                    ctx.fill(Path(ellipseIn: rect),
                             with: .radialGradient(Gradient(colors: [col.opacity(min(1, 0.55 + 0.15 * level)), col.opacity(0)]),
                                                   center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                }
            }
            LinearGradient(stops: [
                .init(color: dark.opacity(0.78), location: 0),
                .init(color: dark.opacity(0.18), location: 0.45),
                .init(color: dark.opacity(0.30), location: 0.8),
                .init(color: dark.opacity(0.92), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.clear, Color.black.opacity(0.45)], center: .center,
                           startRadius: min(size.width, size.height) * 0.3, endRadius: max(size.width, size.height) * 0.75)
            if let grain = WebGrain.tile {
                Image(nsImage: grain).resizable(resizingMode: .tile).allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
