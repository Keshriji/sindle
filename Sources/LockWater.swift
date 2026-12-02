import SwiftUI
import AppKit

// Water: the album cover itself, large and sharp, moving like the surface of a pool, with ripples that spread out
// on every beat and lyrics that rise out of the water one word at a time.
//  - HiResCover: the cover at up to 1400 px (the other backdrops use a 24 px blur, which is why they look soft).
//  - WaterBackdrop: the cover cut into thin strips that sway sideways, two layers in opposite phase so they
//    shimmer; ripple rings that magnify the cover like a lens; drifting light lines on top.
//  - WaterLyricStage: lines scroll up a soft column, the line being sung lights up word by word.

// MARK: - the cover, in high quality

final class HiResCover: ObservableObject {
    @Published var image: NSImage?
    private var loaded: URL?

    func load(_ url: URL?) async {
        guard let url else { return }
        let already: Bool = await MainActor.run { self.loaded == url }
        if already { return }
        let better: URL = Self.upgraded(url)
        var data: Data? = nil
        if let got = try? await URLSession.shared.data(from: better) { data = got.0 }
        if data == nil, better != url, let got = try? await URLSession.shared.data(from: url) { data = got.0 }
        guard let bytes = data, let img = NSImage(data: bytes) else { return }
        let out: NSImage = Self.limit(img, side: 1400)
        await MainActor.run {
            self.loaded = url
            self.image = out
        }
    }

    /// Apple's artwork links carry their size in the name ("100x100bb.jpg"); ask for the big one.
    private static func upgraded(_ url: URL) -> URL {
        guard url.host?.contains("mzstatic.com") == true else { return url }
        let text: String = url.absoluteString
        let big: String = text.replacingOccurrences(of: "/\\d+x\\d+(bb)?\\.(jpg|png)$", with: "/1400x1400bb.$2", options: .regularExpression)
        return URL(string: big) ?? url
    }

    /// Never scales up, only down: a huge cover is reduced so the screen is not asked to redraw a 4000 px picture.
    private static func limit(_ img: NSImage, side: CGFloat) -> NSImage {
        let w: CGFloat = img.size.width
        let h: CGFloat = img.size.height
        let longest: CGFloat = max(w, h)
        guard longest > side, longest > 0 else { return img }
        let k: CGFloat = side / longest
        let out = NSImage(size: NSSize(width: w * k, height: h * k))
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: w * k, height: h * k), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }
}

// MARK: - ripples

/// Remembers where and when ripples started. A new one begins on a detected beat, or every few seconds when no
/// live audio is arriving (the tap is not allowed yet, or the sound is silent).
final class RippleBook {
    struct Ring {
        let born: Double
        let x: Double
        let y: Double
    }

    var rings: [Ring] = []
    private var lastBirth: Double = 0
    private var armed = true

    private func unit(_ v: Double) -> Double {
        let s: Double = sin(v) * 43758.5453
        return s - floor(s)
    }

    func step(now: Double, level: Double, live: Bool) {
        rings.removeAll { now - $0.born > 6.5 }
        if level < 0.4 { armed = true }
        var spawn = false
        if live {
            if level > 0.88 && armed && now - lastBirth > 0.8 { spawn = true; armed = false }
        } else if now - lastBirth > 2.4 {
            spawn = true
        }
        guard spawn else { return }
        lastBirth = now
        let x: Double = 0.18 + 0.64 * unit(now * 12.9898)
        let y: Double = 0.22 + 0.56 * unit(now * 78.233)
        rings.append(Ring(born: now, x: x, y: y))
        if rings.count > 5 { rings.removeFirst() }
    }
}

// MARK: - the water

