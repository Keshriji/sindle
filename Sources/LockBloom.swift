import SwiftUI
import AppKit

// Bloom (lock style 6): the look from the reference clip, drawn rather than played — one enormous lowercase
// word in the middle of a dark room, the line just sung small above it, the cover ghosted in monochrome
// behind, a soft light bloom drifting across the screen and dust hanging in the air.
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
}

// MARK: - the stage

/// The words: the line just sung, small and dim above, and the word being sung now, huge and centred.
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
        LockTimeline(every: 0.08) { tl in
            let pos: Double = livePosition()
            let cur: Int = BloomWords.current(words, at: pos)
            let line: Int = cur >= 0 ? words[cur].line : 0
            let word: String = cur >= 0 ? words[cur].text : ""
            let before: String = (line > 0 && line - 1 < lines.count) ? lines[line - 1].s : ""
            let t: Double = tl.date.timeIntervalSinceReferenceDate

            ZStack {
                if words.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.032, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    VStack(spacing: size.height * 0.012) {
                        if !before.isEmpty {
                            Text(before)
                                .font(.system(size: size.height * 0.023, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.42))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                                .frame(width: size.width * 0.8)
                                // a slow sideways float, as the small line drifts in the reference
                                .offset(x: CGFloat(sin(t * 0.17 + Double(line))) * size.width * 0.018)
                                .transition(.opacity)
                        }
                        Text(word)
                            .font(.system(size: bigSize(word), weight: .bold))
                            .tracking(-bigSize(word) * 0.02)
                            .foregroundStyle(colourFor(max(cur, 0)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.35)
                            .shadow(color: .black.opacity(0.38), radius: bigSize(word) * 0.10, y: bigSize(word) * 0.03)
                            .shadow(color: .white.opacity(0.18), radius: bigSize(word) * 0.16)
                            .id(cur)
                            .transition(.asymmetric(insertion: .scale(scale: 1.05).combined(with: .opacity),
                                                    removal: .opacity))
                    }
                    .frame(width: size.width, height: size.height)
                    .animation(.spring(response: 0.32, dampingFraction: 0.82), value: cur)
                }
            }
            .frame(width: size.width, height: size.height)
            .offset(y: -size.height * 0.025)          // the reference sits the word a touch above the middle
        }
        .onChange(of: lines) { _, new in words = BloomWords.build(new) }
    }

    /// As wide as the room allows, so "confused" fills the screen and "I" stays a word rather than a wall.
    private func bigSize(_ text: String) -> CGFloat {
        let chars: CGFloat = CGFloat(max(text.count, 2))
        return min(size.height * 0.150, size.width * 0.86 / (chars * 0.52))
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
        let small: NSImage = Self.shrink(img, to: 128)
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

/// The room behind the words: black, the cover ghosted in monochrome and washed into the light, a broad cream
/// bloom breathing with the music, drifting sheets of light, dust in the air and a little grain over everything.
struct BloomBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel
    var still: NSImage? = nil            // a preloaded cover, for previews and the offscreen render

    @StateObject private var art = BloomArt()

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            ZStack {
                Color.black
                LockTimeline(every: 1.0 / 30.0) { tl in
                    let t: Double = tl.date.timeIntervalSinceReferenceDate
                    let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                    let level: Double = min(1, max(0, live ? audio.level : 0.28 + 0.10 * sin(t * 0.8)))
                    ZStack {
                        ghost(w, h, t, level)
                        bloom(w, h, t, level)
                        streaks(w, h, t, level)
                        LinearGradient(stops: [
                            .init(color: .black.opacity(0.38), location: 0),
                            .init(color: .clear, location: 0.44),
                            .init(color: .black.opacity(0.08), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                        // The room is not black, it is milky: a little light lifts the whole frame.
                        Color(red: 1, green: 0.96, blue: 0.90).opacity(0.05 + 0.05 * level)
                            .blendMode(.plusLighter)
                        // A quiet pool of shade under the words: the huge word stays white on a bright cover.
                        RadialGradient(colors: [.black.opacity(0.24), .clear],
                                       center: UnitPoint(x: 0.5, y: 0.44), startRadius: 0, endRadius: max(w, h) * 0.46)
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
    }

    /// The cover as a memory: monochrome, soft, breathing slightly, fading into the dark at the edges.
    @ViewBuilder
    private func ghost(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double) -> some View {
        if let img = still ?? art.far {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: w * 1.1, height: h * 1.1)
                .saturation(0)
                .contrast(0.92)
                .brightness(0.08 + 0.10 * level)
                .blur(radius: 1.4)
                .scaleEffect(1 + 0.035 * level)
                .offset(x: CGFloat(sin(t * 0.07)) * w * 0.012, y: CGFloat(cos(t * 0.05)) * h * 0.008)
                .opacity(0.16 + 0.12 * level)
                .mask(
                    RadialGradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white.opacity(0.85), location: 0.42),
                        .init(color: .clear, location: 1)
                    ], center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: max(w, h) * 0.78)
                )
        } else {
            RadialGradient(colors: [tint.opacity(0.26 + 0.10 * level), .clear],
                           center: UnitPoint(x: 0.5, y: 0.44),
                           startRadius: 0, endRadius: max(w, h) * 0.62)
        }
    }

    /// Two broad pools of light — warm white in the middle, the cover's colour low down — drifting slowly and
    /// swelling on the beat.
    private func bloom(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double) -> some View {
        ZStack {
            RadialGradient(colors: [Color(red: 1, green: 0.96, blue: 0.90).opacity(0.30 + 0.18 * level),
                                    .white.opacity(0.12), .clear],
                           center: UnitPoint(x: 0.5 + 0.06 * sin(t * 0.13), y: 0.32 + 0.03 * cos(t * 0.11)),
                           startRadius: 0, endRadius: max(w, h) * CGFloat(0.62 + 0.08 * level))
            RadialGradient(colors: [tint.opacity(0.34 + 0.14 * level), .clear],
                           center: UnitPoint(x: 0.30 + 0.04 * sin(t * 0.09), y: 0.80 + 0.02 * cos(t * 0.07)),
                           startRadius: 0, endRadius: max(w, h) * 0.70)
            RadialGradient(colors: [.white.opacity(0.10), .clear],
                           center: UnitPoint(x: 0.86, y: 0.16 + 0.03 * sin(t * 0.06)),
                           startRadius: 0, endRadius: max(w, h) * 0.38)
        }
        .blendMode(.plusLighter)
    }

    /// The thin sheets of light that drift across the room in the reference.
    private func streaks(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ level: Double) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let drift: Double = 0.5 + 0.5 * sin(t * 0.045 + Double(i) * 2.1)
                LinearGradient(colors: [.clear, .white.opacity(0.10 + 0.05 * level), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.6, height: h * (0.045 + 0.018 * Double(i)))
                    .rotationEffect(.degrees(-26 + Double(i) * 9))
                    .blur(radius: 24)
                    .position(x: w * (0.14 + 0.72 * drift), y: h * (0.26 + 0.23 * Double(i)))
            }
        }
        .blendMode(.plusLighter)
    }

    private func vignette(_ w: CGFloat, _ h: CGFloat) -> some View {
        RadialGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.18), location: 0.70),
            .init(color: .black.opacity(0.62), location: 1)
        ], center: UnitPoint(x: 0.5, y: 0.45), startRadius: 0, endRadius: max(w, h) * 0.78)
    }
}

// MARK: - air

/// Slow dust, lit only where the bloom is.
struct BloomDust: View {
    let t: Double

    private struct Mote {
        let x: Double, y: Double, vx: Double, vy: Double, r: Double, phase: Double
    }

    private static let motes: [Mote] = (0..<44).map { _ in
        Mote(x: .random(in: 0...1), y: .random(in: 0...1),
             vx: .random(in: -0.007...0.007), vy: .random(in: -0.005...0.005),
             r: .random(in: 0.7...2.3), phase: .random(in: 0...6.28))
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
            .opacity(0.035)
            .blendMode(.overlay)
            .allowsHitTesting(false)
    }
}
