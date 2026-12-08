import SwiftUI
import AppKit

// Lens: lock-screen lyric style 6. A port of the approved preview page (lens-preview.html); the numbers are the same.
//
//  Words    three at a time in a portrait column: the one before small above, the one being sung huge in the middle,
//           the next small below. At each change the words slide one place and smear into a vertical glass streak
//           with a warm fringe. The last word of a line cracks and breaks into shards instead of sliding away.
//  Backdrop the cover dimmed behind a big soft round "lens" of fogged cover that drifts and breathes.
//
// The timings in the reference clip were measured at 30 fps: a change lasts about 0.16 s and is centred just before
// the word's start time. It shares no code with Mist (only its font, icons and playhead helpers).

// MARK: - the numbers

enum LensSpec {
    static let colRatio: CGFloat = 0.5625       // the portrait column is this wide relative to the screen height
    static let bigCap: CGFloat = 0.36           // biggest a word gets, as a share of the column width
    static let fit: CGFloat = 0.9               // long words shrink to fit this share of the column width
    static let smallSize: CGFloat = 0.092       // the small words' font size, share of the column width
    static let samples: Int = 8                 // shutter samples of the streak
    static let slices: Int = 12                 // vertical slices: the middle of a word stretches most, so the streak is barrel-shaped
    static let durMax: Double = 0.16            // length of one change
    static let durMin: Double = 0.05
    static let leadShare: Double = 0.44         // how much of the change happens before the start time
    static let refWidth: CGFloat = 540          // the width the preview page was drawn at
}

struct LensWord {
    let id: Int
    let text: String
    let start: Double
    let lineEnd: Bool
}

enum LensWords {
    /// One entry per word. A line's words share its time, weighted by length, like the other word styles.
    static func build(_ lines: [LyricLine]) -> [LensWord] {
        var out: [LensWord] = []
        for (i, line) in lines.enumerated() {
            let words: [String] = line.s.split(separator: " ").map(String.init)
            if words.isEmpty { continue }
            let start: Double = line.t
            let end: Double = i + 1 < lines.count ? lines[i + 1].t : start + 4
            let span: Double = max(0.6, (end - start) * 0.92)
            let weights: [Double] = words.map { Double(max($0.count, 2)) }
            let total: Double = weights.reduce(0, +)
            var acc: Double = 0
            for (g, w) in words.enumerated() {
                out.append(LensWord(id: out.count, text: w, start: start + span * acc / total, lineEnd: g == words.count - 1))
                acc += weights[g]
            }
        }
        return out
    }
}

enum LensIcon {
    private static let own: [String: String] = [
        "call": "phone.fill", "calls": "phone.fill", "gold": "sparkles", "golden": "sparkles",
        "shine": "sparkles", "sparkle": "sparkles", "sparkles": "sparkles"
    ]

    static func symbol(for word: String) -> String? {
        let key: String = word.lowercased().filter { $0.isLetter }
        return own[key] ?? MistIcon.symbol(for: word)
    }
}

// MARK: - per-word measurements

struct LensShard {
    let tri: [CGPoint]      // corners, relative to the word's centre
    let g: CGPoint          // the piece's own centre, relative to the word's centre
    let vx: CGFloat
    let vy: CGFloat
    let rot: Double
}

struct LensMetric {
    let fs: CGFloat
    let w: CGFloat
    let h: CGFloat
    let icon: String?
    let shards: [LensShard]
    let gravity: CGFloat
}

// MARK: - the words

final class LensStageModel {
    private(set) var words: [LensWord] = []
    private var lead: [Double] = []
    private var dur: [Double] = []
    let head = MistPlayhead()
    private var cache: [Int: LensMetric] = [:]
    private var cacheKey: String = ""

    func configure(lines: [LyricLine]) {
        words = LensWords.build(lines)
        lead = []
        dur = []
        for i in 0..<words.count {
            let gap: Double = i > 0 ? words[i].start - words[i - 1].start : 1
            let d: Double = min(LensSpec.durMax, max(LensSpec.durMin, gap * 0.55))
            dur.append(d)
            lead.append(d * LensSpec.leadShare)
        }
        cache.removeAll()
    }

    // MARK: measuring

