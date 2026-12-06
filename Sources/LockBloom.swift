import SwiftUI
import AppKit

// Bloom (lock style 6): the look of the reference clip, drawn rather than played — one enormous lowercase word
// in a warm, foggy room, the line just sung small above it, the cover ghosted behind in sliced bands, a cream
// bloom low in the frame, dust and grain in the air.
//
// The motion is what the reference is really doing, and it is drawn by the shader itself: this file only says
// where the word is (BloomPose) and what it did over the last shutter; WordMetal.swift runs Needle 1.6's
// fx_zoom fragment over it, all twenty-four copies and the lens's disc included. A word comes out of the back
// of the room, falls onto the frame's left edge and sharpens; when its time is up it shrinks back the way it
// came. Each new word also wipes the room: a sheet of warm fog climbs the frame while the cover smears, so the
// background never cuts.
//
// The file takes plain lines, a position closure and an AudioLevel so the whole look can be rendered
// offscreen and compared with the reference frame by frame.

// MARK: - words

/// One word of the song, the moment it starts being sung, the line it belongs to, and where it sits in that line.
struct BloomWord: Identifiable, Equatable {
    let id: Int
    let text: String
    let start: Double
    let line: Int
    let inLine: Int
}

enum BloomWords {
    /// Splits every line into words and spreads their starts across the line, weighted by length, so a long
    /// word such as "confused" holds the screen longer than "hey".
    static func build(_ lines: [LyricLine]) -> [BloomWord] {
        var out: [BloomWord] = []
        for (i, line) in lines.enumerated() {
            let words = line.s.split(separator: " ").map(String.init).filter { !$0.isEmpty }
            guard !words.isEmpty else { continue }
            let start: Double = line.t
            let end: Double = i + 1 < lines.count ? lines[i + 1].t : start + 4
            let span: Double = max(0.5, (end - start) * 0.94)
            let weights: [Double] = words.map { Double(max($0.count, 2)) }
            let total: Double = max(weights.reduce(0, +), 1)
            var acc: Double = 0
            for (k, word) in words.enumerated() {
                out.append(BloomWord(id: out.count, text: word, start: start + span * acc / total, line: i, inLine: k))
                acc += weights[k]
            }
        }
        return out
    }

    /// The last word that has started by `pos`, or -1 before the first one.
    static func current(_ words: [BloomWord], at pos: Double) -> Int {
        var lo = 0
        var hi = words.count - 1
        var answer = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if words[mid].start <= pos {
                answer = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return answer
    }

    /// Where a word stops being sung: the moment the next one starts, or a beat later on the last word.
    static func end(_ words: [BloomWord], _ i: Int) -> Double {
        guard i >= 0, i < words.count else { return 0 }
        return i + 1 < words.count ? words[i + 1].start : words[i].start + 0.9
    }

    /// Needle's `WordClock.shown`: how fully a word is on screen at `pos`, as the binary computes it.
    ///
    /// The word being sung is 1 for its whole life — and, when the next word is more than 1.8 s away, it
    /// lingers 0.7 s past its end and then goes over 0.35 s. A word already sung is 1 as well, so a line
    /// stacks up behind the one being sung, except when a long instrumental gap came before the current
    /// word: then the word just before it has already left. Words still to come are 0.
    static func shown(_ words: [BloomWord], at pos: Double, _ i: Int) -> Double {
        guard i >= 0, i < words.count else { return 0 }
        let cur: Int = current(words, at: pos)
        guard cur >= 0 else { return 0 }
        let e: Double = end(words, i)
        if i == cur {
            if i + 1 < words.count, words[i + 1].start - e <= 1.8 { return 1 }
            let x: Double = ((pos - e) - 0.7) / 0.35
            return x <= 0 ? 1 : 1 - min(x, 1)
        }
        if i < cur {
            guard i == cur - 1, cur > 0 else { return 1 }
            return words[cur].start - end(words, cur - 1) > 1.8 ? 0 : 1
        }
        return 0
    }

    /// How fresh the last word change is, 1 right at the change falling to 0 over `window`. The room's fog
    /// wipe and the cover's smear are both driven by this.
    static func wipe(_ words: [BloomWord], at pos: Double, window: Double = 0.9) -> Double {
        let cur: Int = current(words, at: pos)
        guard cur >= 0 else { return 0 }
        let since: Double = pos - words[cur].start
        guard since >= 0, since < window else { return 0 }
        let x: Double = since / window
        let attack: Double = min(1, x / 0.16)      // the fog swells in over ~0.15 s instead of flashing
        let y: Double = 1 - x
        return attack * (y * y * (3 - 2 * y))
    }
}

// MARK: - the zoom (ported from Needle 1.6's LyricsShaders/words.metal, fx_zoom)

/// Where one word is at an instant: how big, how far it leans away, where its middle sits in the frame, how
/// far out of focus and how solid.
struct BloomPose {
    var scale: Double = 1
    var turn: Double = 0
    var lean: Double = 0          // 0 flat on the screen, 1 turned away into the room
    var dx: Double = 0
    var dy: Double = 0
    var defocus: Double = 0       // px
    var alpha: Double = 1
}

/// The two journeys a word makes, as positions over time: it arrives from the back of the room, and when its
/// time is up it slips back into it. Everything the trail needs is a difference of this over one shutter.
enum BloomMotion {
    /// One frame at the lock screen's 30 fps: the shutter the trail is measured over.
    static let shutter: Double = 1.0 / 30.0

