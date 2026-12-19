import SwiftUI
import AppKit

// Lock screen effects, drawn from scratch:
//  - Aura: one huge word at a time on a turning drum, over a dark heart ringed with the cover's colour.
//  - Stars: the song's words join into a growing network, the current word marked with a ring.
//  - Beat glow: a neon line that traces the whole screen edge, notch included, and pulses with the music.

// MARK: - shared helpers

/// Tiny copies of the album cover. Scaled up, a 24-pixel image is already a smooth blur, so no blur pass is
/// needed (a blur over a full screen, redrawn every frame, is what makes a lock screen hitch).
final class SoftCover: ObservableObject {
    @Published var far: NSImage?
    @Published var near: NSImage?
    private var loaded: URL?

    func load(_ url: URL?) async {
        guard let url else { return }
        let already: Bool = await MainActor.run { self.loaded == url }
        if already { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        await MainActor.run {
            guard let img = NSImage(data: data) else { return }
            self.loaded = url
            self.far = Self.shrink(img, to: 24)
            self.near = Self.shrink(img, to: 96)
        }
    }

    private static func shrink(_ img: NSImage, to side: CGFloat) -> NSImage {
        let out = NSImage(size: NSSize(width: side, height: side))
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }
}

/// A word or short phrase and the moment it starts being sung.
struct AuraChunk: Identifiable {
    let id: Int
    let text: String
    let start: Double
}

enum AuraTimeline {
    /// Splits every line into chunks and spreads their start times across the line, weighted by length.
    /// With `pairing`, a short word (three letters or fewer) rides along with the word after it.
    static func build(_ lines: [LyricLine], pairing: Bool) -> [AuraChunk] {
        var out: [AuraChunk] = []
        for (i, line) in lines.enumerated() {
            let words = line.s.split(separator: " ").map(String.init)
            if words.isEmpty { continue }
            var groups: [[String]] = []
            var k = 0
            while k < words.count {
                let w = words[k]
                let letters = w.filter { $0.isLetter }.count
                if pairing && letters <= 3 && k + 1 < words.count {
                    groups.append([w, words[k + 1]])
                    k += 2
                } else {
                    groups.append([w])
                    k += 1
                }
            }
            let start = line.t
            let end = i + 1 < lines.count ? lines[i + 1].t : start + 4
            let span = max(0.6, (end - start) * 0.92)
            let weights: [Double] = groups.map { Double(max($0.joined(separator: " ").count, 2)) }
            let total = weights.reduce(0, +)
            var acc = 0.0
            for (g, grp) in groups.enumerated() {
                out.append(AuraChunk(id: out.count, text: grp.joined(separator: " "), start: start + span * acc / total))
                acc += weights[g]
            }
        }
        return out
    }

    /// Index of the last chunk that has started by `pos`, or -1 before the first one.
    static func current(_ chunks: [AuraChunk], at pos: Double) -> Int {
        var lo = 0
        var hi = chunks.count - 1
        var answer = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if chunks[mid].start <= pos {
                answer = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return answer
    }
}

/// The colour of word number `index`, from the Settings choice: 0 white, 1 cover colour (bright), 2 custom, 3 rainbow.
func lyricColour(_ mode: Int, tint: Color, custom: Color, index: Int) -> Color {
    switch mode {
    case 1:  return vividColour(tint)
    case 2:  return custom
    case 3:  return Color(hue: Double(index % 12) / 12.0, saturation: 0.65, brightness: 1.0)
    default: return Color(white: 0.95)
    }
}

/// Where the song is right now, in seconds: the last reading, plus the time since, plus the timing offset.
func lockLivePos(_ t: Track?, _ now: Date = Date()) -> Double {
    guard let t else { return 0 }
    let since: Double = t.isPlaying ? now.timeIntervalSince(t.polledAt) : 0
    return t.position + since + SettingsStore.shared.lyricOffset
}

// MARK: - Aura: backdrop

/// A dark heart that breathes with the music, ringed by the cover's own colours, with a lit rim at the edge.
struct AuraBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel
    @StateObject private var soft = SoftCover()

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 20.0) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let level: Double = live ? audio.level : 0.35 + 0.15 * sin(t * 1.3)
                let w: CGFloat = g.size.width
                let h: CGFloat = g.size.height
                let heart: CGFloat = min(w, h) * CGFloat(0.5 + 0.12 * level)
                let sway: CGFloat = CGFloat(sin(t * 0.21)) * w * 0.03
                let bob: CGFloat = CGFloat(cos(t * 0.17)) * h * 0.03
                ZStack {
                    Color.black
                    if let img = soft.far {
                        Image(nsImage: img).resizable().interpolation(.high).scaledToFill()
                            .frame(width: w * 1.15, height: h * 1.15)
                            .saturation(1.6)
                    } else {
                        tint.opacity(0.4)
                    }
                    RadialGradient(colors: [.black, .black.opacity(0.92), .black.opacity(0)],
                                   center: .center, startRadius: 0, endRadius: heart)
                        .scaleEffect(x: 1.55, y: 0.95)
                        .offset(x: sway, y: bob)
                    RadialGradient(colors: [.clear, .white.opacity(0.0), .white.opacity(0.26)],
                                   center: .center, startRadius: min(w, h) * 0.55, endRadius: max(w, h) * 0.75)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .task(id: url) { await soft.load(url) }
    }
}

