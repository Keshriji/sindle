import SwiftUI
import AppKit

// Fly Through 2: the SwiftUI parts. The words, the background and the particles are drawn by Metal
// (FlyThrough2Metal.swift); this file lays them out and adds the thin frame and the clock.

// MARK: - is the Mac locked?

enum Fly2Lock {
    /// True while the Mac is locked. On the real lock screen macOS draws its own date and clock, in the same place
    /// as the reference, so Fly Through 2 draws its clock only when it is not locked (the Settings preview, the desktop).
    static var isLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}

// MARK: - the stage

struct KineticLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @ObservedObject private var s = SettingsStore.shared
    @State private var feed = Fly2Feed()

    var body: some View {
        let _ = sync()
        ZStack {
            Fly2MetalView(feed: feed)
            if s.flyFrame { LyricsDisplayFrame(size: size) }
            if s.flyClock { LyricsMetadataView(track: track, size: size) }
            if feed.engine?.isEmpty ?? true {
                Text("No synced lyrics found")
                    .font(.system(size: size.height * 0.04, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Hands the renderer the current track, lyrics and settings. Cheap: the lyric lines are only compared, and the
    /// timeline is only rebuilt when they (or the screen shape) change.
    private func sync() {
        feed.blur = s.flyBlur
        feed.glow = s.flyGlow
        feed.weight = s.flyWeight
        feed.particles = s.flyParticles
        feed.engine?.cameraAmount = s.flyCamera
        let key: String = track.map { "\($0.title)|\($0.artist)" } ?? ""
        if key != feed.trackKey {
            feed.trackKey = key
            feed.resetClock()                       // a new song: forget the old position
        }
        feed.track = track
        let aspect: Double = Double(size.width / max(size.height, 1))
        if feed.engine == nil || lyrics.lines != feed.lines || abs(aspect - feed.aspect) > 0.01 {
            feed.lines = lyrics.lines
            feed.aspect = aspect
            feed.engine = Fly2TimelineEngine(lines: lyrics.lines, aspect: aspect)
            feed.engine?.cameraAmount = s.flyCamera
        }
        if s.flyTint, let c = NSColor(colourFor(0)).usingColorSpace(.sRGB) {
            feed.tint = SIMD3<Float>(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
        } else {
            feed.tint = SIMD3<Float>(1.0, 0.99, 0.975)
        }
    }
}

// MARK: - the thin lit frame

/// A thin outline round the screen with a soft pink-white light that is stronger in some places than others, a small
/// glint in each corner, and the camera notch when the screen has one. Very restrained: it only frames the lyrics.
struct LyricsDisplayFrame: View {
    let size: CGSize

    private static func notchHeight() -> CGFloat {
        NSScreen.main?.safeAreaInsets.top ?? 0
    }

    static func path(in rect: CGRect, radius r: CGFloat, notchWidth nw: CGFloat, notchHeight nh: CGFloat) -> Path {
        var p = Path()
        let l: CGFloat = rect.minX, rt: CGFloat = rect.maxX, t: CGFloat = rect.minY, b: CGFloat = rect.maxY
        p.move(to: CGPoint(x: l + r, y: t))
        if nh > 0 {
            let nl: CGFloat = rect.midX - nw / 2
            let nr: CGFloat = rect.midX + nw / 2
            let c: CGFloat = min(9, nh / 2)
            p.addLine(to: CGPoint(x: nl - c, y: t))
            p.addQuadCurve(to: CGPoint(x: nl, y: t + c), control: CGPoint(x: nl, y: t))
            p.addLine(to: CGPoint(x: nl, y: t + nh - c))
            p.addQuadCurve(to: CGPoint(x: nl + c, y: t + nh), control: CGPoint(x: nl, y: t + nh))
            p.addLine(to: CGPoint(x: nr - c, y: t + nh))
            p.addQuadCurve(to: CGPoint(x: nr, y: t + nh - c), control: CGPoint(x: nr, y: t + nh))
            p.addLine(to: CGPoint(x: nr, y: t + c))
            p.addQuadCurve(to: CGPoint(x: nr + c, y: t), control: CGPoint(x: nr, y: t))
        }
        p.addLine(to: CGPoint(x: rt - r, y: t))
        p.addQuadCurve(to: CGPoint(x: rt, y: t + r), control: CGPoint(x: rt, y: t))
        p.addLine(to: CGPoint(x: rt, y: b - r))
        p.addQuadCurve(to: CGPoint(x: rt - r, y: b), control: CGPoint(x: rt, y: b))
        p.addLine(to: CGPoint(x: l + r, y: b))
        p.addQuadCurve(to: CGPoint(x: l, y: b - r), control: CGPoint(x: l, y: b))
        p.addLine(to: CGPoint(x: l, y: t + r))
        p.addQuadCurve(to: CGPoint(x: l + r, y: t), control: CGPoint(x: l, y: t))
        p.closeSubpath()
        return p
    }

    var body: some View {
        Canvas { ctx, sz in
            let inset: CGFloat = max(3, sz.height * 0.004)
            let rect: CGRect = CGRect(x: inset, y: inset, width: sz.width - 2 * inset, height: sz.height - 2 * inset)
            let nh: CGFloat = Self.notchHeight()
            let path: Path = Self.path(in: rect, radius: sz.height * 0.012, notchWidth: sz.width * 0.13, notchHeight: nh > 0 ? nh - inset : 0)
            let tone: Color = Color(red: 1.0, green: 0.88, blue: 0.94)

            // Light that is stronger in some places than others, like the glow along a real screen edge.
            let parts: Int = 56
            for k in 0..<parts {
                let a: Double = Double(k) / Double(parts)
                let b: Double = Double(k + 1) / Double(parts)
                let n1: Double = fly2Unit(k, 5)
                let n2: Double = fly2Unit(k / 3, 9)
                let strength: Double = 0.18 + 0.55 * (0.55 * n1 + 0.45 * n2)
                let seg: Path = path.trimmedPath(from: a, to: b)
                ctx.drawLayer { layer in
                    layer.addFilter(.blur(radius: 3.5))
                    layer.stroke(seg, with: .color(tone.opacity(strength * 0.30)), lineWidth: 4)
                }
                ctx.stroke(seg, with: .color(tone.opacity(strength)), lineWidth: 1.1)
            }
            // A small glint in each corner.
            let corners: [CGPoint] = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                                      CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
            for c in corners {
                let g: Gradient = Gradient(colors: [Color.white.opacity(0.42), tone.opacity(0.0)])
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 16, y: c.y - 16, width: 32, height: 32)),
                         with: .radialGradient(g, center: c, startRadius: 0, endRadius: 16))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

// MARK: - date, clock and track

/// The small date, the large clock and the song, quiet and grey, at the top. Hidden on the real lock screen where
/// macOS draws its own clock in exactly this place.
struct LyricsMetadataView: View {
    let track: Track?
    let size: CGSize

    private static let clockFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm"
        return f
    }()
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM"
        return f
    }()

    var body: some View {
        LockTimeline(every: 1.0) { tl in
            ZStack {
                if !Fly2Lock.isLocked {
                    Text(Self.dateFormat.string(from: tl.date))
                        .font(.system(size: size.height * 0.021, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .position(x: size.width * 0.5, y: size.height * 0.112)
                    Text(Self.clockFormat.string(from: tl.date))
                        .font(.system(size: size.height * 0.118, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.70))
                        .position(x: size.width * 0.5, y: size.height * 0.197)
                    if let t = track, !t.title.isEmpty {
                        Text(t.artist.isEmpty ? t.title : "\(t.title)  ·  \(t.artist)")
                            .font(.system(size: size.height * 0.016, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .lineLimit(1)
                            .position(x: size.width * 0.5, y: size.height * 0.062)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(false)
    }
}