    /// The word being sung: a third of its size, leaning away and out of focus, and flat and sharp half a
    /// second later.
    static func arriving(since: Double, height: CGFloat, drift: Double) -> BloomPose {
        let p: Double = min(1, max(0, since / 0.54))
        let e: Double = 1 - pow(1 - p, 3)              // ease out: fast approach, soft landing
        let depth: Double = 1 - e
        // it falls into place from above, as the clip's words do: the small copy sits higher than the big one
        return BloomPose(scale: 0.34 + 0.66 * e,
                         turn: 0,
                         lean: depth,
                         dx: drift,
                         dy: -Double(height) * 0.085 * depth,
                         defocus: 18 * depth,
                         alpha: min(1, 0.62 + p * 4.0))
    }

    /// The word just left: it shrinks back through the middle of the frame into the room behind the next one,
    /// gone in a fifth of a second so the two words never read as two lines.
    static func leaving(since: Double, height: CGFloat, drift: Double) -> BloomPose {
        let q: Double = min(1, max(0, since / 0.20))
        let e: Double = q
        return BloomPose(scale: 1 - 0.88 * e,
                         turn: 0,
                         lean: e,
                         dx: drift,
                         dy: Double(height) * 0.055 * e,
                         defocus: 30 * e,
                         alpha: 0.90 * pow(1 - e, 1.9))
    }
}

// MARK: - the stage

/// The words: the line just sung small and dim above, and the word being sung now, huge, front and centre.
struct BloomStage: View {
    let lines: [LyricLine]
    let livePosition: () -> Double
    let size: CGSize
    let colourFor: (Int) -> Color

    @State private var words: [BloomWord]

