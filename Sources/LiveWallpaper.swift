import SwiftUI
import AppKit

/// Original live desktop scenes, tinted by the playing cover and driven by the system-audio beat envelope.
enum LiveWallpaperKind: Int, CaseIterable, Identifiable {
    case kaleidoscope = 0, inkBloom = 1, blackHole = 2, eclipse = 3, moonSea = 4, rain = 5
    case vinyl = 6, snowNight = 7, koiPond = 8, aurora = 9, waveform = 10, starfield = 11

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .kaleidoscope: return "Kaleidoscope"
        case .inkBloom:     return "Ink Bloom"
        case .blackHole:    return "Black Hole"
        case .eclipse:      return "Eclipse"
        case .moonSea:      return "Moon Sea"
        case .rain:         return "Rain"
        case .vinyl:        return "Vinyl"
        case .snowNight:    return "Snow Night"
        case .koiPond:      return "Koi Pond"
        case .aurora:       return "Aurora"
        case .waveform:     return "Waveform"
        case .starfield:    return "Starfield"
        }
    }

    var caption: String {
        switch self {
        case .kaleidoscope: return "The cover as a turning mandala"
        case .inkBloom:     return "Ink in the cover's colours on every beat"
        case .blackHole:    return "A ring of light round a dark core"
        case .eclipse:      return "Corona rays that flare with the music"
        case .moonSea:      return "Moonlight over rolling water"
        case .rain:         return "Night rain and puddle rings"
        case .vinyl:        return "A wall-sized record turning"
        case .snowNight:    return "Slow snow under a lit sky"
        case .koiPond:      return "Koi gliding through ripples"
        case .aurora:       return "Silk ribbons in the album's colours"
        case .waveform:     return "The song's frequencies as waves"
        case .starfield:    return "Stars rushing out on the beat"
        }
    }
}

// MARK: - painter