// MARK: - Aura: the word drum

/// Places one word on the drum. `d` is how many words it is from the front: at 0 it is huge and flat to the
/// screen, further round it shrinks, tilts, blurs while the drum is turning, and past the top it shows its
/// mirrored back. Because the modifier is Animatable, the whole turn is driven smoothly by `cursor`.
struct DrumWord: ViewModifier, Animatable {
    var cursor: Double
    let index: Double
    let spread: CGFloat

    var animatableData: Double {
        get { cursor }
        set { cursor = newValue }
    }

    func body(content: Content) -> some View {
        let d: Double = index - cursor
        let a: Double = abs(d)
        let angle: Double = d * 42.0
        let scale: CGFloat = CGFloat(1.0 / (1.0 + 1.7 * a))
        let fade: Double = a < 2.6 ? max(0.0, 1.0 - 0.42 * a) : 0.0
        let motion: CGFloat = CGFloat(abs(d - d.rounded()) * 16.0)
        let y: CGFloat = CGFloat(sin(d * 0.62)) * spread
        return content
            .scaleEffect(scale)
            .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.55)
            .offset(y: y)
            .blur(radius: motion)
            .opacity(fade)
    }
}

struct AuraDrum: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @State private var chunks: [AuraChunk] = []
    @State private var cursor: Double = 0

    var body: some View {
        LockTimeline(every: 0.15) { _ in
            let cur: Int = AuraTimeline.current(chunks, at: lockLivePos(track))
            ZStack {
                if chunks.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.04, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                } else {
                    ForEach(window(cur)) { c in word(c) }
                }
            }
            .frame(width: size.width, height: size.height)
            .onChange(of: cur) { _, n in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.76)) { cursor = Double(n) }
            }
        }
        .onAppear {
            chunks = AuraTimeline.build(lyrics.lines, pairing: true)
            cursor = Double(AuraTimeline.current(chunks, at: lockLivePos(track)))
        }
        .onChange(of: lyrics.lines) { _, new in chunks = AuraTimeline.build(new, pairing: true) }
    }

    /// The few chunks around the front of the drum: the rest are invisible anyway.
    private func window(_ cur: Int) -> [AuraChunk] {
        guard !chunks.isEmpty else { return [] }
        let lo = max(0, cur - 3)
        let hi = min(chunks.count - 1, max(cur, 0) + 4)
        guard lo <= hi else { return [] }
        return Array(chunks[lo...hi])
    }

    private func word(_ c: AuraChunk) -> some View {
        let chars: CGFloat = CGFloat(max(c.text.count, 2))
        let byWidth: CGFloat = size.width * 0.8 / (chars * 0.56)
        let fs: CGFloat = min(size.height * 0.30, byWidth)
        return Text(c.text)
            .font(.system(size: fs, weight: .black))
            .tracking(-fs * 0.045)
            .foregroundStyle(colourFor(c.id))
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .frame(width: size.width * 0.9)
            .shadow(color: .black.opacity(0.35), radius: fs * 0.06, y: fs * 0.04)
            .modifier(DrumWord(cursor: cursor, index: Double(c.id), spread: size.height * 0.42))
    }
}