enum WaterPainter {
    /// The rectangle that makes the picture cover the whole screen, a little oversize so the sway never shows an edge.
    static func fillRect(_ img: CGSize, _ size: CGSize, zoom: CGFloat) -> CGRect {
        let ia: CGFloat = img.width / max(img.height, 1)
        let sa: CGFloat = size.width / max(size.height, 1)
        var w: CGFloat = size.width
        var h: CGFloat = size.width / max(ia, 0.01)
        if ia > sa {
            h = size.height
            w = size.height * ia
        }
        w *= zoom
        h *= zoom
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    static func paint(_ ctx: inout GraphicsContext, size: CGSize, img: NSImage, t: Double, level: Double, rings: [RippleBook.Ring]) {
        let art = ctx.resolve(Image(nsImage: img))
        let rect: CGRect = fillRect(img.size, size, zoom: 1.10 + 0.012 * CGFloat(level))

        // 1. The surface: thin horizontal strips of the cover, each pushed sideways by a travelling wave.
        // The second pass runs the wave the other way at half strength, which melts the steps between strips and
        // makes the picture shimmer the way a pool does.
        let strips: Int = 72
        let stripH: CGFloat = size.height / CGFloat(strips)
        let amp: CGFloat = size.width * CGFloat(0.006 + 0.004 * level)
        for pass in 0..<2 {
            let dir: Double = pass == 0 ? 1.0 : -1.0
            for i in 0..<strips {
                let yn: Double = Double(i) / Double(strips)
                let w1: Double = sin(yn * 17.0 + t * 0.8 * dir)
                let w2: Double = 0.55 * sin(yn * 41.0 - t * 1.25 * dir + 1.3)
                let dx: CGFloat = amp * CGFloat(w1 + w2)
                var layer = ctx
                layer.opacity = pass == 0 ? 1.0 : 0.5
                layer.clip(to: Path(CGRect(x: 0, y: CGFloat(i) * stripH, width: size.width, height: stripH + 1)))
                layer.translateBy(x: dx, y: 0)
                layer.draw(art, in: rect)
            }
        }

        // 2. Ripples: a ring-shaped window that shows the cover slightly magnified, like a lens of water, with a thin
        // bright rim. Each ring widens, thins and fades over six seconds. They are drawn flattened (a pool seen at an angle).
        for r in rings {
            let age: Double = t - r.born
            let p: Double = min(max(age / 6.0, 0), 1)
            let a: Double = pow(1.0 - p, 1.4)
            if a < 0.01 { continue }
            let cx: CGFloat = CGFloat(r.x) * size.width
            let cy: CGFloat = CGFloat(r.y) * size.height
            let rad: CGFloat = CGFloat(p) * size.width * 0.5 + size.width * 0.01
            let oval = CGRect(x: cx - rad, y: cy - rad * 0.6, width: rad * 2, height: rad * 1.2)
            let thick: CGFloat = size.width * 0.03 * CGFloat(1.0 - 0.4 * p)
            let band: Path = Path(ellipseIn: oval).strokedPath(StrokeStyle(lineWidth: thick))
            let zoom: CGFloat = 1.0 + 0.07 * CGFloat(a)
            var lens = ctx
            lens.clip(to: band)
            lens.opacity = a
            lens.translateBy(x: cx, y: cy)
            lens.scaleBy(x: zoom, y: zoom)
            lens.translateBy(x: -cx, y: -cy)
            lens.draw(art, in: rect)

            var shine = ctx
            shine.blendMode = .plusLighter
            shine.stroke(Path(ellipseIn: oval), with: .color(.white.opacity(0.30 * a)), lineWidth: 1.4)
            shine.stroke(Path(ellipseIn: oval.insetBy(dx: thick * 0.5, dy: thick * 0.3)),
                         with: .color(.white.opacity(0.10 * a)), lineWidth: thick * 0.5)
        }

        // 3. Light on the water: a few long wavy lines that drift and brighten a little with the music.
        var glint = ctx
        glint.blendMode = .plusLighter
        let steps: Int = 40
        for j in 0..<10 {
            var path = Path()
            let base: CGFloat = size.height * (0.08 + 0.09 * CGFloat(j))
            let phase: Double = Double(j) * 1.7
            for k in 0...steps {
                let x: CGFloat = size.width * CGFloat(k) / CGFloat(steps)
                let wob1: Double = sin(Double(k) * 0.35 + t * 0.7 + phase)
                let wob2: Double = sin(Double(k) * 0.9 - t * 0.5 + phase)
                let y: CGFloat = base + CGFloat(wob1) * size.height * 0.012 + CGFloat(wob2) * size.height * 0.006
                if k == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            glint.stroke(path, with: .color(.white.opacity(0.035 + 0.03 * level)), lineWidth: 2 + CGFloat(j % 3))
        }
    }
}

struct WaterBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel
    @StateObject private var cover = HiResCover()
    @State private var book = RippleBook()

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 24.0) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let level: Double = live ? audio.level : 0.3 + 0.2 * sin(t * 1.1)
                let _ = book.step(now: t, level: level, live: live)
                let w: CGFloat = g.size.width
                let h: CGFloat = g.size.height
                ZStack {
                    Color.black
                    if let img = cover.image {
                        Canvas { ctx, size in
                            WaterPainter.paint(&ctx, size: size, img: img, t: t, level: level, rings: book.rings)
                        }
                    } else {
                        tint.opacity(0.35)
                    }
                    // a pool of the cover's colour that swells with the sound
                    RadialGradient(colors: [tint.opacity(0.18 + 0.22 * level), .clear], center: UnitPoint(x: 0.3, y: 0.4),
                                   startRadius: 0, endRadius: w * 0.45)
                        .blendMode(.plusLighter)
                    // keep the words readable: darker towards the right where they sit, and at the very top and bottom
                    LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.46)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.4)], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: w * 0.3, endRadius: w * 0.8)
                    Specks(t: t).opacity(0.5)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .task(id: url) { await cover.load(url) }
    }
}