enum LivePainter {
    private static func hash(_ n: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: n &* 2654435761 &+ 1013904223)
        x ^= x >> 16; x &*= 0x7feb352d; x ^= x >> 15
        return Double(x & 0xFFFFFF) / Double(0xFFFFFF)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, style: Int, t: Double, level: Double,
                     bands: [Double], art: GraphicsContext.ResolvedImage?, palette: AlbumPalette, reaction: Double) {
        let w = size.width, h = size.height
        guard w > 1, h > 1 else { return }
        let k = level * reaction
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.deep))

        switch LiveWallpaperKind(rawValue: style) ?? .kaleidoscope {
        case .kaleidoscope: kaleidoscope(&ctx, size, t, k, art, palette)
        case .inkBloom:     ink(&ctx, size, t, k, palette)
        case .blackHole:    blackHole(&ctx, size, t, k, palette)
        case .eclipse:      eclipse(&ctx, size, t, k, palette)
        case .moonSea:      moonSea(&ctx, size, t, k, palette)
        case .rain:         rain(&ctx, size, t, k, palette)
        case .vinyl:        vinyl(&ctx, size, t, k, art, palette)
        case .snowNight:    snow(&ctx, size, t, k, palette)
        case .koiPond:      koi(&ctx, size, t, k, palette)
        case .aurora:       aurora(&ctx, size, t, k, palette)
        case .waveform:     waveform(&ctx, size, t, k, bands, palette)
        case .starfield:    starfield(&ctx, size, t, k, palette)
        }
        _ = (w, h)
    }

    private static func groundGlow(_ ctx: inout GraphicsContext, _ size: CGSize, _ palette: AlbumPalette, _ k: Double) {
        let r = max(size.width, size.height) * 0.7
        let rect = CGRect(x: size.width / 2 - r, y: size.height / 2 - r, width: r * 2, height: r * 2)
        let g = Gradient(colors: [palette.tint.opacity(0.30 + 0.20 * k), palette.deep.opacity(0)])
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(g, center: CGPoint(x: size.width / 2, y: size.height / 2),
                                                             startRadius: 0, endRadius: r))
    }

    private static func kaleidoscope(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double,
                                     _ art: GraphicsContext.ResolvedImage?, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        let c = CGPoint(x: s.width / 2, y: s.height / 2)
        let R = max(s.width, s.height) * 0.62
        let wedges = 12
        let spin = t * 0.12
        for i in 0..<wedges {
            let a0 = spin + Double(i) * (2 * .pi / Double(wedges))
            let a1 = a0 + 2 * .pi / Double(wedges)
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(center: c, radius: R, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
            wedge.closeSubpath()
            var layer = ctx
            layer.clip(to: wedge)
            layer.opacity = 0.55
            if let art {
                var inner = layer
                inner.translateBy(x: c.x, y: c.y)
                if i % 2 == 1 { inner.scaleBy(x: -1, y: 1) }
                inner.rotate(by: .radians(-t * 0.07))
                let side = min(s.width, s.height) * (0.78 + 0.05 * k)
                inner.draw(art, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
            } else {
                let ring = Path(ellipseIn: CGRect(x: c.x - R * 0.5, y: c.y - R * 0.5, width: R, height: R))
                layer.fill(ring, with: .color(i % 2 == 0 ? p.tint.opacity(0.35) : p.secondary.opacity(0.30)))
            }
        }
        // Darken the far edges so the mandala floats in the room.
        let v = Gradient(colors: [.clear, .black.opacity(0.65)])
        ctx.fill(Path(CGRect(origin: .zero, size: s)),
                 with: .radialGradient(v, center: c, startRadius: min(s.width, s.height) * 0.25, endRadius: max(s.width, s.height) * 0.62))
    }

    private static func ink(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        for j in 0..<22 {
            let seed = j * 37
            let cx = s.width * (0.12 + 0.76 * hash(seed))
            let cy = s.height * (0.12 + 0.76 * hash(seed + 1))
            let phase = (t * 0.22 + hash(seed + 2)).truncatingRemainder(dividingBy: 1)
            let base = min(s.width, s.height) * (0.06 + 0.16 * hash(seed + 3))
            let r = base * (0.6 + phase * 0.9 + k * 0.35)
            let alpha = (1 - phase) * (0.16 + 0.22 * k)
            let col = j % 2 == 0 ? p.tint : p.secondary
            let c = CGPoint(x: cx, y: cy)
            let g = Gradient(colors: [col.opacity(alpha), col.opacity(alpha * 0.6), col.opacity(0)])
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(g, center: c, startRadius: r * 0.15, endRadius: r))
            // Ragged petal edges so it reads as ink in water rather than plain circles.
            var petal = Path()
            for q in 0...24 {
                let a = Double(q) / 24 * 2 * .pi
                let wob = 1 + 0.18 * sin(a * 5 + Double(j) + t * 0.6)
                let pt = CGPoint(x: cx + cos(a) * r * 0.72 * wob, y: cy + sin(a) * r * 0.72 * wob)
                if q == 0 { petal.move(to: pt) } else { petal.addLine(to: pt) }
            }
            petal.closeSubpath()
            ctx.stroke(petal, with: .color(col.opacity(alpha * 0.8)), lineWidth: 1.4)
        }
    }

    private static func blackHole(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        let c = CGPoint(x: s.width / 2, y: s.height * 0.52)
        let core = min(s.width, s.height) * (0.13 + 0.012 * k)
        var disk = ctx
        disk.translateBy(x: c.x, y: c.y)
        disk.scaleBy(x: 1, y: 0.32)
        disk.rotate(by: .radians(-0.18))
        for i in 0..<14 {
            let r = core * (1.25 + Double(i) * 0.13 + 0.06 * k)
            let start = t * (0.6 + Double(i) * 0.04) + Double(i) * 0.7
            var arc = Path()
            arc.addArc(center: .zero, radius: r, startAngle: .radians(start),
                       endAngle: .radians(start + 4.4), clockwise: false)
            let col = i % 3 == 0 ? Color.white : (i % 2 == 0 ? p.tint : p.secondary)
            disk.stroke(arc, with: .color(col.opacity(0.55 - Double(i) * 0.03)),
                        lineWidth: max(2, core * (0.16 - Double(i) * 0.008)))
        }
        // Lensed halo above and below the black core.
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - core * 1.16, y: c.y - core * 1.16, width: core * 2.32, height: core * 2.32)),
                   with: .color(p.tint.opacity(0.8)), lineWidth: max(2, core * 0.08))
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2)), with: .color(.black))
    }

    private static func eclipse(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        let c = CGPoint(x: s.width * 0.5, y: s.height * 0.44)
        let r = min(s.width, s.height) * 0.17
        let glowR = r * (2.8 + 0.5 * k)
        let g = Gradient(colors: [p.tint.opacity(0.85), p.secondary.opacity(0.30), p.tint.opacity(0)])
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - glowR, y: c.y - glowR, width: glowR * 2, height: glowR * 2)),
                 with: .radialGradient(g, center: c, startRadius: r * 0.9, endRadius: glowR))
        for i in 0..<48 {
            let a = Double(i) / 48 * 2 * .pi + t * 0.05
            let len = r * (1.15 + 0.55 * hash(i) + 0.35 * k * hash(i + 9))
            let p0 = CGPoint(x: c.x + cos(a) * r * 1.01, y: c.y + sin(a) * r * 1.01)
            let p1 = CGPoint(x: c.x + cos(a) * len, y: c.y + sin(a) * len)
            var ray = Path(); ray.move(to: p0); ray.addLine(to: p1)
            ctx.stroke(ray, with: .color(Color.white.opacity(0.18 + 0.22 * hash(i + 4))), lineWidth: 1.4)
        }
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(Color(white: 0.015)))
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                   with: .color(Color.white.opacity(0.9)), lineWidth: 2)
    }

    private static func moonSea(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        let mx = s.width * 0.5, my = s.height * 0.30
        let mr = min(s.width, s.height) * 0.09
        ctx.fill(Path(ellipseIn: CGRect(x: mx - mr, y: my - mr, width: mr * 2, height: mr * 2)),
                 with: .color(Color.white.opacity(0.9)))
        for row in 0..<22 {
            let yn = Double(row) / 22
            let y = s.height * (0.48 + 0.52 * yn)
            var path = Path()
            for step in 0...40 {
                let x = s.width * Double(step) / 40
                let wave = sin(Double(step) * 0.45 + t * (0.9 + yn) + Double(row)) * (4 + 10 * yn) * (1 + k * 0.6)
                let pt = CGPoint(x: x, y: y + wave)
                if step == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            let nearMoon = 1.0 - min(1.0, abs(y - s.height * 0.55) / (s.height * 0.6))
            let col = row % 3 == 0 ? Color.white.opacity(0.20 * nearMoon) : p.tint.opacity(0.35 + 0.2 * yn)
            ctx.stroke(path, with: .color(col), lineWidth: 1.5 + 3 * yn)
        }
    }

    private static func rain(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        for i in 0..<140 {
            let speed = 0.55 + 0.6 * hash(i + 3)
            let yFrac = (hash(i) + t * speed).truncatingRemainder(dividingBy: 1.1)
            let x = s.width * (hash(i + 1) + yFrac * 0.12).truncatingRemainder(dividingBy: 1.0)
            let y = s.height * yFrac
            let len = 18 + 34 * hash(i + 2)
            var drop = Path()
            drop.move(to: CGPoint(x: x, y: y))
            drop.addLine(to: CGPoint(x: x - len * 0.18, y: y + len))
            ctx.stroke(drop, with: .color(Color.white.opacity(0.10 + 0.22 * hash(i + 5))), lineWidth: 1.1)
        }
        for j in 0..<8 {
            let ph = (t * 0.45 + hash(j + 77) + k * 0.15).truncatingRemainder(dividingBy: 1)
            let cx = s.width * hash(j + 80), cy = s.height * (0.72 + 0.24 * hash(j + 90))
            let r = ph * s.width * 0.06
            let oval = CGRect(x: cx - r, y: cy - r * 0.28, width: r * 2, height: r * 0.56)
            ctx.stroke(Path(ellipseIn: oval), with: .color(p.tint.opacity((1 - ph) * 0.45)), lineWidth: 1.3)
        }
    }

    private static func vinyl(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double,
                              _ art: GraphicsContext.ResolvedImage?, _ p: AlbumPalette) {
        let c = CGPoint(x: s.width / 2, y: s.height / 2)
        let R = min(s.width, s.height) * 0.47
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)), with: .color(Color(white: 0.03)))
        for i in 0..<34 {
            let r = R * (0.34 + Double(i) / 34 * 0.65)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                       with: .color(Color.white.opacity(i % 4 == 0 ? 0.10 : 0.045)), lineWidth: 1)
        }
        // Light sweeping across the grooves as the record turns.
        var sheen = ctx
        sheen.clip(to: Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)))
        for q in 0..<2 {
            let a = t * 0.45 + Double(q) * .pi
            var cone = Path()
            cone.move(to: c)
            cone.addArc(center: c, radius: R, startAngle: .radians(a - 0.32), endAngle: .radians(a + 0.32), clockwise: false)
            cone.closeSubpath()
            sheen.fill(cone, with: .color(p.tint.opacity(0.10 + 0.12 * k)))
        }
        let lr = R * 0.33
        let labelRect = CGRect(x: c.x - lr, y: c.y - lr, width: lr * 2, height: lr * 2)
        if let art {
            var l = ctx
            l.clip(to: Path(ellipseIn: labelRect))
            l.translateBy(x: c.x, y: c.y); l.rotate(by: .radians(t * 0.45)); l.translateBy(x: -c.x, y: -c.y)
            l.draw(art, in: labelRect)
        } else {
            ctx.fill(Path(ellipseIn: labelRect), with: .color(p.tint))
        }
        let hole = R * 0.025
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - hole, y: c.y - hole, width: hole * 2, height: hole * 2)), with: .color(.black))
    }

    private static func snow(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        for i in 0..<150 {
            let depth = 0.3 + 0.7 * hash(i + 11)
            let y = (hash(i) + t * 0.05 * depth * (1 + k * 0.8)).truncatingRemainder(dividingBy: 1.05) * s.height
            let x = (hash(i + 1) * s.width + sin(t * 0.7 + Double(i)) * 22 * depth).truncatingRemainder(dividingBy: s.width)
            let r = (1.0 + 2.6 * hash(i + 2)) * depth
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                     with: .color(Color.white.opacity(0.25 + 0.6 * depth)))
        }
    }

    private static func koi(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        for i in 0..<7 {
            let sp = 0.05 + 0.03 * hash(i)
            let a = t * sp + Double(i) * 1.1
            let cx = s.width * (0.5 + 0.32 * cos(a + Double(i)))
            let cy = s.height * (0.5 + 0.28 * sin(a * 1.3 + Double(i)))
            let heading = a + .pi / 2 + 0.4 * cos(a * 1.3)
            let len = min(s.width, s.height) * (0.05 + 0.03 * hash(i + 4))
            var fish = ctx
            fish.translateBy(x: cx, y: cy)
            fish.rotate(by: .radians(heading))
            let body = Path(ellipseIn: CGRect(x: -len * 0.28, y: -len * 0.5, width: len * 0.56, height: len))
            fish.fill(body, with: .color(i % 2 == 0 ? p.tint.opacity(0.75) : Color(red: 1, green: 0.55, blue: 0.25).opacity(0.75)))
            var tail = Path()
            tail.move(to: CGPoint(x: 0, y: len * 0.42))
            tail.addLine(to: CGPoint(x: -len * 0.30, y: len * 0.78))
            tail.addLine(to: CGPoint(x: len * 0.30, y: len * 0.78))
            tail.closeSubpath()
            fish.fill(tail, with: .color(Color.white.opacity(0.45)))
            fish.fill(Path(ellipseIn: CGRect(x: -len * 0.18, y: -len * 0.25, width: len * 0.36, height: len * 0.35)),
                      with: .color(Color.white.opacity(0.75)))
        }
        for j in 0..<6 {
            let ph = (t * 0.25 + Double(j) / 6 + k * 0.1).truncatingRemainder(dividingBy: 1)
            let r = ph * min(s.width, s.height) * 0.25
            let cx = s.width * hash(j + 300), cy = s.height * hash(j + 310)
            ctx.stroke(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                       with: .color(Color.white.opacity((1 - ph) * 0.18)), lineWidth: 1.2)
        }
    }

    private static func aurora(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        for band in 0..<6 {
            var path = Path()
            let base = s.height * (0.22 + 0.11 * Double(band))
            for step in 0...60 {
                let x = s.width * Double(step) / 60
                let u = Double(step) / 60
                let y = base + sin(u * 5.0 + t * 0.6 + Double(band) * 0.8) * s.height * (0.08 + 0.04 * k)
                    + cos(u * 9.0 - t * 0.4) * s.height * 0.03
                if step == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            let col = band % 2 == 0 ? p.tint : p.secondary
            ctx.stroke(path.strokedPath(StrokeStyle(lineWidth: 26, lineCap: .round)),
                       with: .color(col.opacity(0.05 + 0.05 * k)))
            ctx.stroke(path, with: .color(col.opacity(0.28 + 0.18 * k)), lineWidth: 2.0)
        }
    }

    private static func waveform(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double,
                                 _ bands: [Double], _ p: AlbumPalette) {
        for row in 0..<5 {
            var path = Path()
            let mid = s.height * (0.35 + 0.075 * Double(row))
            for step in 0...100 {
                let u = Double(step) / 100
                let bi = min(bands.count - 1, max(0, Int(u * Double(max(bands.count - 1, 1)))))
                let energy = bi >= 0 && bi < bands.count ? bands[bi] : 0.3
                let env = sin(u * .pi)
                let y = mid + sin(u * 18 + t * (2.0 + Double(row) * 0.4)) * s.height * 0.09 * env * (0.35 + energy * 1.4 + k)
                if step == 0 { path.move(to: CGPoint(x: u * s.width, y: y)) } else { path.addLine(to: CGPoint(x: u * s.width, y: y)) }
            }
            let col = row == 2 ? Color.white : (row % 2 == 0 ? p.tint : p.secondary)
            ctx.stroke(path, with: .color(col.opacity(row == 2 ? 0.85 : 0.35)), lineWidth: row == 2 ? 2.4 : 1.4)
        }
    }

    private static func starfield(_ ctx: inout GraphicsContext, _ s: CGSize, _ t: Double, _ k: Double, _ p: AlbumPalette) {
        groundGlow(&ctx, s, p, k)
        let cx = s.width / 2, cy = s.height / 2
        let speed = 0.14 + 0.35 * k
        for i in 0..<180 {
            let z = (hash(i) + t * speed * (0.5 + hash(i + 5))).truncatingRemainder(dividingBy: 1)
            let zPrev = max(0, z - 0.03 - 0.05 * k)
            let a = hash(i + 1) * 2 * .pi
            let dist = max(s.width, s.height) * 0.72
            let x0 = cx + cos(a) * zPrev * zPrev * dist, y0 = cy + sin(a) * zPrev * zPrev * dist
            let x1 = cx + cos(a) * z * z * dist, y1 = cy + sin(a) * z * z * dist
            var streak = Path(); streak.move(to: CGPoint(x: x0, y: y0)); streak.addLine(to: CGPoint(x: x1, y: y1))
            let col = i % 5 == 0 ? p.tint : Color.white
            ctx.stroke(streak, with: .color(col.opacity(z * 0.85)), lineWidth: 0.6 + 2.0 * z)
        }
    }
}