// MARK: - Stars: smoky backdrop

/// Remembers the last few zoom levels of the background, so older copies can be drawn trailing behind the newest.
final class BreathTrail {
    private var smooth: Double = 0
    var scales: [Double] = Array(repeating: 1.05, count: 7)

    /// Feeds in the music's loudness (fast rise, slow fall) and returns the smoothed value.
    func step(level: Double, slow: Double) -> Double {
        smooth = level > smooth ? level : smooth * 0.9 + level * 0.1
        let target: Double = 1.05 + 0.07 * smooth + 0.015 * slow
        scales.removeLast()
        scales.insert(target, at: 0)
        return smooth
    }
}

/// The cover's own colours, melted into soft glowing shapes on black, breathing with the music: the picture swells on
/// every beat and settles back, with older zoom levels trailing behind the newest like a motion blur. A pool of the
/// cover's brightest colour glows behind the clock and pulses with the sound; specks drift over everything.
struct SmokyBackdrop: View {
    let url: URL?
    let audio: AudioLevel
    let tint: Color
    @StateObject private var soft = SoftCover()
    @State private var trail = BreathTrail()
    private let ghostOpacity: [Double] = [0.85, 0.34, 0.2, 0.12]

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 20.0) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let bass: Double = live ? max(audio.level, audio.bands[0]) : 0.35 + 0.35 * max(0.0, sin(t * 1.6))
                let level: Double = trail.step(level: bass, slow: sin(t * 0.9))
                let w: CGFloat = g.size.width
                let h: CGFloat = g.size.height
                ZStack {
                    Color.black
                    if let far = soft.far {
                        ForEach([3, 2, 1, 0], id: \.self) { i in
                            cover(far, w, h, scale: trail.scales[i * 2], opacity: ghostOpacity[i], t: t, level: level)
                        }
                    }
                    if let near = soft.near {
                        Image(nsImage: near).resizable().interpolation(.high).scaledToFill()
                            .frame(width: w * 1.5, height: h * 1.5)
                            .saturation(1.3)
                            .rotationEffect(.degrees(t * 0.6))
                            .blendMode(.plusLighter)
                            .opacity(0.14)
                    }
                    RadialGradient(colors: [tint.opacity(0.30 + 0.3 * level), .clear], center: UnitPoint(x: 0.5, y: 0.1),
                                   startRadius: 0, endRadius: w * 0.4)
                    RadialGradient(colors: [.clear, .black.opacity(0.78)], center: .center,
                                   startRadius: w * 0.22, endRadius: w * 0.75)
                    Specks(t: t)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .task(id: url) { await soft.load(url) }
    }

    private func cover(_ img: NSImage, _ w: CGFloat, _ h: CGFloat, scale: Double, opacity: Double, t: Double, level: Double) -> some View {
        let sway: CGFloat = CGFloat(sin(t * 0.09)) * w * 0.02
        let bob: CGFloat = CGFloat(cos(t * 0.07)) * h * 0.02
        return Image(nsImage: img).resizable().interpolation(.high).scaledToFill()
            .frame(width: w * 1.2, height: h * 1.2)
            .saturation(1.25).brightness(-0.12 + 0.12 * level)
            .scaleEffect(CGFloat(scale))
            .rotationEffect(.degrees(sin(t * 0.05) * 1.5))
            .offset(x: sway, y: bob)
            .opacity(opacity)
    }
}

struct Specks: View {
    let t: Double
    private struct Dot { let x: Double, y: Double, vx: Double, vy: Double, r: Double, p: Double }
    private let dots: [Dot] = {
        var rng = SeededRNG(s: 42)
        return (0..<70).map { _ in
            Dot(x: Double.random(in: 0...1, using: &rng), y: Double.random(in: 0...1, using: &rng),
                vx: Double.random(in: -0.004...0.004, using: &rng), vy: Double.random(in: -0.003...0.003, using: &rng),
                r: Double.random(in: 0.6...2.0, using: &rng), p: Double.random(in: 0...6.28, using: &rng))
        }
    }()

