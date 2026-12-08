import SwiftUI
import AppKit

/// The backdrop the word styles (Chrome, Flythrough, Tunnel, Spiral, Globe, Waveform, Collage) sit on, built the
/// way Needle builds its LyricsBackdrop: the album cover blown up soft, drifting in slow motion, with the positions
/// it has just passed through smeared behind it, and slow ripples widening out across the picture.
///  - the drift is a slow Lissajous, a few percent of the screen, so the picture is always moving a little;
///  - the smear is the drift's own trail: older copies of the cover laid along the direction of travel, fading back;
///  - the ripples start on the beat (or every few seconds when no sound is arriving) and take ten seconds to spread,
///    each one lifting its ring of the picture a little, like a pool seen from above.
struct WordBackdrop: View {
    let url: URL?
    let audio: AudioLevel
    let tint: Color
    @ObservedObject private var s = SettingsStore.shared
    @StateObject private var soft = SoftCover()
    @State private var ripples = SlowRipples()

    var body: some View {
        GeometryReader { g in
            LockTimeline(every: 1.0 / 30.0) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                let live: Bool = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let level: Double = live ? max(audio.level, audio.bands[0]) : 0.30 + 0.28 * max(0.0, sin(t * 0.8))
                let w: CGFloat = g.size.width
                let h: CGFloat = g.size.height

                let _ = ripples.step(now: t, level: level, live: live)

                ZStack {
                    Color.black
                    if let img = soft.near ?? soft.far {
                        smear(img, w: w, h: h, t: t, level: level)
                        rippleLens(img, w: w, h: h, t: t)
                    }
                    RadialGradient(colors: [tint.opacity(0.22 + 0.18 * level), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.08),
                                   startRadius: 0, endRadius: w * 0.55)
                        .blendMode(.plusLighter)
                        .opacity(0.8)
                    RadialGradient(colors: [.clear, .black.opacity(0.70)],
                                   center: .center, startRadius: w * 0.26, endRadius: w * 0.78)
                    Color.black.opacity(0.10 + 0.18 * s.lockDim)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .task(id: url) { await soft.load(url) }
    }

    /// The cover and its trail: six copies laid back along the direction of travel, the newest sharpest.
    private func smear(_ img: NSImage, w: CGFloat, h: CGFloat, t: Double, level: Double) -> some View {
        let motion: Double = s.backdropMotion
        let blur: CGFloat = 6 + 64 * CGFloat(s.backdropBlur)
        // where the picture sits now, and which way it is heading
        let dx: CGFloat = CGFloat(sin(t * 0.045)) * w * 0.030
        let dy: CGFloat = CGFloat(cos(t * 0.033)) * h * 0.022
        let vx: CGFloat = CGFloat(cos(t * 0.045)) * w * 0.030 * 0.045
        let vy: CGFloat = CGFloat(-sin(t * 0.033)) * h * 0.022 * 0.033
        let speed: CGFloat = max(sqrt(vx * vx + vy * vy), 0.0001)
        let dir = CGVector(dx: vx / speed, dy: vy / speed)
        let step: CGFloat = CGFloat(0.010 * Double(w) * motion)

        return ZStack {
            ForEach(Array((0..<6).reversed()), id: \.self) { k in
                let back: CGFloat = CGFloat(k)
                Image(nsImage: img).resizable().interpolation(.high).scaledToFill()
                    .frame(width: w * 1.22, height: h * 1.22)
                    .blur(radius: k == 0 ? blur * 0.22 : blur)
                    .saturation(1.25)
                    .brightness(-0.16 + 0.14 * level)
                    .scaleEffect(1.0 + CGFloat(level) * 0.02 * CGFloat(k == 0 ? 1 : 0))
                    .offset(x: dx - dir.dx * step * back, y: dy - dir.dy * step * back)
                    .opacity(k == 0 ? 1.0 : max(0.10, 0.42 - 0.055 * Double(k)) * (0.35 + 0.65 * motion))
            }
        }
    }

    /// The ripples: a ring of the picture, lifted and slightly bigger, with a thin bright rim. Drawn flattened, as a
    /// pool is seen from the lock screen, and slow enough that a ring takes ten seconds to cross the screen.
    private func rippleLens(_ img: NSImage, w: CGFloat, h: CGFloat, t: Double) -> some View {
        let strength: Double = s.backdropRipple
        return Canvas { ctx, size in
            guard strength > 0.02 else { return }
            let art = ctx.resolve(Image(nsImage: img))
            let rect = CGRect(x: -size.width * 0.11, y: -size.height * 0.11,
                              width: size.width * 1.22, height: size.height * 1.22)
            for r in ripples.rings {
                let age: Double = t - r.born
                let p: Double = min(max(age / 10.0, 0), 1)
                let a: Double = pow(1.0 - p, 1.6) * strength
                if a < 0.01 { continue }
                let cx: CGFloat = CGFloat(r.x) * size.width
                let cy: CGFloat = CGFloat(r.y) * size.height
                let rad: CGFloat = CGFloat(p) * size.width * 0.45 + size.width * 0.01
                let oval = CGRect(x: cx - rad, y: cy - rad * 0.58, width: rad * 2, height: rad * 1.16)
                let thick: CGFloat = size.width * 0.022 * CGFloat(1.0 - 0.45 * p)
                let band = Path(ellipseIn: oval).strokedPath(StrokeStyle(lineWidth: thick))
                let zoom: CGFloat = 1.0 + 0.030 * CGFloat(a)

                var lens = ctx
                lens.clip(to: band)
                lens.opacity = a
                lens.translateBy(x: cx, y: cy)
                lens.scaleBy(x: zoom, y: zoom)
                lens.translateBy(x: -cx, y: -cy)
                lens.addFilter(.blur(radius: 2 + 6 * CGFloat(p)))
                lens.draw(art, in: rect)

                var shine = ctx
                shine.blendMode = .plusLighter
                shine.stroke(Path(ellipseIn: oval), with: .color(.white.opacity(0.08 * a)), lineWidth: 1.2)
            }
        }
        .blendMode(.plusLighter)
        .opacity(0.9)
    }
}

/// Where the slow ripples start. Unlike the water style's, these take ten seconds to spread and start gently, so the
/// backdrop breathes rather than beats.
final class SlowRipples {
    struct Ring { let born: Double; let x: Double; let y: Double }

    private(set) var rings: [Ring] = []
    private var last: Double = -.greatestFiniteMagnitude

    private func unit(_ v: Double) -> Double {
        let s: Double = sin(v) * 43758.5453
        return s - floor(s)
    }

    func step(now: Double, level: Double, live: Bool) {
        rings.removeAll { now - $0.born > 10.5 }
        let wait: Double = live ? 2.2 : 4.0
        guard now - last > wait else { return }
        guard !live || level > 0.45 else { return }
        last = now
        let x: Double = 0.20 + 0.60 * unit(now * 12.9898)
        let y: Double = 0.24 + 0.52 * unit(now * 78.233)
        rings.append(Ring(born: now, x: x, y: y))
        if rings.count > 4 { rings.removeFirst() }
    }
}
