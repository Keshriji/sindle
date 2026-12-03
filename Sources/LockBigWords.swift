import SwiftUI
import AppKit

// Big Words, rebuilt from the reference video.
//
// What the video shows, and what each part below does about it:
//  - The album cover fills the screen, sharp and high contrast (HiResCover + BigWordsBackdrop).
//  - When the lyrics start, a flat grey frosted layer covers the cover, pulls back, then drifts across it in soft
//    patches that grow with the loud parts of the music and vanish in the quiet ones (BigWordsBackdrop, MistState).
//  - One huge white word at a time. The next two words wait small, up and to one side. Every word has its own
//    place on the screen, so the words wander instead of sitting in one spot (BigWordLayout).
//  - When a word's turn comes it flies from its small spot to its big one; when the next word starts, it smears
//    sideways with motion blur, tilts and fades. A few short speed streaks flash across the screen while words
//    move (BigWordStage, BigWordNode).
//  - A small picture rides beside words you can draw, such as an eye after "see" (BigWordIcon).

/// The cover colour pushed to a strong, bright tone so a huge word reads clearly on top of the same cover.
/// A grey cover has no colour to push, so it stays white.
func vividColour(_ c: Color) -> Color {
    let ns: NSColor = NSColor(c).usingColorSpace(.sRGB) ?? NSColor.white
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    if s < 0.12 { return Color.white }
    return Color(hue: Double(h), saturation: Double(max(s, 0.55)), brightness: 0.98)
}

/// A small picture that rides next to a word when the word is something you can draw ("lights", "down", "see"...).
enum BigWordIcon {
    private static let table: [String: String] = [
        "morning": "sunrise.fill", "sunrise": "sunrise.fill", "sun": "sun.max.fill", "sunshine": "sun.max.fill",
        "light": "lightbulb.fill", "lights": "lightbulb.fill", "night": "moon.fill", "moon": "moon.fill",
        "dream": "moon.stars.fill", "dreams": "moon.stars.fill", "star": "star.fill", "stars": "star.fill",
        "low": "arrow.down", "down": "arrow.down", "fall": "arrow.down", "falling": "arrow.down",
        "up": "arrow.up", "high": "arrow.up", "rise": "arrow.up", "rising": "arrow.up",
        "heart": "heart.fill", "love": "heart.fill", "kiss": "heart.fill", "fire": "flame.fill", "burn": "flame.fill",
        "rain": "cloud.rain.fill", "cloud": "cloud.fill", "clouds": "cloud.fill", "sky": "cloud.fill",
        "cry": "drop.fill", "tears": "drop.fill", "ocean": "water.waves", "sea": "water.waves", "water": "drop.fill",
        "music": "music.note", "song": "music.note", "sing": "music.note", "dance": "figure.dance",
        "time": "clock.fill", "world": "globe", "eyes": "eye.fill", "home": "house.fill", "fly": "airplane",
        "run": "figure.run", "cold": "snowflake", "snow": "snowflake", "money": "dollarsign.circle.fill",
        "phone": "phone.fill", "car": "car.fill", "gone": "arrow.right", "away": "arrow.right",
        "see": "eye.fill", "eye": "eye.fill", "look": "eye.fill", "watch": "eye.fill"
    ]

    static func symbol(for word: String) -> String? {
        let key: String = word.lowercased().filter { $0.isLetter }
        return table[key]
    }
}

// MARK: - the cover, in high quality

/// The album cover at up to 1400 px, so a full-screen cover stays sharp (the soft backdrops use a 24 px copy).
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

    /// Never scales up, only down.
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

// MARK: - the fog

/// Turns the music into "how much fog": none while it is quiet, full during the loudest stretches.
/// It averages the loudness over about a second, then compares that with the loudest it has recently heard, so it works
/// for a quiet track as well as a loud one. To make fog rarer, raise `quiet`; to make it thicker, lower it.
final class MistState {
    private var avg: Double = 0
    private var peak: Double = 0.3
    private let quiet: Double = 0.78
    private let span: Double = 0.2