// MARK: - the words

/// Puts words side by side and wraps them onto new rows, left aligned.
struct WaterFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? CGFloat.infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(bounds.width, subviews)
        for (i, f) in result.frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY),
                              proposal: ProposedViewSize(width: f.width, height: f.height))
        }
    }

    private func arrange(_ maxW: CGFloat, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        var widest: CGFloat = 0
        for sv in subviews {
            let sz: CGSize = sv.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + lineSpacing
                rowH = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + rowH), frames)
    }
}

/// One lyric line. `active` is the word being sung: -1 before the line starts, `words.count` once it is over.
/// Words not yet sung wait dim and slightly soft; the word being sung lifts, swells and glows; sung words settle bright.
struct WaterLine: View {
    let words: [String]
    let active: Int
    let tone: Color
    let fs: CGFloat

    var body: some View {
        WaterFlow(spacing: fs * 0.26, lineSpacing: fs * 0.1) {
            ForEach(0..<words.count, id: \.self) { k in word(k) }
        }
    }

    private func word(_ k: Int) -> some View {
        let sung: Bool = k < active
        let now: Bool = k == active
        let opacity: Double = sung ? 0.92 : (now ? 1.0 : 0.34)
        let soft: CGFloat = (sung || now) ? 0 : fs * 0.035
        return Text(words[k])
            .font(.system(size: fs, weight: .bold))
            .tracking(-fs * 0.02)
            .foregroundStyle(now ? tone : Color.white)
            .opacity(opacity)
            .blur(radius: soft)
            .scaleEffect(now ? 1.06 : 1.0, anchor: .bottom)
            .offset(y: now ? -fs * 0.05 : 0)
            .shadow(color: tone.opacity(now ? 0.75 : 0), radius: fs * 0.28)
            .animation(.spring(response: 0.42, dampingFraction: 0.7), value: active)
    }
}

/// Places one line in the column. `cursor` is which line is in front; being Animatable, the whole scroll is driven
/// frame by frame from one animated number: lines away from the front slide, shrink, blur and fade.
struct WaterSlot: ViewModifier, Animatable {
    var cursor: Double
    let index: Double
    let pitch: CGFloat