    init(lines: [LyricLine], livePosition: @escaping () -> Double, size: CGSize,
         colourFor: @escaping (Int) -> Color) {
        self.lines = lines
        self.livePosition = livePosition
        self.size = size
        self.colourFor = colourFor
        _words = State(initialValue: BloomWords.build(lines))
    }

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { _ in
            let pos: Double = livePosition()
            let cur: Int = BloomWords.current(words, at: pos)

            ZStack {
                if words.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.032, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else if cur >= 0 {
                    let w = words[cur]
                    let font = bigSize(w.text)
                    let since: Double = max(0, pos - w.start)
                    ZStack {
                        // the word itself, through Needle's zoom shader
                        MetalWords(size: size, colourFor: colourFor, words: onScreen)
                            .allowsHitTesting(false)
                        if let above = lead(w), !above.isEmpty {
                            Text(above)
                                .font(.system(size: size.height * 0.027, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.36 + 0.14 * (1 - BloomMotion.arriving(
                                    since: since, height: size.height, drift: 0).lean)))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                                .frame(width: size.width * 0.72, alignment: .leading)
                                .offset(x: -size.width * 0.14, y: -(font * 0.62 + size.height * 0.017))
                        }
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .onChange(of: lines) { _, new in words = BloomWords.build(new) }
    }

    /// What the shader draws this frame: the word being sung, and the one leaving while it goes. Each carries
    /// the pose now and one shutter ago, which is all `grow`, `twist` and `shift` need.
    private func onScreen() -> [WordOnScreen] {
        let pos: Double = livePosition()
        let cur: Int = BloomWords.current(words, at: pos)
        guard cur >= 0 else { return [] }
        let since: Double = max(0, pos - words[cur].start)
        let t: Double = Date().timeIntervalSinceReferenceDate
        var out: [WordOnScreen] = []
        if cur > 0, since < 0.20 {
            let w = words[cur - 1]
            let drift: Double = Double(CGFloat(sin(t * 0.19 + Double(w.id) * 1.7)) * size.width * 0.004)
            out.append(WordOnScreen(w, font: bigSize(w.text),
                                    now: BloomMotion.leaving(since: since, height: size.height, drift: drift),
                                    past: BloomMotion.leaving(since: since - BloomMotion.shutter,
                                                              height: size.height, drift: drift)))
        }
        let w = words[cur]
        let drift: Double = Double(CGFloat(sin(t * 0.19 + Double(w.id) * 1.7)) * size.width * 0.007)
        out.append(WordOnScreen(w, font: bigSize(w.text),
                                now: BloomMotion.arriving(since: since, height: size.height, drift: drift),
                                past: BloomMotion.arriving(since: since - BloomMotion.shutter,
                                                          height: size.height, drift: drift)))
        return out
    }

    /// The line so far: the words of this line that have already been sung, which sit small above the giant one.
    /// (The reference shows "'Cause" over "yeah", "but you," over "nobody," — never the line after this one.)
    private func lead(_ w: BloomWord) -> String? {
        guard w.line >= 0, w.line < lines.count else { return nil }
        let words: [String] = lines[w.line].s.split(separator: " ").map(String.init)
        return words.prefix(max(0, min(w.inLine, words.count))).joined(separator: " ")
    }

    /// As wide as the room allows, so "nobody," nearly runs edge to edge (as the reference sits it) without
    /// its last letter being cut off.
    private func bigSize(_ text: String) -> CGFloat {
        let chars: CGFloat = CGFloat(max(text.count, 2))
        return min(size.height * 0.225, size.width * 0.96 / (chars * 0.52))
    }
}

// MARK: - the room

/// A small copy of the cover. Blown up it is a soft wash — and a real blur over a full screen, redrawn every
/// frame, is what makes a lock screen hitch.
final class BloomArt: ObservableObject {
    @Published var far: NSImage?
    private var loaded: URL?

    func load(_ url: URL?) async {
        guard let url, loaded != url else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url), let img = NSImage(data: data) else { return }
        let small: NSImage = Self.shrink(img, to: 256)
        await MainActor.run {
            self.loaded = url
            self.far = small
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

/// The room behind the words: warm brown rather than black, the cover ghosted behind in sliced bands, fog
/// breathing low in the frame and climbing the screen with every new word, a broad cream bloom, drifting
/// sheets of light, dust and grain.
struct BloomBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel
    var lines: [LyricLine] = []
    var livePosition: () -> Double = { 0 }
    var still: NSImage? = nil            // a preloaded cover, for previews and the offscreen render

    @StateObject private var art = BloomArt()
    @State private var words: [BloomWord] = []

    private static let cream = Color(red: 1.0, green: 0.945, blue: 0.85)
    private static let fog = Color(red: 0.87, green: 0.82, blue: 0.72)
    private static let warm = Color(red: 1.0, green: 0.945, blue: 0.86)
    private static let grade = Color(red: 1.0, green: 0.972, blue: 0.935)   // a warm film over the cover, not a grey one

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            ZStack {
                Color(red: 0.050, green: 0.044, blue: 0.038)
                LockTimeline(every: 1.0 / 30.0) { tl in
                    let t: Double = tl.date.timeIntervalSinceReferenceDate
                    let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                    let level: Double = min(1, max(0, live ? audio.level : 0.30 + 0.10 * sin(t * 0.8)))
                    let wipe: Double = BloomWords.wipe(words, at: livePosition())
                    ZStack {
                        ghost(w, h, t, level, wipe)
                        fogWipe(w, h, t, level, wipe)
                        bloom(w, h, t, level)
                        streaks(w, h, t, level)
                        shade(w, h, level, wipe)
                        vignette(w, h)
                        BloomDust(t: t)
                        BloomGrain()
                    }
                    .frame(width: w, height: h)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .task(id: url) { await art.load(url) }
        .onAppear { words = BloomWords.build(lines) }
        .onChange(of: lines) { _, new in words = BloomWords.build(new) }
    }

    /// The cover in its own colours (the clip is a black-and-white film of the screen, not the screen's design),
    /// warm and a little soft, sliced into a few shifted bands, and smeared into the fog on every word change.
    @ViewBuilder
    private func ghost(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double, _ wipe: Double) -> some View {
        if let img = still ?? art.far {
            ZStack {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: w * 1.16, height: h * 1.16)
                    .saturation(1.22)
                    .contrast(1.03)
                    .colorMultiply(Self.grade)
                    .brightness(0.00 + 0.05 * level + 0.06 * wipe)
                    .blur(radius: 2.2 + 8 * wipe)
                    .scaleEffect(1 + 0.03 * level + 0.06 * wipe)
                    .offset(x: CGFloat(sin(t * 0.06)) * w * 0.020, y: CGFloat(cos(t * 0.045)) * h * 0.014)
                    .opacity(0.44 + 0.14 * level + 0.10 * wipe)
                    .mask(ghostMask(w, h))

                // The same face again, but only inside a handful of bands and nudged sideways: the sliced,
                // glitched portrait of the reference.
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: w * 1.16, height: h * 1.16)
                    .saturation(1.22)
                    .contrast(1.03)
                    .colorMultiply(Self.grade)
                    .brightness(0.00 + 0.05 * level)
                    .blur(radius: 2.0)
                    .scaleEffect(1 + 0.03 * level)
                    .offset(x: CGFloat(sin(t * 0.06)) * w * 0.020 + 5,
                            y: CGFloat(cos(t * 0.045)) * h * 0.014)
                    .opacity(0.16 + 0.08 * level)
                    .mask(BloomBands(t: t))
            }
        } else {
            RadialGradient(colors: [tint.opacity(0.24 + 0.10 * level), .clear],
                           center: UnitPoint(x: 0.5, y: 0.42),
                           startRadius: 0, endRadius: max(w, h) * 0.62)
        }
    }

    private func ghostMask(_ w: CGFloat, _ h: CGFloat) -> some View {
        RadialGradient(stops: [
            .init(color: .white, location: 0),
            .init(color: .white.opacity(0.82), location: 0.36),
            .init(color: .clear, location: 1)
        ], center: UnitPoint(x: 0.5, y: 0.50), startRadius: 0, endRadius: max(w, h) * 0.66)
    }

    /// Fog in two parts: the slow fog that always hangs in the room, and the wipe — a wide sheet that climbs
    /// the frame with every new word, blurring the cover as it goes and leaving the room milky behind.
    private func fogWipe(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double, _ wipe: Double) -> some View {
        let rise: CGFloat = CGFloat(0.55 - 0.85 * (1 - wipe))
        return ZStack {
            fogBlob(w, h, x: 0.24 + 0.05 * sin(t * 0.07), y: 0.84 + 0.03 * cos(t * 0.06),
                    r: 0.80, o: 0.17 + 0.07 * level)
            fogBlob(w, h, x: 0.80 + 0.04 * sin(t * 0.05 + 1.9), y: 0.70 + 0.04 * cos(t * 0.07),
                    r: 0.64, o: 0.10 + 0.05 * level)
            // the wipe itself: a wide sheet of fog that climbs the frame and leaves the room milky
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: Self.fog.opacity(0.20), location: 0.24),
                .init(color: Self.cream.opacity(0.26), location: 0.48),
                .init(color: Self.fog.opacity(0.19), location: 0.74),
                .init(color: .clear, location: 1)
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: w * 2.0, height: h * 1.15)
            .blur(radius: 70)
            .rotationEffect(.degrees(-6))
            .position(x: w * 0.44, y: h * rise)
            .opacity(0.90 * wipe)
            fogBlob(w, h, x: 0.46, y: Double(rise), r: 0.80, o: 0.07 * wipe)
            // and a veil over the whole frame, so the wipe reads as fog passing, not a lamp switching on
            Self.cream.opacity(0.14 * wipe)
        }
        .blendMode(.plusLighter)
    }

    private func fogBlob(_ w: CGFloat, _ h: CGFloat, x: Double, y: Double, r: Double, o: Double) -> some View {
        RadialGradient(colors: [Self.fog.opacity(o), Self.fog.opacity(o * 0.40), .clear],
                       center: UnitPoint(x: x, y: y), startRadius: 0,
                       endRadius: max(w, h) * CGFloat(r))
    }

    /// Cream light low in the frame, the cover's colour beneath it and a little white high and to the right.
    private func bloom(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double) -> some View {
        ZStack {
            RadialGradient(colors: [Self.cream.opacity(0.20 + 0.12 * level),
                                    Self.cream.opacity(0.06), .clear],
                           center: UnitPoint(x: 0.27 + 0.05 * sin(t * 0.11), y: 0.82 + 0.03 * cos(t * 0.09)),
                           startRadius: 0, endRadius: max(w, h) * CGFloat(0.72 + 0.08 * level))
            RadialGradient(colors: [tint.opacity(0.24 + 0.12 * level), .clear],
                           center: UnitPoint(x: 0.16 + 0.03 * sin(t * 0.08), y: 0.88),
                           startRadius: 0, endRadius: max(w, h) * 0.62)
            RadialGradient(colors: [Self.warm.opacity(0.11 + 0.05 * level), .clear],
                           center: UnitPoint(x: 0.84, y: 0.16 + 0.03 * sin(t * 0.06)),
                           startRadius: 0, endRadius: max(w, h) * 0.46)
        }
        .blendMode(.plusLighter)
    }

    /// The thin sheets of light that drift across the room in the reference.
    private func streaks(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double) -> some View {
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                let drift: Double = 0.5 + 0.5 * sin(t * 0.045 + Double(i) * 2.1)
                LinearGradient(colors: [.clear, .white.opacity(0.10 + 0.04 * level), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.7, height: h * (0.05 + 0.02 * Double(i)))
                    .rotationEffect(.degrees(-24 + Double(i) * 10))
                    .blur(radius: 26)
                    .position(x: w * (0.16 + 0.70 * drift), y: h * (0.30 + 0.26 * Double(i)))
            }
        }
        .blendMode(.plusLighter)
    }