    func step(energy: Double) -> Double {
        avg = avg * 0.965 + energy * 0.035
        peak = max(peak * 0.9995, avg, 0.2)
        let rel: Double = avg / peak
        return min(1.0, max(0.0, (rel - quiet) / span))
    }
}

/// The cover, sharp and full screen. Over it drifts a flat grey "frosted" copy of the same cover, shown only through
/// big soft patches that wander sideways. When the lyrics begin the patches cover everything (which also hides the
/// switch from the cover view) and then pull back; after that they grow with the music and shrink when it is quiet.
struct BigWordsBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel
    @StateObject private var hi = HiResCover()
    @StateObject private var soft = SoftCover()
    @State private var born = Date()
    @State private var mist = MistState()

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 24.0) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                let since: Double = tl.date.timeIntervalSince(born)
                let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let raw: Double = live ? max(audio.level, audio.bands[0]) : 0.55 + 0.45 * sin(t * 0.5)
                let music: Double = mist.step(energy: raw)
                let intro: Double = exp(-max(0.0, since - 0.6) / 1.4)
                let cover: Double = min(1.0, max(intro, music))
                let w: CGFloat = g.size.width
                let h: CGFloat = g.size.height
                ZStack {
                    Color.black
                    art(w, h)
                    Color.black.opacity(0.10)
                    frosted(w, h, intro)
                        .mask(patches(w, h, t, cover))
                    LinearGradient(colors: [.black.opacity(0.30), .clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: w * 0.3, endRadius: w * 0.85)
                    Specks(t: t).opacity(0.25)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .task(id: url) {
            await hi.load(url)
            await soft.load(url)
        }
    }

    /// The sharp cover.
    @ViewBuilder
    private func art(_ w: CGFloat, _ h: CGFloat) -> some View {
        if let img = hi.image {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: w, height: h)
                .clipped()
                .brightness(-0.06)
                .contrast(1.06)
        } else {
            tint.opacity(0.3)
        }
    }

    /// The frosted layer: the cover, melted, drained of colour and pulled towards a flat mid grey, so it reads as fog.
    /// At the very start it is bright, a flash of light, and settles to a dim grey.
    @ViewBuilder
    private func frosted(_ w: CGFloat, _ h: CGFloat, _ intro: Double) -> some View {
        ZStack {
            Color(white: 0.30)
            if let far = soft.far {
                Image(nsImage: far)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: w * 1.15, height: h * 1.15)
                    .saturation(0)
                    .contrast(0.7)
                    .brightness(0.12)
                    .opacity(0.8)
            }
            Color(white: 0.62).opacity(0.38)
            Color.white.opacity(0.32 * intro)
        }
        .frame(width: w, height: h)
    }

    /// Where the frosted layer shows: two big soft blobs drifting sideways at different speeds.
    /// `cover` (0 to 1) sets how large and how solid they are; at 0 nothing shows and the cover is sharp everywhere.
    @ViewBuilder
    private func patches(_ w: CGFloat, _ h: CGFloat, _ t: Double, _ cover: Double) -> some View {
        let reach: CGFloat = w * CGFloat(0.22 + 0.62 * cover)
        let solid: Double = min(1.0, cover * 1.6)
        let x1: CGFloat = CGFloat(0.5 + 0.38 * sin(t * 0.19))
        let y1: CGFloat = CGFloat(0.5 + 0.10 * cos(t * 0.13))
        let x2: CGFloat = CGFloat(0.5 + 0.38 * sin(t * 0.27 + 2.1))
        let y2: CGFloat = CGFloat(0.5 + 0.12 * cos(t * 0.17 + 1.0))
        ZStack {
            RadialGradient(colors: [Color.white.opacity(solid), Color.white.opacity(solid * 0.55), Color.clear],
                           center: UnitPoint(x: x1, y: y1), startRadius: 0, endRadius: reach)
            RadialGradient(colors: [Color.white.opacity(solid), Color.white.opacity(solid * 0.55), Color.clear],
                           center: UnitPoint(x: x2, y: y2), startRadius: 0, endRadius: reach)
        }
        .frame(width: w, height: h)
    }
}

// MARK: - where each word sits