    private func metric(_ i: Int, _ wv: CGFloat, _ weight: Double) -> LensMetric {
        let key: String = "\(Int(wv))|\(weight)"
        if key != cacheKey {
            cache.removeAll()
            cacheKey = key
        }
        if let m = cache[i] { return m }
        let text: String = words[i].text
        let icon: String? = LensIcon.symbol(for: text)
        let extra: CGFloat = icon != nil ? 62 : 0
        let em: CGFloat = (MistFont.width(text, size: 100, weight: weight) + extra) / 100
        let fs: CGFloat = min(LensSpec.bigCap * wv, LensSpec.fit * wv / max(em, 0.5))
        let w: CGFloat = em * fs + fs * 0.6
        let h: CGFloat = fs * 1.5
        let k: CGFloat = wv / LensSpec.refWidth

        // Shards: a jittered 6 x 3 grid, two triangles per cell.
        var grid: [[CGPoint]] = []
        for j in 0...3 {
            var row: [CGPoint] = []
            for c in 0...6 {
                let edge: Bool = c == 0 || c == 6 || j == 0 || j == 3
                let jx: CGFloat = edge ? 0 : CGFloat(MistLayout.unit(i, c * 9 + j) - 0.5) * w / 6 * 1.1
                let jy: CGFloat = edge ? 0 : CGFloat(MistLayout.unit(i, c * 7 + j + 50) - 0.5) * h / 3 * 1.1
                row.append(CGPoint(x: CGFloat(c) / 6 * w + jx - w / 2, y: CGFloat(j) / 3 * h + jy - h / 2))
            }
            grid.append(row)
        }
        var shards: [LensShard] = []
        for j in 0..<3 {
            for c in 0..<6 {
                let a: CGPoint = grid[j][c]
                let b: CGPoint = grid[j][c + 1]
                let d: CGPoint = grid[j + 1][c]
                let e: CGPoint = grid[j + 1][c + 1]
                let tris: [[CGPoint]] = MistLayout.unit(i, c + j * 6) > 0.5 ? [[a, b, e], [a, e, d]] : [[a, b, d], [b, e, d]]
                for tri in tris {
                    let gx: CGFloat = (tri[0].x + tri[1].x + tri[2].x) / 3
                    let gy: CGFloat = (tri[0].y + tri[1].y + tri[2].y) / 3
                    let r: CGFloat = CGFloat(MistLayout.unit(i, Int(abs(gx + gy))))
                    let spin: Double = (MistLayout.unit(i, Int(abs(gx))) - 0.5) * 3.2
                    shards.append(LensShard(tri: tri, g: CGPoint(x: gx, y: gy),
                                            vx: gx * 1.7 + (r - 0.5) * 70 * k,
                                            vy: gy * 1.4 - 40 * k + (r - 0.5) * 70 * k,
                                            rot: spin))
                }
            }
        }
        let m = LensMetric(fs: fs, w: w, h: h, icon: icon, shards: shards, gravity: 420 * k)
        cache[i] = m
        return m
    }

    private func makeText(_ k: Int, _ m: LensMetric, _ weight: Double) -> Text {
        let font: Font = Font(MistFont.ns(m.fs, weight: weight) as CTFont)
        var t: Text = Text(words[k].text).font(font).tracking(MistSpec.tracking * m.fs)
        if let icon = m.icon {
            t = t + Text("  ").font(font) + Text(Image(systemName: icon)).font(.system(size: m.fs * 0.42, weight: .bold))
        }
        return t
    }

    /// Height of a word's slot (share of the screen height) for a place `d` words from the front:
    /// -1 is the one before, 0 the one being sung, 1 the next.
    private func yFrac(_ d: Double) -> CGFloat {
        var v: Double
        if d <= -1 {
            v = 0.31 + (d + 1) * 0.09
        } else if d <= 0 {
            v = 0.31 + (d + 1) * 0.225
        } else if d <= 1 {
            v = 0.535 + d * 0.165
        } else {
            v = 0.70 + (d - 1) * 0.09
        }
        return CGFloat(v)
    }

    // MARK: drawing

