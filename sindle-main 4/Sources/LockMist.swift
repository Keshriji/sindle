import SwiftUI
import AppKit
import MetalKit
import ImageIO

// Mist: lock-screen lyric style 5. A port of the reference test page (mist-test.html), which holds the same numbers
// and the same maths. It shares no code with Big Words, so Big Words stays as it was.
//
//  Background  (MistBackdrop, MistMetalView, MistRenderer, the shader below)
//    - the album cover, sharp and full screen, as a far plane that shifts, rolls and tilts with the camera
//    - a mist that is always there and drifts and breathes, a wipe of haze that opens the lyrics screen and returns
//      with loud build-ups in the music, and a liquid smear inside the fog
//  Words       (MistStage, MistTimeline, MistNode drawing)
//    - one huge word in front; the next two wait far away on any side; the old word passes under the camera
//    - a camera that glides to each new front word, pushes in a little and rolls
//    - real motion blur by sampling the word at many instants inside the shutter time

// MARK: - the numbers

enum MistSpec {
    static let loop: Double = 19.6                // the fog schedule below repeats on this clock
    static let bigFont: CGFloat = 0.17            // big word height, as a share of the screen height
    static let smallScale: CGFloat = 0.34         // the next word, relative to the big one
    static let small2Scale: CGFloat = 0.27        // the one after
    static let smallAlpha: Double = 0.72
    static let small2Alpha: Double = 0.50
    // A new word waits `enterDelay` after the old one starts to leave, then flies down to full size in `enterDur`,
    // along this measured curve: [share of the time, share of the way].
    static let enterDelay: Double = 0.13
    static let enterDur: Double = 0.35
    static let enterShutter: Double = 0.022       // motion blur: how long the "shutter" stays open
    static let enterCurve: [(Double, Double)] = [(0, 0), (0.06, 0.03), (0.14, 0.08), (0.23, 0.18), (0.34, 0.33), (0.45, 0.52),
                                                 (0.57, 0.72), (0.66, 0.85), (0.77, 0.94), (0.86, 0.98), (0.94, 1), (1, 1)]
    // The word in front is not still: it creeps closer, speeding up (the camera moves toward it).
    static let holdPush: Double = 0.13
    static let holdTime: Double = 1.0
    static let holdCap: Double = 1.2
    static let exitDur: Double = 0.10             // the old word keeps coming, gets huge and drops out of the bottom
    static let exitRot: Double = 6                // degrees
    static let exitShutter: Double = 0.13
    static let exitNear: CGFloat = 0.22           // how close the old word gets as it passes under the camera
    static let exitDrop: CGFloat = 0.35           // how far (share of the height) it drops while passing under
    static let exitSide: CGFloat = 0.15           // and how far to the side (share of its width)
    // Where words wait: ABOVE their final spot, in the top band of the screen.
    static let bigY: CGFloat = 0.06
    static let smallY: CGFloat = 0.24
    static let smallYv: CGFloat = 0.05
    static let small2Y: CGFloat = 0.17
    static let lateral: CGFloat = 0.40
    static let lateral2: CGFloat = 0.20
    // The camera.
    static let camFollow: CGFloat = 0.55          // the camera goes this share of the way to the front word
    static let camGlide: Double = 0.5             // seconds to glide to a new front word
    static let camRoll: CGFloat = 0.30            // radians of roll per screen width of camera offset
    static let push: Double = 0.035               // push-in when a word takes the front
    static let pushTime: Double = 0.45            // seconds for the push to ease back
    // The cover slides slowly down, only while the long fog is not there.
    static let driftPerSec: Double = 0.007
    static let driftStart: Double = 5.5
    static let driftEnd: Double = 12.5
    static let driftRelease: Double = 14.2
    static let driftPush: Double = 0.004
    static let mistBase: Double = 0.16            // the always-present drifting mist
    static let mistBreathe: Double = 0.08
    static let focusSmooth: Double = 0.35         // the fog glow glides to each new word in about this long
    static let tracking: CGFloat = -0.04          // letter spacing in em: the reference letters almost touch
    static let shadowAlpha: Double = 0.35
}