    var body: some View {
        Canvas { ctx, size in
            for d in dots {
                let fx: Double = (d.x + d.vx * t).truncatingRemainder(dividingBy: 1)
                let fy: Double = (d.y + d.vy * t).truncatingRemainder(dividingBy: 1)
                let x: Double = (fx + 1).truncatingRemainder(dividingBy: 1)
                let y: Double = (fy + 1).truncatingRemainder(dividingBy: 1)
                ctx.opacity = 0.25 + 0.5 * (0.5 + 0.5 * sin(t * 1.4 + d.p))
                let rect = CGRect(x: x * Double(size.width), y: y * Double(size.height), width: d.r, height: d.r)
                ctx.fill(Path(ellipseIn: rect), with: .color(.white))
            }
        }
    }
}

// MARK: - Stars: the word network

/// Every word of the song becomes a point. Sixteen at a time are drawn, each joined to the one before and, mostly, to one
/// of the first few words, so a hub-and-spoke network grows as the song goes (layout and rules traced from the video). Every point is a small sparkle with its word
/// beside it. The word being sung gets a ring that glides to it from the last word, and a big label. When the sixteen
/// are used up, the old network fades out as a fresh one begins.
struct ConstellationGraph: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let audio: AudioLevel
    let colourFor: (Int) -> Color
    var dim = false                  // true when drawn quietly behind Aura or Big Words
    @State private var words: [AuraChunk] = []

    var body: some View {
        LockTimeline(every: 1.0 / 20.0) { tl in
            Canvas { ctx, size in
                draw(&ctx, size, tl.date)
            }
        }
        .drawingGroup()
        .onAppear { words = AuraTimeline.build(lyrics.lines, pairing: false) }
        .onChange(of: lyrics.lines) { _, new in words = AuraTimeline.build(new, pairing: false) }
    }

    /// Smooth start and stop: 0...1 in, 0...1 out.
    private func ease(_ x: Double) -> Double {
        let t: Double = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    private func mix(_ k: Int, _ seg: Int, _ m: Int) -> Int {
        let v: Int = (k &* 73856093) ^ (seg &* 19349663)
        return abs(v) % m
    }

    /// The first network's layout, traced from the reference video: 14 points in a 0...1 box. Later networks scatter
    /// their points the same way (best of 14 random candidates, so they spread out and rarely touch).
    private static let reference: [CGPoint] = [
        CGPoint(x: 0.405, y: 0.44), CGPoint(x: 0.581, y: 0.074), CGPoint(x: 0.834, y: 0.44), CGPoint(x: 0.72, y: 0.745),
        CGPoint(x: 0.291, y: 0.556), CGPoint(x: 0.131, y: 0.177), CGPoint(x: 0.0, y: 0.609), CGPoint(x: 0.183, y: 1.0),
        CGPoint(x: 0.131, y: 0.457), CGPoint(x: 0.374, y: 0.835), CGPoint(x: 0.687, y: 0.412), CGPoint(x: 0.908, y: 0.815),
        CGPoint(x: 1.0, y: 0.37), CGPoint(x: 0.931, y: 0.0)
    ]
    private static var layouts: [Int: [CGPoint]] = [:]

    private func layout(_ seg: Int) -> [CGPoint] {
        if let hit = Self.layouts[seg] { return hit }
        var pts: [CGPoint] = seg == 0 ? Self.reference : []
        while pts.count < 16 {
            let i: Int = pts.count
            var best = CGPoint(x: 0.5, y: 0.5)
            var bestD: Double = -1
            for j in 0..<14 {
                let cx: Double = 0.02 + 0.96 * MistLayout.unit(seg * 97 + i, j * 2 + 1)
                let cy: Double = 0.02 + 0.96 * MistLayout.unit(seg * 97 + i, j * 2 + 2)
                var m: Double = 9
                for q in pts {
                    let dx: Double = (cx - Double(q.x)) * 2.4
                    let dy: Double = cy - Double(q.y)
                    m = min(m, (dx * dx + dy * dy).squareRoot())
                }
                if m > bestD {
                    bestD = m
                    best = CGPoint(x: cx, y: cy)
                }
            }
            pts.append(best)
        }
        if Self.layouts.count > 40 { Self.layouts.removeAll() }
        Self.layouts[seg] = pts
        return pts
    }

    /// Where word `k` of network `seg` sits inside the band.
    private func point(_ k: Int, _ seg: Int, _ band: CGRect) -> CGPoint {
        let pts: [CGPoint] = layout(seg)
        let p: CGPoint = pts[min(max(k - seg * 16, 0), pts.count - 1)]
        return CGPoint(x: band.minX + band.width * p.x, y: band.minY + band.height * p.y)
    }

    /// Every word joins the one before it. About half also join ONE of the first five words of their network (mostly the
    /// very first), as long as it is not far away, so the network reads as a hub with local spokes, as in the reference.
    /// Never more than two lines per word.
    private func links(_ n: Int, _ k: Int, _ seg: Int) -> [Int] {
        var out: [Int] = [n - 1]
        if n >= 2 && MistLayout.unit(k, 5) < 0.46 {
            let m: Int = min(5, n - 1)
            let pick: Int = min(m - 1, Int(MistLayout.unit(k, 7) * Double(m)))
            let t: Int = MistLayout.unit(k, 6) < 0.4 ? 0 : pick
            let pts: [CGPoint] = layout(seg)
            let dx: Double = Double(pts[t].x - pts[n].x) * 2.4
            let dy: Double = Double(pts[t].y - pts[n].y)
            if t != n - 1 && t != n && (dx * dx + dy * dy).squareRoot() < 1.1 { out.append(t) }
        }
        return out
    }

    /// A four-point sparkle.
    private func sparkle(_ c: CGPoint, _ r: CGFloat) -> Path {
        var p = Path()
        for q in 0..<8 {
            let a: Double = Double(q) * Double.pi / 4 - Double.pi / 2
            let rr: CGFloat = q % 2 == 0 ? r : r * 0.22
            let pt = CGPoint(x: c.x + CGFloat(cos(a)) * rr, y: c.y + CGFloat(sin(a)) * rr)
            if q == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ date: Date) {
        guard !words.isEmpty, size.width > 10 else { return }
        let pos: Double = lockLivePos(track, date)
        let cur: Int = AuraTimeline.current(words, at: pos)
        guard cur >= 0 else { return }
        let seg: Int = cur / 16
        let first: Int = seg * 16
        let band = CGRect(x: size.width * 0.22, y: size.height * 0.55, width: size.width * 0.56, height: size.height * 0.3)
        let clock: Double = date.timeIntervalSinceReferenceDate
        let live: Bool = date.timeIntervalSince(audio.lastSample) < 1.5
        let level: Double = live ? audio.level : 0.3

        // The network that just filled up fades away while the next one starts.
        let sinceSeg: Double = pos - words[first].start
        if seg > 0 && sinceSeg < 0.7 {
            drawSegment(&ctx, size, band, seg - 1, (seg - 1) * 16, first - 1, pos, alpha: 1 - ease(sinceSeg / 0.7), ring: false, level: level, clock: clock)
        }
        drawSegment(&ctx, size, band, seg, first, cur, pos, alpha: 1, ring: true, level: level, clock: clock)
    }

    private func drawSegment(_ ctx: inout GraphicsContext, _ size: CGSize, _ band: CGRect, _ seg: Int,
                             _ first: Int, _ last: Int, _ pos: Double, alpha: Double, ring: Bool, level: Double, clock: Double) {
        guard last >= first, last < words.count else { return }
        ctx.opacity = alpha
        let u: CGFloat = size.width / 960                      // every size below was tuned on a 960-wide preview
        var pts: [CGPoint] = []
        for k in first...last { pts.append(point(k, seg, band)) }
        let warm = Color(red: 1.0, green: 0.69, blue: 0.47)
        let glow = Color(red: 1.0, green: 0.75, blue: 0.35)

        // The thin lines. A word's line to the one before it grows as the ring glides in, warm until it settles; its
        // one spoke back to an early word follows a moment later.
        for n in 1..<max(pts.count, 1) {
            let k: Int = first + n
            for l in links(n, k, seg) {
                let chain: Bool = l == n - 1
                let age: Double = pos - words[k].start
                let grow: Double = chain ? ease(age / 0.28) : ease((age - 0.04) / 0.2)
                if grow <= 0.001 { continue }
                let from: CGPoint = pts[l]
                let to: CGPoint = pts[n]
                let end = CGPoint(x: from.x + (to.x - from.x) * CGFloat(grow), y: from.y + (to.y - from.y) * CGFloat(grow))
                var p = Path()
                p.move(to: from)
                p.addLine(to: end)
                let settled: Double = dim ? 0.3 : (chain ? 0.8 : 0.62)
                let col: Color = grow < 1 ? warm.opacity(0.95) : colourFor(k).opacity(settled)
                ctx.stroke(p, with: .color(col), lineWidth: max(1, u))
            }
        }

        // A twinkling sparkle at every word, with the word just under it.
        let small: CGFloat = 14 * u
        for n in 0..<pts.count {
            let k: Int = first + n
            if ring && k == last { continue }                   // the current word is drawn below, bigger
            let fade: Double = ease((pos - words[k].start) / 0.3)
            if fade <= 0.001 { continue }
            let pt: CGPoint = pts[n]
            let twinkle: CGFloat = CGFloat(0.9 * sin(clock * 3 + Double(k) * 1.9))
            let r: CGFloat = (4.4 * u + twinkle * u) * CGFloat(0.5 + 0.5 * fade)
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: glow.opacity(0.8), radius: 6 * u))
                layer.fill(self.sparkle(pt, r), with: .color(self.colourFor(k).opacity(0.95 * fade)))
            }
            let label = Text(words[k].text).font(.system(size: small, weight: .semibold)).foregroundColor(colourFor(k).opacity(0.92 * fade))
            ctx.draw(label, at: CGPoint(x: pt.x + 3 * u, y: pt.y + 18 * u), anchor: .center)
            // From the second network on, the first word keeps a bold label, as in the reference.
            if n == 0 && seg > 0 && !dim {
                let bold = Text(words[k].text).font(.system(size: 15 * u, weight: .heavy)).foregroundColor(colourFor(k).opacity(fade))
                ctx.drawLayer { layer in
                    layer.addFilter(.shadow(color: glow.opacity(0.6), radius: 8 * u))
                    layer.draw(bold, at: CGPoint(x: pt.x - 6 * u, y: pt.y + 24 * u), anchor: .leading)
                }
            }
        }

        guard ring else { ctx.opacity = 1; return }

        // The word being sung: a ring that glides in from the last word, with a long thin flare as it lands, a bright
        // sparkle, and a big glowing label low and to the right.
        let idx: Int = pts.count - 1
        let age: Double = pos - words[last].start
        let arrive: Double = ease(age / 0.25)
        let from: CGPoint = idx > 0 ? pts[idx - 1] : pts[idx]
        let target: CGPoint = pts[idx]
        let c = CGPoint(x: from.x + (target.x - from.x) * CGFloat(arrive), y: from.y + (target.y - from.y) * CGFloat(arrive))
        let tone: Color = colourFor(last)
        let R: CGFloat = 24 * u * CGFloat(1.0 + 0.12 * level)

        let fl: Double = max(0.25, 1 - age / 0.6)
        let gold = Color(red: 1.0, green: 0.9, blue: 0.63)
        let lh: CGFloat = R * CGFloat(4 + 3 * fl)
        let lv: CGFloat = lh * 0.85
        let thick: CGFloat = max(1, u)
        let flareH = Gradient(colors: [gold.opacity(0), gold.opacity(0.85 * fl), gold.opacity(0)])
        ctx.fill(Path(CGRect(x: c.x - lh, y: c.y - thick / 2, width: lh * 2, height: thick)),
                 with: .linearGradient(flareH, startPoint: CGPoint(x: c.x - lh, y: c.y), endPoint: CGPoint(x: c.x + lh, y: c.y)))
        ctx.fill(Path(CGRect(x: c.x - thick / 2, y: c.y - lv, width: thick, height: lv * 2)),
                 with: .linearGradient(flareH, startPoint: CGPoint(x: c.x, y: c.y - lv), endPoint: CGPoint(x: c.x, y: c.y + lv)))

        let ringColour = Color(red: 0.94, green: 0.66, blue: 0.38)
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)),
                   with: .color(ringColour.opacity(0.95)), lineWidth: max(1, 1.2 * u))
        for q in 0..<4 {
            let a: Double = Double(q) * Double.pi / 2
            let dx: CGFloat = CGFloat(cos(a))
            let dy: CGFloat = CGFloat(sin(a))
            var tick = Path()
            tick.move(to: CGPoint(x: c.x + dx * R * 1.15, y: c.y + dy * R * 1.15))
            tick.addLine(to: CGPoint(x: c.x + dx * R * 1.6, y: c.y + dy * R * 1.6))
            ctx.stroke(tick, with: .color(ringColour.opacity(0.9)), lineWidth: max(1, 1.2 * u))
        }
        ctx.drawLayer { layer in
            layer.addFilter(.shadow(color: glow.opacity(0.9), radius: 14 * u))
            layer.fill(self.sparkle(c, R * 0.7), with: .color(Color(red: 1.0, green: 0.965, blue: 0.84)))
        }

        if !dim && idx > 0 && age < 0.35 {
            let q: Double = ease(age / 0.35)
            let old = Text(words[last - 1].text).font(.system(size: (26 - 12 * CGFloat(q)) * u, weight: .heavy)).foregroundColor(colourFor(last - 1))
            ctx.opacity = alpha * (1 - q) * 0.85
            ctx.draw(old, at: CGPoint(x: from.x - R * 0.3, y: from.y + R * 2.1), anchor: .center)
        }
        if !dim {
            let big = Text(words[last].text).font(.system(size: 26 * u, weight: .heavy)).foregroundColor(tone)
            let rise: CGFloat = CGFloat(1 - arrive) * 10 * u
            ctx.opacity = alpha * arrive
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: Color(red: 1.0, green: 0.69, blue: 0.25).opacity(0.85), radius: 14 * u))
                layer.draw(big, at: CGPoint(x: c.x - R * 0.3, y: c.y + R * 2.1 + rise), anchor: .center)
            }
        }
        ctx.opacity = 1
    }
}