    var animatableData: Double {
        get { cursor }
        set { cursor = newValue }
    }

    func body(content: Content) -> some View {
        let d: Double = index - cursor
        let a: Double = abs(d)
        let scale: CGFloat = CGFloat(max(0.78, 1.0 - 0.09 * a))
        var fade: Double = a < 3.2 ? max(0.0, 1.0 - 0.3 * a) : 0.0
        if d < 0 { fade *= 0.75 }
        let blur: CGFloat = CGFloat(min(a, 3.0) * 2.2)
        return content
            .scaleEffect(scale, anchor: .leading)
            .blur(radius: blur)
            .opacity(fade)
            .offset(y: CGFloat(d) * pitch)
    }
}

struct WaterLyricStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @State private var wordsOf: [[String]] = []
    @State private var timings: [[Double]] = []
    @State private var cursor: Double = 0

    private var colX: CGFloat { size.width * 0.42 }
    private var colW: CGFloat { size.width * 0.50 }
    private var fs: CGFloat { min(size.height * 0.052, colW / 11) }
    private var pitch: CGFloat { fs * 3.0 }

    var body: some View {
        LockTimeline(every: 0.06) { _ in
            let pos: Double = lockLivePos(track)
            let cur: Int = lyrics.index(at: pos) ?? -1
            ZStack(alignment: .leading) {
                if wordsOf.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.035, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    ForEach(window(cur), id: \.self) { i in line(i, cur: cur, pos: pos) }
                }
            }
            .padding(.leading, colX)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .onChange(of: cur) { _, n in
                withAnimation(.spring(response: 0.7, dampingFraction: 0.86)) { cursor = Double(max(n, 0)) }
            }
        }
        .onAppear {
            rebuild(lyrics.lines)
            cursor = Double(max(lyrics.index(at: lockLivePos(track)) ?? 0, 0))
        }
        .onChange(of: lyrics.lines) { _, new in rebuild(new) }
    }

    private func line(_ i: Int, cur: Int, pos: Double) -> some View {
        let words: [String] = wordsOf[i]
        let times: [Double] = timings[i]
        var active: Int = -1
        if i < cur {
            active = words.count
        } else if i == cur {
            active = times.lastIndex(where: { $0 <= pos }) ?? -1
        }
        return WaterLine(words: words, active: active, tone: colourFor(i), fs: fs)
            .frame(width: colW, alignment: .leading)
            .modifier(WaterSlot(cursor: cursor, index: Double(i), pitch: pitch))
    }

    /// Only the few lines near the front can be seen, so only those are drawn.
    private func window(_ cur: Int) -> [Int] {
        guard !wordsOf.isEmpty else { return [] }
        let lo: Int = max(0, max(cur, 0) - 2)
        let hi: Int = min(wordsOf.count - 1, max(cur, 0) + 3)
        guard lo <= hi else { return [] }
        return Array(lo...hi)
    }

    /// Splits every line into words and spreads their start times across the line, longer words taking longer.
    private func rebuild(_ lines: [LyricLine]) {
        var allWords: [[String]] = []
        var allTimes: [[Double]] = []
        for (i, ln) in lines.enumerated() {
            var words: [String] = ln.s.split(separator: " ").map(String.init)
            if words.isEmpty { words = ["♪"] }
            let start: Double = ln.t
            let end: Double = i + 1 < lines.count ? lines[i + 1].t : start + 4
            let span: Double = max(0.6, (end - start) * 0.9)
            let weights: [Double] = words.map { Double(max($0.count, 2)) }
            let total: Double = weights.reduce(0, +)
            var acc: Double = 0
            var times: [Double] = []
            for wgt in weights {
                times.append(start + span * acc / total)
                acc += wgt
            }
            allWords.append(words)
            allTimes.append(times)
        }
        wordsOf = allWords
        timings = allTimes
    }
}
