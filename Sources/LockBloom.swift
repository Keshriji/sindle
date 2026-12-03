import SwiftUI
import AppKit

// Bloom (lock style 6): the look of the reference clip, drawn rather than played — one enormous lowercase word
// in a warm, foggy room, the line just sung small above it, the cover ghosted behind in sliced bands, a cream
// bloom low in the frame, dust and grain in the air.
//
// The motion is what the reference is really doing. Every word arrives from behind the screen — small,
// defocused and dim — and travels forward until it is huge and sharp, its plane turning in perspective as if a
// camera were tracking past it. A word that is done slips back into the dark the same way. And each new word
// wipes the room: a sheet of warm fog climbs the frame while the cover smears, so the background never cuts.
//
// The file takes plain lines, a position closure and an AudioLevel so the whole look can be rendered
// offscreen and compared with the reference frame by frame.

// MARK: - words

/// One word of the song, the moment it starts being sung, and the line it belongs to.
struct BloomWord: Identifiable, Equatable {
    let id: Int
    let text: String
    let start: Double
    let line: Int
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
                out.append(BloomWord(id: out.count, text: word, start: start + span * acc / total, line: i))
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
        LockTimeline(every: 1.0 / 30.0) { tl in
            let pos: Double = livePosition()
            let cur: Int = BloomWords.current(words, at: pos)
            let t: Double = tl.date.timeIntervalSinceReferenceDate

            ZStack {
                if words.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.032, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else if cur >= 0 {
                    let since: Double = max(0, pos - words[cur].start)
                    ZStack {
                        if cur > 0, since < 0.34 {
                            back(words[cur - 1], since: since, t: t)
                        }
                        front(words[cur], since: since, t: t)
                    }
                    // the whole word plane rides a slow camera: it leans and slides a hair, separate from the
                    // cover behind it, which is what makes the words feel like they sit in the room
                    .rotation3DEffect(.degrees(1.3 * sin(t * 0.23)), axis: (x: 0.35, y: 1, z: 0),
                                      anchor: .center, perspective: 0.18)
                    .offset(x: CGFloat(sin(t * 0.17)) * size.width * 0.006)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .onChange(of: lines) { _, new in words = BloomWords.build(new) }
    }

    /// The word being sung: it comes from the back of the room — small, turned away and out of focus — and
    /// travels forward until it is huge, flat and sharp. `since` is the time since it started.
    private func front(_ w: BloomWord, since: Double, t: Double) -> some View {
        let p: Double = min(1, max(0, since / 0.52))
        let e: Double = 1 - pow(1 - p, 3)          // ease out: fast approach, soft landing
        let depth: Double = 1 - e
        let font: CGFloat = bigSize(w.text)
        let above: String = (w.line > 0 && w.line - 1 < lines.count) ? lines[w.line - 1].s : ""
        let drift: CGFloat = CGFloat(sin(t * 0.19 + Double(w.id) * 1.7)) * size.width * 0.007

        return VStack(spacing: size.height * 0.017) {
            if !above.isEmpty {
                Text(above)
                    .font(.system(size: size.height * 0.027, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.30 + 0.16 * e))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(width: size.width * 0.78)
                    .offset(x: -drift * 1.5, y: size.height * 0.018 * depth)
                    .blur(radius: CGFloat(5 * depth))
            }
            Text(w.text)
                .font(.system(size: font, weight: .bold))
                .tracking(font * (0.055 * depth - 0.024))
                .foregroundStyle(colourFor(w.id))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(width: size.width)
                .shadow(color: .black.opacity(0.34), radius: font * 0.09, y: font * 0.03)
                .shadow(color: .white.opacity(0.13), radius: font * 0.14)
                .scaleEffect(0.34 + 0.66 * CGFloat(e))
                .rotation3DEffect(.degrees(38 * depth), axis: (x: 1, y: 0, z: 0),
                                  anchor: .center, perspective: 0.6)
                .rotation3DEffect(.degrees(-12 * depth), axis: (x: 0, y: 1, z: 0),
                                  anchor: .center, perspective: 0.6)
                .blur(radius: CGFloat(26 * depth))
                .opacity(min(1, p * 1.6))
                .offset(x: drift, y: size.height * 0.055 * depth)
        }
        .offset(y: size.height * 0.005)          // a hair below the middle, as the reference sits it
    }

    /// The word just left behind: it sinks back into the room, shrinking and losing focus.
    private func back(_ w: BloomWord, since: Double, t: Double) -> some View {
        let q: Double = min(1, max(0, since / 0.30))
        let e: Double = 1 - pow(1 - q, 2)
        let font: CGFloat = bigSize(w.text)

        return Text(w.text)
            .font(.system(size: font, weight: .bold))
            .tracking(font * -0.024)
            .foregroundStyle(colourFor(w.id))
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(width: size.width)
            .shadow(color: .white.opacity(0.12), radius: font * 0.12)
            .scaleEffect(1 - 0.62 * CGFloat(e))
            .rotation3DEffect(.degrees(38 * e), axis: (x: 1, y: 0, z: 0),
                              anchor: .center, perspective: 0.6)
            .blur(radius: CGFloat(30 * e))
            .opacity(0.55 * (1 - e))
            .offset(y: -size.height * 0.03 * e)
            .offset(y: size.height * 0.005)
    }

    /// As wide as the room allows, so "nobody," runs edge to edge and "you," nearly does too.
    private func bigSize(_ text: String) -> CGFloat {
        let chars: CGFloat = CGFloat(max(text.count, 2))
        return min(size.height * 0.235, size.width * 1.04 / (chars * 0.52))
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

    /// The cover as a memory: warm (never black and white), low in contrast, sliced into a few shifted bands,
    /// and smeared into the fog on every word change.
    @ViewBuilder
    private func ghost(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double, _ wipe: Double) -> some View {
        if let img = still ?? art.far {
            ZStack {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: w * 1.16, height: h * 1.16)
                    .saturation(0.28)
                    .colorMultiply(Self.warm)
                    .contrast(0.94)
                    .brightness(0.00 + 0.05 * level + 0.06 * wipe)
                    .blur(radius: 2.6 + 8 * wipe)
                    .scaleEffect(1 + 0.03 * level + 0.06 * wipe)
                    .offset(x: CGFloat(sin(t * 0.06)) * w * 0.020, y: CGFloat(cos(t * 0.045)) * h * 0.014)
                    .opacity(0.26 + 0.12 * level + 0.12 * wipe)
                    .mask(ghostMask(w, h))

                // The same face again, but only inside a handful of bands and nudged sideways: the sliced,
                // glitched portrait of the reference.
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: w * 1.16, height: h * 1.16)
                    .saturation(0.28)
                    .colorMultiply(Self.warm)
                    .contrast(0.94)
                    .brightness(0.00 + 0.05 * level)
                    .blur(radius: 2.0)
                    .scaleEffect(1 + 0.03 * level)
                    .offset(x: CGFloat(sin(t * 0.06)) * w * 0.020 + 5,
                            y: CGFloat(cos(t * 0.045)) * h * 0.014)
                    .opacity(0.10 + 0.06 * level)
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
                .init(color: Self.fog.opacity(0.13), location: 0.24),
                .init(color: Self.cream.opacity(0.17), location: 0.48),
                .init(color: Self.fog.opacity(0.12), location: 0.74),
                .init(color: .clear, location: 1)
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: w * 2.0, height: h * 1.15)
            .blur(radius: 70)
            .rotationEffect(.degrees(-6))
            .position(x: w * 0.44, y: h * rise)
            .opacity(0.90 * wipe)
            fogBlob(w, h, x: 0.46, y: Double(rise), r: 0.80, o: 0.07 * wipe)
            // and a veil over the whole frame, so the wipe reads as fog passing, not a lamp switching on
            Self.cream.opacity(0.10 * wipe)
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
            RadialGradient(colors: [Self.cream.opacity(0.26 + 0.14 * level),
                                    Self.cream.opacity(0.08), .clear],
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
            Self.cream.opacity(0.035 + 0.04 * level + 0.06 * wipe)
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