    func draw(_ ctx: inout GraphicsContext, size: CGSize, pos: Double, weight: Double, shake: Double, colourFor: (Int) -> Color) {
        let n: Int = words.count
        if n == 0 { return }
        let wv: CGFloat = min(size.width, size.height * LensSpec.colRatio)
        let kk: CGFloat = wv / LensSpec.refWidth
        let X: CGFloat = size.width / 2
        let H: CGFloat = size.height

        // The word being changed to: the last one whose change has begun.
        var lo: Int = 0
        var hi: Int = n - 1
        var c: Int = 0
        let probe: Double = pos + 0.1
        while lo <= hi {
            let mid: Int = (lo + hi) / 2
            if words[mid].start <= probe {
                c = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        while c > 0 && words[c].start - lead[c] > pos { c -= 1 }
        let u: Double = (pos - (words[c].start - lead[c])) / dur[c]
        let uu: Double = min(max(u, 0), 1)
        let bk: CGFloat = (u > 0 && u < 1) ? CGFloat(sin(Double.pi * u)) : 0
        let front: Double = Double(c - 1) + mistSmooth(uu)

        let first: Int = max(0, c - 4)
        let last: Int = min(n - 1, c + 3)
        for k in stride(from: last, through: first, by: -1) {
            let d: Double = Double(k) - front
            let m: LensMetric = metric(k, wv, weight)
            let tone: Color = colourFor(words[k].id)
            let text: Text = makeText(k, m, weight)

            // The last word of a line cracks, then breaks apart where it stood.
            if words[k].lineEnd && k + 1 < n {
                let s: Double = pos - words[k + 1].start
                if s > -0.14 && s < 0.6 {
                    let res: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(tone))
                    let warm: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(Color(red: 1, green: 0.55, blue: 0.37)))
                    shatter(&ctx, k: k, s: s, X: X, y: yFrac(0) * H, m: m, res: res, warm: warm, kk: kk)
                }
                if k + 1 <= c && d < 0.02 { continue }
            }

            let big: Double = min(1, max(0, 1 - abs(d)))
            var a: Double = d < -1 ? 2 + d : (d > 1 ? 2 - d : 1)
            a = max(0, min(1, a)) * (0.9 + 0.1 * big)
            if a <= 0.01 { continue }

            let y: CGFloat = yFrac(d) * H
            let small: CGFloat = LensSpec.smallSize * wv / m.fs
            let res: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(tone))
            let b: CGFloat = abs(d) < 1.01 ? bk : 0

            // Text shake: each new word lands about 8 px low and wobbles for a few frames (measured from the reference).
            // Held words are perfectly still.
            let since: Double = pos - words[c].start
            let damp: Double = since > -0.05 ? exp(-max(since, 0) / 0.09) : 0
            let e: Double = shake * damp * (0.35 + 0.65 * big)
            let ph: Double = 2 * Double.pi * 14 * since
            let sx: CGFloat = CGFloat(e * 0.035 * sin(ph + 0.5)) * m.fs
            let sy: CGFloat = CGFloat(e * 0.06 * (0.9 * cos(ph) + 0.35)) * m.fs
            let rot: Double = e * 0.03 * sin(ph + 1.2)
            let sc: CGFloat = (small + (1 - small) * CGFloat(big)) * CGFloat(1 + 0.06 * e * cos(ph * 0.5))

            if b < 0.03 {
                var l: GraphicsContext = ctx
                l.opacity = a
                l.addFilter(.shadow(color: Color.black.opacity(0.35), radius: m.fs * 0.06 * sc, x: 0, y: m.fs * 0.02 * sc))
                l.translateBy(x: X + sx, y: y + sy)
                l.rotate(by: .radians(rot))
                l.scaleBy(x: sc, y: sc)
                l.draw(res, at: .zero, anchor: .center)
                continue
            }

            // Changing: the word smears into a barrel-shaped glass streak (the middle stretches most) ...
            let samples: Int = LensSpec.samples
            for i in 0..<samples {
                let j: CGFloat = CGFloat(i) / CGFloat(samples - 1) * 2 - 1
                slab(&ctx, res, m: m, X: X + sx, y: y + sy, sc: sc, rot: rot, j: j, b: b,
                     opacity: a * 2.1 / Double(samples) * (1 - 0.3 * Double(abs(j))), plus: false)
            }
            // ... with a warm fringe along the stretch.
            let warm: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(Color(red: 1, green: 0.55, blue: 0.37)))
            for j in [CGFloat(-1), CGFloat(-0.55), CGFloat(0.55), CGFloat(1)] {
                slab(&ctx, warm, m: m, X: X + sx, y: y + sy, sc: sc, rot: rot, j: j, b: b, opacity: a * Double(b) * 0.28, plus: true)
            }
        }
    }

    /// One copy of a word for the streak, cut into vertical slices that each stretch by their own amount.
    private func slab(_ ctx: inout GraphicsContext, _ res: GraphicsContext.ResolvedText, m: LensMetric, X: CGFloat, y: CGFloat,
                      sc: CGFloat, rot: Double, j: CGFloat, b: CGFloat, opacity: Double, plus: Bool) {
        let slices: Int = LensSpec.slices
        let sw: CGFloat = m.w / CGFloat(slices)
        for i in 0..<slices {
            let u: CGFloat = (CGFloat(i) + 0.5) / CGFloat(slices) * 2 - 1
            let bulge: CGFloat = 1 - u * u * 0.72
            var l: GraphicsContext = ctx
            l.opacity = opacity
            if plus { l.blendMode = .plusLighter }
            l.translateBy(x: X, y: y + j * b * m.h * sc * 0.16 * bulge)
            l.rotate(by: .radians(rot))
            l.scaleBy(x: sc * (1 + abs(j) * b * 0.07), y: sc * (1 + j * b * 0.95 * bulge))
            l.clip(to: Path(CGRect(x: -m.w / 2 + CGFloat(i) * sw, y: -m.h, width: sw + 0.5, height: m.h * 2)))
            l.draw(res, at: .zero, anchor: .center)
        }
    }

    private func shatter(_ ctx: inout GraphicsContext, k: Int, s: Double, X: CGFloat, y: CGFloat, m: LensMetric,
                         res: GraphicsContext.ResolvedText, warm: GraphicsContext.ResolvedText, kk: CGFloat) {
        if s < 0 {
            // Hairline cracks in the last moments before it breaks.
            let count: Int = max(0, min(6, Int(ceil((s + 0.14) / 0.14 * 6))))
            var p = Path()
            for q in 0..<count {
                var px: CGFloat = (CGFloat(MistLayout.unit(k, q)) - 0.5) * m.w * 0.9
                var py: CGFloat = -m.h * 0.3
                p.move(to: CGPoint(x: X + px, y: y + py))
                for z in 1..<5 {
                    px += (CGFloat(MistLayout.unit(k, q * 9 + z)) - 0.5) * m.w * 0.2
                    py += m.h * 0.15
                    p.addLine(to: CGPoint(x: X + px, y: y + py))
                }
            }
            ctx.stroke(p, with: .color(Color(red: 0.06, green: 0.05, blue: 0.04).opacity(0.7)), lineWidth: max(1, 1.6 * kk))
            return
        }
        let f: Double = 1 - mistSstep(0.26, 0.55, s)
        if f <= 0 { return }
        let sc: CGFloat = CGFloat(s)
        for sh in m.shards {
            var l: GraphicsContext = ctx
            l.opacity = f
            let zoom: CGFloat = 1 + 0.18 * sc
            l.translateBy(x: X + (sh.g.x + sh.vx * sc) * zoom, y: y + (sh.g.y + sh.vy * sc + m.gravity * sc * sc) * zoom)
            l.rotate(by: .radians(sh.rot * s))
            var p = Path()
            p.move(to: CGPoint(x: sh.tri[0].x - sh.g.x, y: sh.tri[0].y - sh.g.y))
            p.addLine(to: CGPoint(x: sh.tri[1].x - sh.g.x, y: sh.tri[1].y - sh.g.y))
            p.addLine(to: CGPoint(x: sh.tri[2].x - sh.g.x, y: sh.tri[2].y - sh.g.y))
            p.closeSubpath()
            l.clip(to: p)
            let at = CGPoint(x: -sh.g.x, y: -sh.g.y)
            l.draw(res, at: at, anchor: .center)
            l.blendMode = .plusLighter
            l.opacity = f * 0.4 * max(0, 1 - s / 0.5)
            l.draw(warm, at: at, anchor: .center)
        }
    }
}