/// The fog runs by itself on a schedule measured in the reference (it does not follow the music): an opening haze
/// that clears by 5.2 s, then a long fog from 10.3 s that starts dark and turns bright, gone by 16.7 s. Repeats every 19.6 s.
enum MistSchedule {
    static func fog(_ t: Double) -> (fog: Double, veil: Double, bank: Double) {
        let tt: Double = ((t.truncatingRemainder(dividingBy: MistSpec.loop)) + MistSpec.loop).truncatingRemainder(dividingBy: MistSpec.loop)
        var a: Double = 0
        if tt >= 0.75 {
            if tt < 3.0 { a = mistSstep(0.75, 0.95, tt) } else if tt < 5.2 { a = exp(-(tt - 3.0) / 0.9) }
        }
        let b: Double = mistSstep(10.3, 11.8, tt) * (1 - mistSstep(16.3, 16.7, tt))
        let bright: Double = mistSstep(12.0, 13.5, tt)
        let veilB: Double = 0.24 + (0.55 - 0.24) * bright
        let bankA: Double = a > 0.05 ? mistSstep(0.8, 2.2, tt) : 0
        let bankB: Double = b > 0.05 ? 0.5 + 0.5 * bright : 0
        return (max(a * 0.92, b * 0.97), b > a * 0.9 ? veilB : 0.62, max(bankA, bankB))
    }

    static func drift(_ t: Double) -> Double {
        let tt: Double = ((t.truncatingRemainder(dividingBy: MistSpec.loop)) + MistSpec.loop).truncatingRemainder(dividingBy: MistSpec.loop)
        let d: Double = MistSpec.driftPerSec * min(max(tt - MistSpec.driftStart, 0), MistSpec.driftEnd - MistSpec.driftStart)
            + MistSpec.driftPush * mistSstep(9.5, 10.5, tt)
        return tt < MistSpec.driftStart ? 0 : d * (1 - mistSstep(MistSpec.driftEnd, MistSpec.driftRelease, tt))
    }
}

func mistSmooth(_ u: Double) -> Double {
    let x: Double = min(max(u, 0), 1)
    return x * x * (3 - 2 * x)
}

func mistSstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    mistSmooth((x - a) / (b - a))
}

// MARK: - small pictures beside some words

enum MistIcon {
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

// MARK: - the font

enum MistFont {
    /// Apple's system font. `weight` is on AppKit's scale: 0.56 is heavy, 0.62 is black; the reference sits between (0.59).
    static func ns(_ size: CGFloat, weight: Double) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: NSFont.Weight(rawValue: CGFloat(weight)))
    }

    static func width(_ text: String, size: CGFloat, weight: Double) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: ns(size, weight: weight), .kern: Double(MistSpec.tracking * size)]
        return (text as NSString).size(withAttributes: attrs).width
    }
}

// MARK: - the cover, in high quality

/// The album cover at up to 1400 px, so a full-screen cover stays sharp.
final class HiResCover: ObservableObject {
    @Published var image: NSImage?
    private var loaded: URL?

    func load(_ url: URL?) async {
        guard let url else { return }
        let already: Bool = await MainActor.run { self.loaded == url }
        if already { return }
        let better: URL = Self.upgraded(url)
        var data: Data? = nil
        if url.isFileURL {
            guard NowPlaying.isMusicCacheFile(url) else {
                print("Mist: ignored a cover link outside the app cache")
                return
            }
            data = try? Data(contentsOf: url)                      // Apple Music covers are saved to a local file
        } else {
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" else { return }
            if let got = try? await URLSession.shared.data(from: better) { data = got.0 }
            if data == nil, better != url, let got = try? await URLSession.shared.data(from: url) { data = got.0 }
        }
        guard let bytes = data, let img = NSImage(data: bytes) ?? Self.decode(bytes) else {
            print("Mist: the cover could not be loaded from \(url)")
            return
        }
        let out: NSImage = Self.limit(img, side: 1400)
        await MainActor.run {
            self.loaded = url
            self.image = out
        }
    }