/// The places of one word: the big spot (when it is being sung), the small spot (when it is next) and the one
/// beside that (when it is the one after next).
struct BigWordSpot {
    let big: CGPoint
    let small: CGPoint
    let small2: CGPoint
    let fs: CGFloat
    let tilt: Double
    let exitSign: CGFloat
}

enum BigWordLayout {
    /// A repeatable "random" number between 0 and 1 for word `k`: the same word always lands in the same place.
    static func unit(_ k: Int, _ salt: Int) -> Double {
        let v: Double = sin(Double(k) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - floor(v)
    }

    static func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        min(max(v, lo), max(lo, hi))
    }

    /// The font size of a word at its biggest: tall enough to dominate, never wider than the screen allows.
    static func fontSize(_ text: String, _ size: CGSize) -> CGFloat {
        let chars: CGFloat = CGFloat(max(text.count, 2))
        return min(size.height * 0.17, size.width * 0.6 / (chars * 0.6))
    }

    static func build(_ chunks: [AuraChunk], _ size: CGSize) -> [BigWordSpot] {
        var out: [BigWordSpot] = []
        var prevBig = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        for (k, c) in chunks.enumerated() {
            let fs: CGFloat = fontSize(c.text, size)
            let chars: CGFloat = CGFloat(max(c.text.count, 2))
            let half: CGFloat = chars * fs * 0.3
            let spreadX: CGFloat = CGFloat(unit(k, 1) - 0.5) * 0.26
            let spreadY: CGFloat = CGFloat(unit(k, 2) - 0.5) * 0.14
            let bx: CGFloat = clamp(size.width * (0.5 + spreadX), size.width * 0.06 + half, size.width * 0.94 - half)
            let by: CGFloat = size.height * (0.5 + spreadY)
            let big = CGPoint(x: bx, y: by)

            // The small spot is up and to one side of where the word before it sits.
            let side: CGFloat = unit(k, 3) < 0.5 ? -1 : 1
            let sHalf: CGFloat = chars * fs * 0.34 * 0.3
            let sdx: CGFloat = side * size.width * CGFloat(0.12 + 0.18 * unit(k, 4))
            let sdy: CGFloat = size.height * CGFloat(0.09 + 0.09 * unit(k, 5))
            let sx: CGFloat = clamp(prevBig.x + sdx, size.width * 0.06 + sHalf, size.width * 0.94 - sHalf)
            let sy: CGFloat = max(size.height * 0.26, prevBig.y - sdy)
            let small = CGPoint(x: sx, y: sy)

            // The one after next waits a little further out.
            let side2: CGFloat = unit(k, 8) < 0.5 ? -1 : 1
            let s2x: CGFloat = clamp(sx + side2 * size.width * CGFloat(0.05 + 0.05 * unit(k, 9)), size.width * 0.06 + sHalf, size.width * 0.94 - sHalf)
            let s2y: CGFloat = max(size.height * 0.22, sy - size.height * CGFloat(0.04 + 0.03 * unit(k, 10)))
            let small2 = CGPoint(x: s2x, y: s2y)

            let sign: CGFloat = unit(k, 6) < 0.8 ? 1 : -1
            let tilt: Double = (unit(k, 7) - 0.5) * 16.0
            out.append(BigWordSpot(big: big, small: small, small2: small2, fs: fs, tilt: tilt, exitSign: sign))
            prevBig = big
        }
        return out
    }
}

// MARK: - one word

/// One word with its picture. While it moves it is smeared: copies trail behind it along the way it is going,
/// each fainter than the one before, and the word itself is stretched and slightly blurred.
struct BigWordNode: View {
    let text: String
    let tone: Color
    let fs: CGFloat
    let scale: CGFloat
    let stretch: CGFloat
    let opacity: Double
    let smear: CGFloat
    let trail: CGPoint
    let angle: Double
    let icon: String?

    private var glyph: some View {
        HStack(spacing: fs * 0.14) {
            Text(text)
                .font(.system(size: fs, weight: .bold))
                .tracking(-fs * 0.03)
            if let icon {
                Image(systemName: icon).font(.system(size: fs * 0.5, weight: .bold))
            }
        }
        .foregroundStyle(tone)
        .fixedSize()
        .shadow(color: .black.opacity(0.35), radius: fs * 0.08, y: fs * 0.03)
    }