struct LensStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @ObservedObject private var settings = SettingsStore.shared
    @State private var model = LensStageModel()

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let pos: Double = model.head.filtered(lockLivePos(track, tl.date))
            let weight: Double = settings.lensWeight
            let shake: Double = settings.lensShake
            ZStack {
                Canvas { ctx, sz in
                    model.draw(&ctx, size: sz, pos: pos, weight: weight, shake: shake, colourFor: colourFor)
                }
                if model.words.isEmpty {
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

// MARK: - the lens

/// The cover dimmed to a dark ground, with a big soft round lens of fogged cover that drifts and breathes.
/// Early in a song or when it is quiet you see the cover through the lens; the fog thickens as the music builds.
struct LensBackdrop: View {
    let url: URL?
    let audio: AudioLevel
    @ObservedObject private var settings = SettingsStore.shared
    @StateObject private var hi = HiResCover()

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 30.0) { tl in
                scene(g.size, tl.date.timeIntervalSinceReferenceDate)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .task(id: url) { await hi.load(url) }
    }

    @ViewBuilder
    private func cover(_ size: CGSize) -> some View {
        if let img = hi.image {
            Image(nsImage: img).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
        } else {
            Color(white: 0.08)
        }
    }

    private func scene(_ size: CGSize, _ t: Double) -> some View {
        let wv: CGFloat = min(size.width, size.height * LensSpec.colRatio)
        let fog: Double = min(1, max(0, settings.lensFog * (0.9 + 0.1 * sin(t * 0.7)) + 0.25 * audio.level))
        let cx: CGFloat = size.width / 2 + wv * CGFloat(-0.04 + 0.02 * sin(t * 0.7))
        let cy: CGFloat = size.height * CGFloat(0.40 + 0.012 * cos(t * 0.9))
        let r: CGFloat = wv * CGFloat(0.62 + 0.015 * sin(t * 1.1))
        let centre = UnitPoint(x: cx / max(size.width, 1), y: cy / max(size.height, 1))
        let wash = Color(red: 0.59, green: 0.5, blue: 0.59).opacity(0.42)
        let lensMask = RadialGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: Color.black.opacity(0.95), location: 0.7),
            .init(color: .clear, location: 1)
        ], center: centre, startRadius: 0, endRadius: r)
        let sharp: Double = max(0, 1 - fog * 1.6) * 0.75
        return ZStack {
            Color.black
            cover(size)
            Color(red: 0.063, green: 0.035, blue: 0.07).opacity(0.78)
            LinearGradient(stops: [.init(color: .clear, location: 0.6), .init(color: wash, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            Canvas { ctx, sz in
                let k: CGFloat = sz.height / 960
                let wy: CGFloat = sz.height * 0.8 + CGFloat(sin(t * 0.6)) * 8 * k
                var p = Path()
                p.move(to: CGPoint(x: 0, y: wy + 14 * k))
                p.addCurve(to: CGPoint(x: sz.width * 0.72, y: wy - 8 * k),
                           control1: CGPoint(x: sz.width * 0.25, y: wy - 26 * k + CGFloat(sin(t * 0.8)) * 6 * k),
                           control2: CGPoint(x: sz.width * 0.5, y: wy + 30 * k))
                p.addCurve(to: CGPoint(x: sz.width, y: wy - 4 * k),
                           control1: CGPoint(x: sz.width * 0.86, y: wy - 24 * k),
                           control2: CGPoint(x: sz.width * 0.95, y: wy + 4 * k))
                let c = Color(red: 0.92, green: 0.88, blue: 0.92)
                ctx.addFilter(.shadow(color: c.opacity(0.7), radius: 10 * k))
                ctx.stroke(p, with: .linearGradient(Gradient(colors: [c.opacity(0), c.opacity(0.55), c.opacity(0)]),
                                                    startPoint: CGPoint(x: 0, y: wy), endPoint: CGPoint(x: sz.width, y: wy)),
                           lineWidth: max(1, 2 * k))
            }
            // The lens: one clean round disc of heavily blurred, softened cover. The sharp cover only shows early on.
            ZStack {
                cover(size).blur(radius: wv * 0.09).saturation(0.58)
                Color(red: 0.78, green: 0.72, blue: 0.16).opacity(0.5).blendMode(.overlay)
                Color(red: 0.24, green: 0.235, blue: 0.055).blendMode(.plusLighter)
                cover(size).opacity(sharp)
            }
            .compositingGroup()
            .mask(lensMask)
            RadialGradient(colors: [.clear, Color.black.opacity(0.45)], center: .center,
                           startRadius: size.height * 0.3, endRadius: size.height * 0.75)
        }
        .frame(width: size.width, height: size.height)
    }
}