// MARK: - Beat glow along the screen edge

/// The outline of the display: rounded corners and, on a notched Mac, the notch.
struct ScreenOutline: Shape {
    let notchWidth: CGFloat      // 0 when there is no notch
    let notchDepth: CGFloat
    let corner: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = corner
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        if notchWidth > 0 {
            let nr: CGFloat = min(8, notchDepth / 3)
            let left: CGFloat = r.midX - notchWidth / 2
            let right: CGFloat = r.midX + notchWidth / 2
            p.addLine(to: CGPoint(x: left - nr, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: left, y: r.minY + nr), control: CGPoint(x: left, y: r.minY))
            p.addLine(to: CGPoint(x: left, y: r.minY + notchDepth - nr))
            p.addQuadCurve(to: CGPoint(x: left + nr, y: r.minY + notchDepth), control: CGPoint(x: left, y: r.minY + notchDepth))
            p.addLine(to: CGPoint(x: right - nr, y: r.minY + notchDepth))
            p.addQuadCurve(to: CGPoint(x: right, y: r.minY + notchDepth - nr), control: CGPoint(x: right, y: r.minY + notchDepth))
            p.addLine(to: CGPoint(x: right, y: r.minY + nr))
            p.addQuadCurve(to: CGPoint(x: right + nr, y: r.minY), control: CGPoint(x: right, y: r.minY))
        }
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + c), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - c), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// A neon line round the whole screen edge. Four strokes of growing width and falling brightness give the bloom
/// without any blur, a light that slowly chases round the outline, and a kick on every beat.
struct LockBeatGlow: View {
    let audio: AudioLevel
    let tint: Color
    let playing: Bool
    /// White lyrics background: the glow is drawn with a normal blend, darker, because "add light" cannot show on white.
    var onLight: Bool = false
    @ObservedObject var s = SettingsStore.shared