    var body: some View {
        let copies: Int = smear > 0.05 ? 6 : 0
        ZStack {
            ForEach(0..<copies, id: \.self) { i in
                let f: CGFloat = CGFloat(i + 1) / CGFloat(max(copies, 1))
                let fade: Double = opacity * 0.30 * (1.0 - Double(f) * 0.8) * Double(smear)
                glyph
                    .opacity(fade)
                    .offset(x: trail.x * smear * fs * 0.95 * f, y: trail.y * smear * fs * 0.95 * f)
            }
            glyph
                .opacity(opacity)
                .blur(radius: smear * fs * 0.045)
        }
        .scaleEffect(x: scale * stretch, y: scale)
        .rotationEffect(.degrees(angle))
    }
}

/// Where a word is while the cursor passes by.
private struct WordPose {
    var pos: CGPoint
    var scale: CGFloat
    var stretch: CGFloat
    var opacity: Double
    var smear: CGFloat
    var trail: CGPoint
    var angle: Double
    var pale: Bool
}

/// The spring that carries the "front of the list" from word to word. It overshoots a hair, which gives the
/// word its little settle, and its speed tells the screen how hard things are moving (for the speed streaks).
final class WordMotion {
    private var x: Double = 0
    private var v: Double = 0
    private var last: Date?

    var speed: Double { abs(v) }

    func snap(to target: Double) {
        x = target
        v = 0
    }

    func step(target: Double, now: Date) -> Double {
        var dt: Double = 1.0 / 30.0
        if let l = last { dt = min(max(now.timeIntervalSince(l), 0), 0.05) }
        last = now
        if abs(target - x) > 8 {
            snap(to: target)
            return x
        }
        let w: Double = 24.0
        let z: Double = 0.8
        v += (w * w * (target - x) - 2.0 * z * w * v) * dt
        x += v * dt
        return x
    }
}