    /// Dark at the top, milky overall, with a quiet pool of shade so the white word always reads.
    private func shade(_ w: CGFloat, _ h: CGFloat, _ level: Double, _ wipe: Double) -> some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.60), location: 0),
                .init(color: .black.opacity(0.16), location: 0.24),
                .init(color: .clear, location: 0.48),
                .init(color: .black.opacity(0.12), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            Self.cream.opacity(0.012 + 0.035 * level + 0.07 * wipe)
                .blendMode(.plusLighter)
            RadialGradient(colors: [.black.opacity(0.22), .clear],
                           center: UnitPoint(x: 0.5, y: 0.52), startRadius: 0, endRadius: max(w, h) * 0.48)
        }
    }

    private func vignette(_ w: CGFloat, _ h: CGFloat) -> some View {
        RadialGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.20), location: 0.62),
            .init(color: .black.opacity(0.66), location: 1)
        ], center: UnitPoint(x: 0.5, y: 0.45), startRadius: 0, endRadius: max(w, h) * 0.74)
    }
}

/// A few horizontal bands drifting slowly, used to show a second, shifted copy of the cover inside them.
struct BloomBands: View {
    let t: Double

    var body: some View {
        Canvas { ctx, size in
            for i in 0..<5 {
                let phase: Double = t * 0.05 + Double(i) * 1.3
                let y: Double = Double(size.height) * (0.10 + 0.180 * Double(i) + 0.012 * sin(phase))
                let bh: Double = Double(size.height) * (0.018 + 0.024 * (0.5 + 0.5 * sin(phase * 1.7 + 1)))
                ctx.fill(Path(CGRect(x: -size.width, y: y, width: size.width * 3, height: bh)),
                         with: .color(.white))
            }
        }
        .blur(radius: 1.2)
        .allowsHitTesting(false)
    }
}