    /// A second way to decode, for formats NSImage will not open.
    private static func decode(_ data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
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

// MARK: - playback position that never steps back

/// The player's position estimate can correct itself backwards by a fraction of a second. If the screen followed that,
/// the front word would flick back and forth. This only moves forward, and only follows a real seek (more than 1.5 s back).
final class MistPlayhead {
    private var last: Double?

    func reset() { last = nil }

    func filtered(_ p: Double) -> Double {
        if let l = last {
            if p >= l || l - p > 1.5 { last = p }
        } else {
            last = p
        }
        return last ?? p
    }
}

// MARK: - where each word sits

/// The places of one word, in screen pixels as seen from the resting camera: the big spot (in front), the small spot
/// (when it is the next word) and the one beside that (when it is the one after).
struct MistSpot {
    let big: CGPoint
    let small: CGPoint
    let small2: CGPoint
    let fs: CGFloat
    let width: CGFloat
    let icon: String?
    let exitSign: CGFloat       // most old words leave to the right, some to the left
}

enum MistLayout {
    /// A repeatable "random" number between 0 and 1 for word `k`: the same word always lands in the same place.
    static func unit(_ k: Int, _ salt: Int) -> Double {
        let v: Double = sin(Double(k) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - floor(v)
    }

    static func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        min(max(v, lo), max(lo, hi))
    }

    static func build(_ chunks: [AuraChunk], _ size: CGSize, weight: Double) -> [MistSpot] {
        var out: [MistSpot] = []
        let W: CGFloat = size.width
        let H: CGFloat = size.height
        for (k, c) in chunks.enumerated() {
            let chars: CGFloat = CGFloat(max(c.text.count, 2))
            // 0.17 of the height; a word fills 82 to 95 percent of the width
            let fs: CGFloat = min(H * MistSpec.bigFont, W * 0.92 / (chars * 0.6))
            let icon: String? = MistIcon.symbol(for: c.text)
            var width: CGFloat = MistFont.width(c.text, size: fs, weight: weight)
            if icon != nil { width += fs * 0.7 }
            let half: CGFloat = width / 2 + fs * 0.1

            let big = CGPoint(x: clamp(W * (0.5 + CGFloat(unit(k, 1) - 0.5) * 0.26), W * 0.05 + half, W * 0.95 - half),
                              y: H * (0.5 + CGFloat(unit(k, 2) - 0.5) * MistSpec.bigY))
            // The next word waits high up, roughly above where it will end up, small and dim: it drops toward you.
            let sHalf: CGFloat = width * MistSpec.smallScale / 2
            let small = CGPoint(x: clamp(big.x + CGFloat(unit(k, 3) - 0.5) * MistSpec.lateral * W, W * 0.06 + sHalf, W * 0.94 - sHalf),
                                y: H * (MistSpec.smallY + CGFloat(unit(k, 4) - 0.5) * MistSpec.smallYv))
            let s2h: CGFloat = width * MistSpec.small2Scale / 2
            let small2 = CGPoint(x: clamp(small.x + CGFloat(unit(k, 8) - 0.5) * MistSpec.lateral2 * W, W * 0.06 + s2h, W * 0.94 - s2h),
                                 y: H * (MistSpec.small2Y + CGFloat(unit(k, 9) - 0.5) * MistSpec.smallYv))
            out.append(MistSpot(big: big, small: small, small2: small2, fs: fs, width: width, icon: icon,
                                exitSign: unit(k, 6) < 0.7 ? 1 : -1))
        }
        return out
    }
}

// MARK: - the 3D scene

/// Where one word is, seen through the camera at one instant.
struct MistPose {
    var x: CGFloat
    var y: CGFloat
    var s: CGFloat          // size relative to the big word
    var a: Double           // opacity
    var r: Double           // rotation, degrees
    var moving: Bool        // true while it flies in or leaves: drawn with motion blur
    var pale: Bool          // waiting words are white; the word in front takes the lyric colour
}

/// The whole word scene as pure functions of the playback position `t`. The words and the background both ask it
/// for the camera, so they always agree.
final class MistTimeline {
    let chunks: [AuraChunk]
    let spots: [MistSpot]
    let times: [Double]
    let size: CGSize
    private var cx: CGFloat { size.width / 2 }
    private var cy: CGFloat { size.height / 2 }

    init(chunks: [AuraChunk], size: CGSize, weight: Double) {
        self.chunks = chunks
        self.size = size
        self.times = chunks.map { $0.start }
        self.spots = MistLayout.build(chunks, size, weight: weight)
    }

    private static var cache: (key: String, timeline: MistTimeline)?

    /// One shared timeline per lyrics / screen size / weight, so the background and the words do not both build it.
    static func make(lines: [LyricLine], size: CGSize, weight: Double) -> MistTimeline {
        let key: String = String(lines.count) + "|" + lines.map { String($0.t) + ":" + $0.s }.joined(separator: "|") + "|" + String(Int(size.width)) + "x" + String(Int(size.height)) + "|" + String(weight)
        if let c = cache, c.key == key { return c.timeline }
        let built = MistTimeline(chunks: AuraTimeline.build(lines, pairing: false), size: size, weight: weight)
        cache = (key, built)
        return built
    }

    /// The last word whose start time has passed, or -1 before the first.
    func curIndex(_ t: Double) -> Int {
        var lo: Int = 0
        var hi: Int = times.count - 1
        var ans: Int = -1
        while lo <= hi {
            let mid: Int = (lo + hi) / 2
            if times[mid] <= t {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    private func target(_ k: Int) -> CGPoint {
        guard !spots.isEmpty else { return .zero }
        let sp: MistSpot = spots[max(0, min(k, spots.count - 1))]
        return CGPoint(x: (sp.big.x - cx) * MistSpec.camFollow, y: (sp.big.y - cy) * MistSpec.camFollow)
    }

    /// The camera glides toward each new front word (replayed from the last few words, so it is a pure function of `t`).
    func camAt(_ t: Double, _ strength: CGFloat) -> CGPoint {
        let c: Int = curIndex(t)
        if c < 0 || spots.isEmpty { return .zero }
        let k0: Int = max(0, c - 4)
        var cam: CGPoint = target(k0)
        if k0 + 1 <= c {
            for k in (k0 + 1)...c {
                let tt: Double = k == c ? t : times[k + 1]
                let u: CGFloat = CGFloat(mistSmooth((tt - times[k] - MistSpec.enterDelay) / MistSpec.camGlide))
                let tg: CGPoint = target(k)
                cam = CGPoint(x: cam.x + (tg.x - cam.x) * u, y: cam.y + (tg.y - cam.y) * u)
            }
        }
        return CGPoint(x: cam.x * strength, y: cam.y * strength)
    }

    /// A small push-in each time a word starts to fly in, easing back after.
    func pushAt(_ t: Double, _ strength: CGFloat) -> Double {
        let c: Int = curIndex(t)
        if c < 0 { return 0 }
        let a: Double = max(t - times[c] - MistSpec.enterDelay, 0)
        return Double(strength) * MistSpec.push * exp(-a / MistSpec.pushTime) * min(1.0, a / 0.06)
    }

    /// The measured fly-in curve: share of the time -> share of the way.
    private func curve(_ u: Double) -> Double {
        if u <= 0 { return 0 }
        if u >= 1 { return 1 }
        let c = MistSpec.enterCurve
        for i in 1..<c.count where u <= c[i].0 {
            let a = c[i - 1], b = c[i]
            return a.1 + (b.1 - a.1) * (u - a.0) / (b.0 - a.0)
        }
        return 1
    }

    /// The word in front is not still: it grows about 13 percent over its first second, speeding up.
    private func holdScale(_ tau: Double) -> CGFloat {
        let x: Double = min(max(tau, 0), MistSpec.holdCap) / MistSpec.holdTime
        return CGFloat(1 + MistSpec.holdPush * x * x)
    }

    private func landed(_ k: Int) -> Double { times[k] + MistSpec.enterDelay + MistSpec.enterDur }

    /// Where the "front of the list" is: it moves one word along at each word's start (after the old word has begun to
    /// leave), along the measured curve. A word k is then r = k - p words away: 0 in front, 1 the next, 2 the one after.
    private func front(_ t: Double) -> (c: Int, p: Double) {
        let c: Int = curIndex(t)
        if c < 0 { return (c, -1) }
        return (c, Double(c - 1) + curve((t - times[c] - MistSpec.enterDelay) / MistSpec.enterDur))
    }

    /// A point on screen as seen through the moving camera: nearer things (bigger s) follow the camera more, then a
    /// push-in and a small roll.
    private func place(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ t: Double, _ strength: CGFloat) -> (x: CGFloat, y: CGFloat, rollDeg: Double, g: CGFloat) {
        let cam: CGPoint = camAt(t, strength)
        let g: CGFloat = 1 + CGFloat(pushAt(t, strength))
        let roll: CGFloat = -cam.x / max(size.width, 1) * MistSpec.camRoll
        let dx: CGFloat = (x - cx - cam.x * s) * g
        let dy: CGFloat = (y - cy - cam.y * s) * g
        let cr: CGFloat = cos(roll)
        let sr: CGFloat = sin(roll)
        return (cx + dx * cr - dy * sr, cy + dx * sr + dy * cr, Double(roll) * 180 / Double.pi, g)
    }

    func pose(_ k: Int, _ t: Double, _ strength: CGFloat) -> MistPose? {
        guard k >= 0, k < spots.count else { return nil }
        let sp: MistSpot = spots[k]
        let f = front(t)
        let c: Int = f.c
        var x: CGFloat
        var y: CGFloat
        var s: CGFloat
        var a: Double = 1
        var rot: Double = 0
        var moving: Bool = false
        var pale: Bool = false
        if c >= 1 && k == c - 1 {
            // The old word keeps coming toward the camera, gets huge and passes UNDER it.
            let u: Double = (t - times[c]) / MistSpec.exitDur
            if u >= 1 { return nil }
            let e: CGFloat = CGFloat(u * u)
            let s0: CGFloat = holdScale(times[c] - landed(k))
            let Z: CGFloat = 1 - (1 - MistSpec.exitNear) * e
            let wx: CGFloat = (sp.big.x - cx) + MistSpec.exitSide * sp.exitSign * sp.width * e
            let wy: CGFloat = (sp.big.y - cy) + MistSpec.exitDrop * size.height * e
            x = cx + wx * s0 / Z
            y = cy + wy * s0 / Z
            s = s0 / Z
            a = 1 - mistSstep(0.75, 1, u)
            rot = MistSpec.exitRot * u * Double(sp.exitSign)
            moving = true
        } else if k <= c - 2 {
            return nil
        } else {
            let rank: Double = Double(k) - f.p
            if rank > 2.3 { return nil }
            if rank >= 1 {
                // Waiting high up and small: the next word, then the one after.
                let q: CGFloat = CGFloat(min(rank - 1, 1))
                x = sp.small.x + (sp.small2.x - sp.small.x) * q
                y = sp.small.y + (sp.small2.y - sp.small.y) * q
                s = MistSpec.smallScale + (MistSpec.small2Scale - MistSpec.smallScale) * q
                a = MistSpec.smallAlpha + (MistSpec.small2Alpha - MistSpec.smallAlpha) * Double(q)
                if rank > 2 { a *= max(0.0, (2.3 - rank) / 0.3) }
                pale = true
            } else {
                // Flies down toward you from where it waited, growing to full size.
                let p: CGFloat = CGFloat(1 - max(rank, 0))
                x = sp.small.x + (sp.big.x - sp.small.x) * p
                y = sp.small.y + (sp.big.y - sp.small.y) * p
                s = MistSpec.smallScale + (1 - MistSpec.smallScale) * p
                a = MistSpec.smallAlpha + (1 - MistSpec.smallAlpha) * min(1.0, Double(p) * 1.6)
                if p >= 1 { s *= holdScale(t - landed(k)) }     // and then keeps creeping closer, until it is the old word
                moving = p > 0.001 && p < 1
                pale = rank >= 0.5
            }
        }
        let pr = place(x, y, s, t, strength)
        return MistPose(x: pr.x, y: pr.y, s: s * pr.g, a: a, r: rot + pr.rollDeg, moving: moving, pale: pale)
    }

    /// Where the fog glow sits (0...1, y up): around the front word, gliding to the next one.
    func focusAt(_ t: Double) -> CGPoint {
        guard !spots.isEmpty else { return CGPoint(x: 0.5, y: 0.5) }
        let c: Int = max(curIndex(t), 0)
        let a: MistSpot = spots[max(c - 1, 0)]
        let b: MistSpot = spots[min(c, spots.count - 1)]
        let u: CGFloat = CGFloat(mistSstep(0, MistSpec.focusSmooth, t - times[min(c, times.count - 1)]))
        let x: CGFloat = (a.big.x + (b.big.x - a.big.x) * u) / max(size.width, 1)
        let y: CGFloat = (a.big.y + (b.big.y - a.big.y) * u) / max(size.height, 1)
        return CGPoint(x: x, y: 1 - y)
    }
}

// MARK: - the words

final class MistStageModel {
    var timeline: MistTimeline?
    let head = MistPlayhead()

    func configure(lines: [LyricLine], size: CGSize, weight: Double) {
        head.reset()
        timeline = MistTimeline.make(lines: lines, size: size, weight: weight)
    }

    func draw(_ ctx: inout GraphicsContext, pos: Double, strength: CGFloat, weight: Double, colourFor: (Int) -> Color) {
        guard let tl = timeline, !tl.chunks.isEmpty else { return }
        let c: Int = tl.curIndex(pos)
        let lo: Int = max(0, c - 1)
        let hi: Int = min(tl.chunks.count - 1, c + 3)
        if lo > hi { return }
        // Farthest first, so the word in front is drawn last, on top.
        for k in stride(from: hi, through: lo, by: -1) {
            drawWord(&ctx, tl, k, pos, strength, weight, colourFor)
        }
    }

    private func drawWord(_ ctx: inout GraphicsContext, _ tl: MistTimeline, _ k: Int, _ pos: Double, _ strength: CGFloat,
                          _ weight: Double, _ colourFor: (Int) -> Color) {
        guard let p0 = tl.pose(k, pos, strength) else { return }
        let sp: MistSpot = tl.spots[k]
        let chunk: AuraChunk = tl.chunks[k]
        let fs: CGFloat = sp.fs
        let font: Font = Font(MistFont.ns(fs, weight: weight) as CTFont)
        var text: Text = Text(chunk.text).font(font).tracking(MistSpec.tracking * fs)
        if let icon = sp.icon {
            text = text + Text("  ").font(font) + Text(Image(systemName: icon)).font(.system(size: fs * 0.5, weight: .bold))
        }
        let tone: Color = p0.pale ? Color.white : colourFor(chunk.id)
        let resolved: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(tone))

        if !p0.moving {
            var layer: GraphicsContext = ctx
            layer.opacity = p0.a
            layer.addFilter(.shadow(color: Color.black.opacity(MistSpec.shadowAlpha), radius: fs * 0.08 * p0.s, x: 0, y: fs * 0.03 * p0.s))
            layer.translateBy(x: p0.x, y: p0.y)
            layer.rotate(by: .degrees(p0.r))
            layer.scaleBy(x: p0.s, y: p0.s)
            layer.draw(resolved, at: .zero, anchor: .center)
            return
        }

        // Moving: the word is drawn at many instants inside the shutter time and the copies add up, so it smears
        // along its own path. One sample is the word itself; they are not separate "ghost" copies.
        let samples: Int = 18
        let exiting: Bool = tl.curIndex(pos) >= 1 && k == tl.curIndex(pos) - 1
        let shutter: Double = exiting ? MistSpec.exitShutter : MistSpec.enterShutter
        for i in 0..<samples {
            let ts: Double = pos - shutter * Double(i) / Double(samples - 1)
            guard let q = tl.pose(k, ts, strength) else { continue }
            var layer: GraphicsContext = ctx
            layer.blendMode = .plusLighter
            layer.opacity = q.a / Double(samples)
            layer.translateBy(x: q.x, y: q.y)
            layer.rotate(by: .degrees(q.r))
            layer.scaleBy(x: q.s, y: q.s)
            layer.draw(resolved, at: .zero, anchor: .center)
        }
    }
}

struct MistStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @ObservedObject private var settings = SettingsStore.shared
    @State private var model = MistStageModel()

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let pos: Double = model.head.filtered(lockLivePos(track, tl.date))
            let strength: CGFloat = CGFloat(settings.mistCamera)
            let weight: Double = settings.mistWeight
            ZStack {
                Canvas { ctx, _ in
                    model.draw(&ctx, pos: pos, strength: strength, weight: weight, colourFor: colourFor)
                }
                if (model.timeline?.chunks.isEmpty ?? true) {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.04, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onAppear { model.configure(lines: lyrics.lines, size: size, weight: settings.mistWeight) }
        .onChange(of: lyrics.lines) { _, new in model.configure(lines: new, size: size, weight: settings.mistWeight) }
        .onChange(of: settings.mistWeight) { _, w in model.configure(lines: lyrics.lines, size: size, weight: w) }
        .onChange(of: size.width) { _, _ in model.configure(lines: lyrics.lines, size: size, weight: settings.mistWeight) }
        .onChange(of: size.height) { _, _ in model.configure(lines: lyrics.lines, size: size, weight: settings.mistWeight) }
    }
}

// MARK: - the fog

/// Everything the background needs each frame, worked out from the music and the word timeline.
final class MistBackdropModel {
    let born = Date()
    private let head = MistPlayhead()
    private var timeline: MistTimeline?
    private var track: Track?
    private var audio: AudioLevel?
    private var amount: Double = 0.5
    private var camera: CGFloat = 1

    func feed(size: CGSize, lines: [LyricLine], track: Track?, audio: AudioLevel, amount: Double, camera: Double, weight: Double) {
        self.track = track
        self.audio = audio
        self.amount = amount
        self.camera = CGFloat(camera)
        if size.width > 1 && size.height > 1 {
            timeline = MistTimeline.make(lines: lines, size: size, weight: weight)
        }
    }

    /// 16 floats in the order the shader's MistU struct expects.
    /// The fog does NOT follow the music: it runs on `MistSchedule`, counted from when the screen opened.
    func uniforms(res: CGSize, aspect: Float) -> [Float] {
        let now = Date()
        let since: Double = now.timeIntervalSince(born)
        let t: Double = since.truncatingRemainder(dividingBy: 3600)
        let pos: Double = head.filtered(lockLivePos(track, now))

        let f = MistSchedule.fog(since)
        let fogScale: Double = min(1.5, amount * 2)                  // the "Fog" slider: 0.5 is the reference amount
        let fogVal: Double = min(1.0, f.fog * fogScale)
        let breath: Double = sin(t * 2 * Double.pi * 0.22) * 0.5
        let mistAmount: Double = min(1.0, (MistSpec.mistBase + MistSpec.mistBreathe * sin(t * 2 * Double.pi * 0.2)) * min(1.5, fogScale))
        let drift: Double = MistSchedule.drift(since)

        var focus = CGPoint(x: 0.5, y: 0.5)
        var cam = CGPoint.zero
        var push: Double = 0
        var roll: Double = 0
        if let tl = timeline {
            focus = tl.focusAt(pos)
            cam = tl.camAt(pos, camera)
            push = tl.pushAt(pos, camera)
            roll = Double(-cam.x / max(tl.size.width, 1) * MistSpec.camRoll)
            cam = CGPoint(x: cam.x / max(tl.size.width, 1), y: cam.y / max(tl.size.height, 1))
        }
        return [Float(res.width), Float(res.height), aspect, Float(t), Float(fogVal), Float(f.veil), Float(f.bank), Float(breath),
                Float(drift), Float(roll), Float(mistAmount), Float(push), Float(focus.x), Float(focus.y), Float(cam.x), Float(cam.y)]
    }
}

struct MistBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel
    let amount: Double
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    @ObservedObject private var settings = SettingsStore.shared
    @StateObject private var hi = HiResCover()
    @State private var model = MistBackdropModel()

    var body: some View {
        GeometryReader { g in
            let _ = model.feed(size: g.size, lines: lyrics.lines, track: track, audio: audio, amount: amount,
                               camera: settings.mistCamera, weight: settings.mistWeight)
            ZStack {
                Color.black
                MistMetalView(image: hi.image, model: model)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .task(id: url) { await hi.load(url) }
    }
}

// MARK: - Metal: the shader and the view that runs it

/// The cover and the fog, as one fragment shader. A port of the GLSL in the test page.
private let mistShaderSource: String = """
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

struct MistU {
    float2 res; float asp; float time; float fog; float veil; float bank; float breath;
    float drift; float roll; float mist; float push; float2 focus; float2 cam;
};

vertex VOut mist_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

float mhash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float mnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = mix(mhash(i), mhash(i + float2(1.0, 0.0)), f.x);
    float b = mix(mhash(i + float2(0.0, 1.0)), mhash(i + float2(1.0, 1.0)), f.x);
    return mix(a, b, f.y);
}

float mfbm(float2 p) {
    float a = 0.5;
    float s = 0.0;
    for (int i = 0; i < 5; i++) {
        s += a * mnoise(p);
        p = p * 2.03 + float2(17.1, 9.3);
        a *= 0.5;
    }
    return s;
}

float2 mcover(float2 uv, float asp, float2 res) {
    float sa = res.x / res.y;
    float2 s = (asp > sa) ? float2(sa / asp, 1.0) : float2(1.0, asp / sa);
    return (uv - 0.5) * s + 0.5;
}

fragment float4 mist_fragment(VOut in [[stage_in]], constant MistU& u [[buffer(0)]],
                              texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 uv = in.uv;
    // The cover is a far plane: it rolls and shifts a little against the camera (parallax) and slides slowly down.
    float2 pp = uv - 0.5;
    float cr = cos(u.roll);
    float sr = sin(u.roll);
    pp = float2(cr * pp.x - sr * pp.y, sr * pp.x + cr * pp.y);
    pp = pp / (1.0 + dot(pp, float2(u.cam.x, -u.cam.y)) * 1.6);
    float2 cuv = mcover(float2(pp.x + 0.5, 1.0 - (pp.y + 0.5)), u.asp, u.res);
    cuv = (cuv - 0.5) / (1.10 + u.push) + 0.5;
    cuv += float2(-u.cam.x, u.cam.y) * 1.1;
    cuv.y -= u.drift;

    // Slow, domain-warped noise: drifting mist and the liquid smear.
    float t = u.time * 0.06;
    float2 q = uv * float2(1.7, 1.1) * 1.3;
    float2 w = float2(mfbm(q + float2(0.0, t)), mfbm(q + float2(5.2, 1.3) - t));
    float n = mfbm(q + 2.0 * w + float2(t * 0.7, -t * 0.4));

    // The wipe: a water-like edge, warped by the noise, sweeps from the top right to the bottom left as the fog rises.
    float ss = 0.5 * uv.x + 0.5 * uv.y;
    float wipe = smoothstep(0.0, 0.32, u.fog * 1.5 + u.breath * 0.05 - (1.0 - ss) + (n - 0.5) * 0.7);

    // Where the haze is brightest: a bloom, a bank low in the centre, and a glow around the current word.
    float centre = 1.0 - smoothstep(0.0, 0.75, length((uv - float2(0.5, 0.42)) * float2(1.0, 0.85)));
    float bank = smoothstep(0.0, 0.9, 1.0 - uv.y) * (1.0 - smoothstep(0.0, 0.8, abs(uv.x - 0.5)));
    float focus = 1.0 - smoothstep(0.0, 0.55, length((uv - u.focus) * float2(1.0, 1.5)));
    float lobe = mix(centre, bank, u.bank) * 0.5 + focus * 0.6;
    float thick = clamp(wipe * (0.72 + 0.28 * lobe) * min(1.0, u.fog * 3.0), 0.0, 1.0);

    // The mist that is always there: clouds that drift and breathe.
    float cloud = smoothstep(0.40, 0.82, n + 0.06 * sin(u.time * 0.9));
    thick = max(thick, cloud * u.mist);
    float2 warp = (w - 0.5) * 0.07 * thick;

    float mipBias = 2.0 + 1.2 * (0.5 + 0.5 * sin(u.time * 1.3)) + u.breath;
    float3 sharp = tex.sample(smp, cuv).rgb;
    float3 soft = tex.sample(smp, cuv + warp, bias(mipBias)).rgb;
    float l = dot(soft, float3(0.299, 0.587, 0.114));
    soft = mix(float3(l), soft, 0.85);
    float3 veil = float3(u.veil) + 0.20 * lobe * u.fog;
    float3 fogCol = mix(soft * 1.15 + 0.06, veil, 0.40);
    float3 col = mix(sharp, fogCol, thick);
    col += 0.10 * lobe * max(u.fog, cloud * u.mist);
    float v = smoothstep(1.05, 0.35, length((uv - 0.5) * float2(1.0, 0.9)));
    col *= mix(0.55, 1.0, v);
    col += (mhash(uv * u.res + u.time) - 0.5) * 0.022;
    return float4(col, 1.0);
}
"""

/// Draws the shader full screen, about 30 times a second. If Metal or the shader is not available, it draws black.
final class MistRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var placeholder: MTLTexture?
    private var aspect: Float = 1
    private var currentImage: NSImage?
    private let model: MistBackdropModel

    var metalDevice: MTLDevice? { device }

    init(model: MistBackdropModel) {
        self.model = model
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.queue = dev?.makeCommandQueue()
        super.init()
        guard let dev else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: mistShaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "mist_vertex")
            desc.fragmentFunction = lib.makeFunction(name: "mist_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            print("Mist: the shader did not compile: \(error)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sampler = dev.makeSamplerState(descriptor: sd)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        if let t = dev.makeTexture(descriptor: td) {
            let px: [UInt8] = [24, 24, 24, 255]
            t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: px, bytesPerRow: 4)
            placeholder = t
        }
    }

    /// Hands the renderer a new cover. It becomes a texture with a mip chain, which the shader uses for the soft copy.
    /// MTKTextureLoader is tried first; if it refuses (it fails silently on some images), the pixels are uploaded by hand.
    func setImage(_ img: NSImage?) {
        guard let device else { return }
        if img == nil {
            currentImage = nil
            texture = placeholder
            return
        }
        guard let img else { return }
        if let cur = currentImage, cur === img { return }
        currentImage = img
        // NSImage.cgImage can return a CGImage that Metal's texture loader cannot decode
        // ("Image decoding failed"), e.g. for covers produced via lockFocus. Draw the image
        // into a plain 8-bit RGBA bitmap context so the texture always loads.
        let baseCG = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let scale: CGFloat = baseCG.map { CGFloat($0.width) / max(img.size.width, 1) } ?? 1.0
        let w: Int = Int((img.size.width * scale).rounded())
        let h: Int = Int((img.size.height * scale).rounded())
        guard w > 0, h > 0 else {
            print("Mist: the cover has no bitmap")
            return
        }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        img.draw(in: NSRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)),
                 from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = ctx.makeImage() else {
            print("Mist: the cover has no bitmap")
            return
        }
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .generateMipmaps: true,
            .SRGB: false,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
        ]
        do {
            let tex = try loader.newTexture(cgImage: cg, options: options)
            texture = tex
            aspect = Float(tex.width) / Float(max(tex.height, 1))
            return
        } catch {
            print("Mist: texture loader failed (\(error)); uploading by hand")
        }
        if let tex = manualTexture(cg, device) {
            texture = tex
            aspect = Float(tex.width) / Float(max(tex.height, 1))
        }
    }

    private func manualTexture(_ cg: CGImage, _ device: MTLDevice) -> MTLTexture? {
        let w: Int = cg.width
        let h: Int = cg.height
        guard w > 0, h > 0, let queue else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let info: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let drew: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true)
        td.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: td) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        return tex
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let u: [Float] = model.uniforms(res: view.drawableSize, aspect: aspect)
        enc.setRenderPipelineState(pipeline)
        u.withUnsafeBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 0) }
        }
        enc.setFragmentTexture(texture ?? placeholder, index: 0)
        if let sampler { enc.setFragmentSamplerState(sampler, index: 0) }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}

struct MistMetalView: NSViewRepresentable {
    let image: NSImage?
    let model: MistBackdropModel

    func makeCoordinator() -> MistRenderer {
        MistRenderer(model: model)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 30
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = context.coordinator
        context.coordinator.setImage(image)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.setImage(image)
    }
}

// MARK: - the card stays out of the way

extension SettingsStore {
    /// Always false now: the music card (title, bar, buttons) shows on every lyric style. It used to be hidden over
    /// Mist, Lens and Web unless a per-effect switch brought it back; those switches are gone from Settings, which left
    /// the card hidden for good. Kept as a property because the card, record and click regions all read it.
    var mistClear: Bool { false }
}