// MARK: - animated view

struct LiveWallpaperScene: View {
    let url: URL?
    let style: Int
    let audio: AudioLevel
    var palette: AlbumPalette = .fallback
    var reaction: Double = 0.7
    var speed: Double = 1.0

    @State private var art: NSImage?
    @State private var livePalette: AlbumPalette = .fallback

    var body: some View {
        LockTimeline(every: 1.0 / 24.0) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate * speed
            let live = tl.date.timeIntervalSince(audio.lastSample) < 1.5
            let level = live ? audio.level : 0.25 + 0.2 * max(0, sin(t * 1.6))
            let bands = live ? audio.bands : (0..<8).map { 0.3 + 0.25 * sin(t * 1.5 + Double($0)) }
            Canvas { ctx, size in
                let resolved = art.map { ctx.resolve(Image(nsImage: $0)) }
                LivePainter.draw(&ctx, size: size, style: style, t: t, level: level, bands: bands,
                                 art: resolved, palette: url == nil ? palette : livePalette, reaction: reaction)
            }
        }
        .task(id: url) {
            guard let url else { art = nil; return }
            let p = await CoverLoader.palette(for: url)
            withAnimation(.easeInOut(duration: 1.2)) { livePalette = p }
            if let img = await CoverLoader.image(for: url, maxSide: 800) { art = img }
        }
    }
}