struct BigWordStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @State private var chunks: [AuraChunk] = []
    @State private var spots: [BigWordSpot] = []
    @State private var motion = WordMotion()

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let pos: Double = lockLivePos(track, tl.date)
            let cur: Int = AuraTimeline.current(chunks, at: pos)
            let c: Double = motion.step(target: Double(cur), now: tl.date)
            let sp: Double = motion.speed
            ZStack(alignment: .topLeading) {
                if chunks.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.04, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: size.width, height: size.height)
                } else {
                    streaks(c, sp)
                    ForEach(Array(window(c).reversed()), id: \.self) { k in
                        node(k, c)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .onAppear {
            rebuild(lyrics.lines)
            motion.snap(to: Double(AuraTimeline.current(chunks, at: lockLivePos(track))))
        }
        .onChange(of: lyrics.lines) { _, new in rebuild(new) }
    }

    private func rebuild(_ lines: [LyricLine]) {
        let built: [AuraChunk] = AuraTimeline.build(lines, pairing: false)
        chunks = built
        spots = BigWordLayout.build(built, size)
    }

    /// The words near the front of the list: the rest cannot be seen.
    private func window(_ c: Double) -> [Int] {
        guard !chunks.isEmpty, spots.count == chunks.count else { return [] }
        let base: Int = Int(floor(c))
        let lo: Int = max(0, base - 1)
        let hi: Int = min(chunks.count - 1, base + 3)
        guard lo <= hi else { return [] }
        return Array(lo...hi)
    }

    @ViewBuilder
    private func node(_ k: Int, _ c: Double) -> some View {
        let p: WordPose? = pose(k, Double(k) - c)
        if let p {
            BigWordNode(text: chunks[k].text,
                        tone: p.pale ? Color.white : colourFor(chunks[k].id),
                        fs: spots[k].fs,
                        scale: p.scale, stretch: p.stretch, opacity: p.opacity,
                        smear: p.smear, trail: p.trail, angle: p.angle,
                        icon: BigWordIcon.symbol(for: chunks[k].text))
                .position(p.pos)
        }
    }

    private func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// The direction from `b` to `a`, as a vector of length one.
    private func away(_ a: CGPoint, from b: CGPoint) -> CGPoint {
        let dx: CGFloat = a.x - b.x
        let dy: CGFloat = a.y - b.y
        let len: CGFloat = max(sqrt(dx * dx + dy * dy), 0.001)
        return CGPoint(x: dx / len, y: dy / len)
    }

    /// `d` is how far the word is from the front: 0 is the word being sung, 1 the next, 2 the one after,
    /// and below 0 a word on its way out. Everything about the word is drawn from this one number.
    private func pose(_ k: Int, _ d: Double) -> WordPose? {
        guard k < spots.count else { return nil }
        if d >= 2.3 || d <= -1.0 { return nil }
        let sp: BigWordSpot = spots[k]
        let smallScale: CGFloat = 0.34
        let small2Scale: CGFloat = 0.27
        let motionAmount: CGFloat = CGFloat(min(1.0, abs(d - d.rounded()) * 3.0))
        var pos: CGPoint = sp.big
        var scale: CGFloat = 1
        var stretch: CGFloat = 1
        var opacity: Double = 1
        var angle: Double = 0
        var trail = CGPoint(x: -1, y: 0)
        if d < 0 {
            // leaving: slides off to the side, stretched, tilted and fading
            let a: CGFloat = CGFloat(-d)
            pos = CGPoint(x: sp.big.x + sp.exitSign * a * size.width * 0.22, y: sp.big.y + a * size.height * 0.05)
            scale = 1 + 0.12 * a
            stretch = 1 + 0.9 * a
            opacity = max(0.0, 1.0 - Double(a) * 1.25)
            angle = sp.tilt * Double(a)
            trail = CGPoint(x: -sp.exitSign, y: -0.2)
        } else if d <= 1 {
            // the word being sung, or flying in from its small spot
            let a: CGFloat = CGFloat(d)
            pos = lerp(sp.big, sp.small, a)
            scale = 1 + (smallScale - 1) * a
            opacity = 1.0 - 0.38 * Double(a)
            angle = sp.tilt * 0.4 * Double(a)
            trail = away(sp.small, from: sp.big)
        } else {
            // waiting: the next word, then the one after it
            let a: CGFloat = min(CGFloat(d - 1), 1)
            pos = lerp(sp.small, sp.small2, a)
            scale = smallScale + (small2Scale - smallScale) * a
            opacity = 0.62 - 0.26 * Double(a)
            if d > 2 { opacity *= max(0.0, (2.3 - d) / 0.3) }
            trail = away(sp.small2, from: sp.small)
        }
        return WordPose(pos: pos, scale: scale, stretch: stretch, opacity: opacity,
                        smear: motionAmount, trail: trail, angle: angle, pale: d >= 0.5)
    }

    /// Short white streaks that flash across the screen while the words are moving fast.
    private func streaks(_ c: Double, _ speed: Double) -> some View {
        Canvas { ctx, sz in
            let e: Double = min(1.0, speed * 0.28)
            if e < 0.05 { return }
            let base: Int = Int(c.rounded())
            for j in 0..<14 {
                let x0: CGFloat = CGFloat(BigWordLayout.unit(base, 20 + j)) * sz.width
                let y0: CGFloat = CGFloat(BigWordLayout.unit(base, 60 + j)) * sz.height
                let len: CGFloat = sz.width * CGFloat(0.04 + 0.10 * BigWordLayout.unit(base, 100 + j))
                var p = Path()
                p.move(to: CGPoint(x: x0, y: y0))
                p.addLine(to: CGPoint(x: x0 + len, y: y0 - len * 0.12))
                let alpha: Double = 0.55 * e * BigWordLayout.unit(base, 140 + j)
                let width: CGFloat = 1.2 + 1.2 * CGFloat(BigWordLayout.unit(base, 180 + j))
                ctx.stroke(p, with: .color(.white.opacity(alpha)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - the card stays out of the way

extension SettingsStore {
    /// True while the Big Words screen is up and the card (cover, title, buttons, bar) is hidden, as in the
    /// reference video. A setting brings the card back.
    var bigWordsClear: Bool {
        lyricStyle == 1 && lockStage == LockMode.lyrics.rawValue && !lockCardOnWords
    }
}