    private func colour(_ t: Double) -> Color {
        switch s.glowColorMode {
        case 1:  return Color(red: s.glowR, green: s.glowG, blue: s.glowB)
        case 2:  return Color(hue: (t * 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 1)
        default: return tint
        }
    }

    var body: some View {
        LockTimeline(every: 1.0 / 20.0) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            let live: Bool = s.glowMotion == 0 && tl.date.timeIntervalSince(audio.lastSample) < 1.5
            let phase: Double = (t * s.glowBPM / 60).truncatingRemainder(dividingBy: 1)
            let kick: Double = live ? audio.level : exp(-4 * phase)
            // No standing floor any more. The old 0.3 / 0.12 minimum kept a thin line drawn round the whole screen and the notch
            // between beats and while paused (the "bar" along the edge and the notch sides on the lock screen).
            let power: Double = playing ? kick * s.glowIntensity : 0
            if s.glowStyle == 4 {
                // Sweep: the reference's travelling arc. Off when nothing plays.
                GlowSweep(colour: colour(t), k: playing ? kick : 0, t: t, thick: CGFloat(0.6 + s.glowThickness / 10.0),
                          spread: CGFloat(0.5 + s.glowBlur / 24), intensity: playing ? s.glowIntensity : 0, onLight: onLight)
            } else {
                GlowRim(colour: colour(t), power: power, t: t, thick: CGFloat(0.6 + s.glowThickness / 10.0),
                        spread: CGFloat(0.5 + s.glowBlur / 24), onLight: onLight)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A neon line round the whole screen edge, notch included. Four strokes of growing width and falling brightness give
/// the bloom without any blur, a light slowly chases round the outline, and a thin hot core sits on top.
/// Used on the lock screen and on the desktop.
struct GlowRim: View {
    let colour: Color
    let power: Double
    let t: Double
    let thick: CGFloat
    /// Settings > Beat Glow > Softness: how far the bloom reaches (1 = the default of 12). It did nothing for this style before.
    var spread: CGFloat = 1
    var onLight: Bool = false

    private var notchW: CGFloat {
        guard let screen = NSScreen.main, screen.auxiliaryTopLeftArea != nil else { return 0 }
        return IslandPanel.notchWidth
    }
    private var notchD: CGFloat { NSScreen.main?.safeAreaInsets.top ?? 0 }

    var body: some View {
        let shape = ScreenOutline(notchWidth: notchW, notchDepth: notchD, corner: 12)
        // Eight strokes that grow gently and fade smoothly, drawn with round joins. Four big steps (2/6/14/28) showed up as
        // visible bands, and the notch's inner corners spiked with mitred joins: that was the stretched, blurred "watermark"
        // that appeared when the glow swelled on a beat.
        let widths: [CGFloat] = [2, 4, 7, 11, 16, 22, 29, 36]
        let alphas: [Double] = [0.95, 0.55, 0.34, 0.21, 0.13, 0.08, 0.045, 0.02]
        // Fade the whole thing out below a small level instead of leaving a hairline: the line grows out of nothing on a beat
        // and is truly gone (nothing drawn) when there is no beat.
        let g: Double = min(1, max(0, (power - 0.04) / 0.2))
        let ink: Color = onLight ? colour.darkened(0.7) : colour
        Group {
            if g > 0.001 {
                ZStack {
                    ForEach(0..<8, id: \.self) { i in
                        shape.stroke(ink.opacity(alphas[i] * power * g * (onLight ? 0.8 : 1)),
                                     style: StrokeStyle(lineWidth: widths[i] * thick * spread * CGFloat(0.4 + 0.6 * g),
                                                        lineCap: .round, lineJoin: .round))
                    }
                    if !onLight && power > 0.3 {         // the thin hot core, only on a real beat
                        shape.stroke(Color.white.opacity(0.5 * power * g), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                    }
                }
                .drawingGroup()                          // flatten once on the GPU, then blend and mask the result (cheaper, no seams)
            }
        }
        .blendMode(onLight ? .normal : .plusLighter)
        .mask(
            AngularGradient(gradient: Gradient(colors: [.white, .white.opacity(0.4), .white, .white.opacity(0.3), .white]),
                            center: .center, angle: .degrees(t * 25))
        )
        .allowsHitTesting(false)
    }
}

/// Soft light in the four corners of the screen.
struct GlowCorners: View {
    let color: Color
    let depth: CGFloat
    let opacity: Double

    var body: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                RadialGradient(colors: [color.opacity(opacity), color.opacity(opacity * 0.3), color.opacity(0)],
                               center: UnitPoint(x: i % 2 == 0 ? 0 : 1, y: i < 2 ? 0 : 1),
                               startRadius: 0, endRadius: depth * 2.2)
            }
        }
        .allowsHitTesting(false)
    }
}

extension Color {
    /// The same colour, darker (1 = unchanged, 0 = black). Used for the glow on a white lock screen.
    func darkened(_ f: Double) -> Color {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return self }
        return Color(red: c.redComponent * f, green: c.greenComponent * f, blue: c.blueComponent * f)
    }
}