/// Static thumbnail for Settings: paints one representative frame, so twelve tiles cost no timers.
struct LiveWallpaperPreview: View {
    let style: Int
    var body: some View {
        Canvas { ctx, size in
            LivePainter.draw(&ctx, size: size, style: style, t: 3.2, level: 0.45,
                             bands: [0.4, 0.7, 0.5, 0.8, 0.4, 0.6, 0.3, 0.5],
                             art: nil, palette: .fallback, reaction: 0.8)
        }
    }
}

// MARK: - desktop window

/// A full-screen panel bound to one physical display.
protocol ScreenMatchingPanel: AnyObject {
    func match(_ screen: NSScreen) -> Bool
}

/// Sits between the macOS desktop picture and the desktop icons, on every Space, ignoring all mouse events.
final class LiveWallpaperPanel: NSPanel, ScreenMatchingPanel {
    let screenID: CGDirectDisplayID

    init(screen: NSScreen, player: NowPlaying, audio: AudioLevel) {
        let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        self.screenID = CGDirectDisplayID(num)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = NSHostingView(rootView:
            LiveDesktopRoot(player: player, audio: audio)
                .environment(\.colorScheme, .dark))
        setFrame(screen.frame, display: true)
    }

    func match(_ screen: NSScreen) -> Bool {
        let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return CGDirectDisplayID(num) == screenID
    }
}

private struct LiveDesktopRoot: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var audio: AudioLevel
    @ObservedObject private var s = SettingsStore.shared
    @State private var palette: AlbumPalette = .fallback

    var body: some View {
        LiveWallpaperScene(url: player.track?.artworkURL, style: s.liveWallpaperStyle, audio: audio,
                           palette: palette, reaction: s.liveReaction, speed: s.liveSpeed)
            .ignoresSafeArea()
            .task(id: player.track?.artworkURL) {
                palette = await CoverLoader.palette(for: player.track?.artworkURL)
            }
    }
}