// MARK: - air

/// Slow dust, lit only where the bloom is.
struct BloomDust: View {
    let t: Double

    private struct Mote {
        let x: Double, y: Double, vx: Double, vy: Double, r: Double, phase: Double
    }

    private static let motes: [Mote] = (0..<52).map { _ in
        Mote(x: .random(in: 0...1), y: .random(in: 0...1),
             vx: .random(in: -0.007...0.007), vy: .random(in: -0.005...0.005),
             r: .random(in: 0.7...2.4), phase: .random(in: 0...6.28))
    }

    var body: some View {
        Canvas { ctx, size in
            for m in Self.motes {
                let x: Double = Self.wrap(m.x + m.vx * t)
                let y: Double = Self.wrap(m.y + m.vy * t)
                ctx.opacity = 0.08 + 0.30 * (0.5 + 0.5 * sin(t * 0.9 + m.phase))
                let rect = CGRect(x: x * size.width, y: y * size.height, width: m.r, height: m.r)
                ctx.fill(Path(ellipseIn: rect), with: .color(.white))
            }
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
    }

    private static func wrap(_ v: Double) -> Double {
        let f: Double = v.truncatingRemainder(dividingBy: 1)
        return f < 0 ? f + 1 : f
    }
}

/// A fixed tile of fine noise, laid over the room once — the filmed grain of the reference, for the price of one
/// tiled image instead of per-frame drawing.
struct BloomGrain: View {
    private static let tile: NSImage = {
        let side = 96
        let img = NSImage(size: NSSize(width: side, height: side))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32),
              let data = rep.bitmapData else { return img }
        for i in 0..<(side * side) {
            let v = UInt8.random(in: 88...168)
            let o = i * 4
            data[o] = v
            data[o + 1] = v
            data[o + 2] = v
            data[o + 3] = 255
        }
        img.addRepresentation(rep)
        return img
    }()

    var body: some View {
        Image(nsImage: Self.tile)
            .resizable(resizingMode: .tile)
            .opacity(0.050)
            .blendMode(.overlay)
            .allowsHitTesting(false)
    }
}
