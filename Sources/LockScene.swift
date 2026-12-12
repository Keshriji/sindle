import SwiftUI

/// A live GPU scene that reacts to the song, in the spirit of Needle's `wall, dream, aurora, …` scenes.
/// Currently ships one scene (Aurora); more can be added to `LiveScene` and rendered here.
enum LiveScene: Int, CaseIterable {
    case off = 0
    case aurora = 1
    case rain = 2
    case tide = 3
    case silk = 4
    case veil = 5
    case fall = 6
    case shoal = 7
    case city = 8

    var name: String {
        switch self {
        case .off: return "Off"
        case .aurora: return "Aurora"
        case .rain: return "Rain"
        case .tide: return "Tide"
        case .silk: return "Silk"
        case .veil: return "Veil"
        case .fall: return "Fall"
        case .shoal: return "Shoal"
        case .city: return "City"
        }
    }
}

/// Aurora: soft coloured bands drifting across the screen, brightening with the beat.
struct AuroraBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
            background
            canvas(t: t, level: level)
            Color.black.opacity(0.25)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var background: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFill() }
            placeholder: { Color.black }
            .blur(radius: 24)
            .saturation(1.3)
            .brightness(-0.25)
    }

    private func canvas(t: Double, level: CGFloat) -> some View {
        Canvas { ctx, size in
            for i in 0..<6 {
                drawAuroraBand(ctx: ctx, size: size, i: i, t: t, level: level)
            }
        }
        .blendMode(.plusLighter)
    }

    private func drawAuroraBand(ctx: GraphicsContext, size: CGSize, i: Int, t: Double, level: CGFloat) {
        let fi = CGFloat(i)
        let phase = t * (0.15 + fi * 0.05) + fi * 1.3
        let y = size.height * (0.15 + 0.12 * fi + 0.08 * sin(phase))
        let amp = size.height * (0.06 + 0.04 * level + 0.03 * sin(phase * 1.7))
        var path = Path()
        path.move(to: CGPoint(x: 0, y: y))
        for x in stride(from: 0, through: size.width, by: 4) {
            let yy = y + amp * sin(CGFloat(x) / size.width * .pi * 2 + phase)
            path.addLine(to: CGPoint(x: x, y: yy))
        }
        let color = Color(hue: Double(0.5 + 0.08 * fi + 0.05 * sin(phase)),
                          saturation: 0.7, brightness: 0.6 + 0.2 * level)
        ctx.stroke(path, with: .color(color.opacity(0.55)), lineWidth: 18)
        ctx.stroke(path, with: .color(color.opacity(0.9)), lineWidth: 4)
    }
}

/// Rain: vertical streaks falling, length and speed tied to the audio level.
struct RainBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.black }
                    .blur(radius: 18).brightness(-0.3)
                Canvas { ctx, size in
                    for i in 0..<40 {
                        let fi = CGFloat(i)
                        let x = size.width * (CGFloat(i) / 40.0)
                        let speed = 120.0 + 200.0 * level
                        let y0 = CGFloat((t * speed + fi * 37).truncatingRemainder(dividingBy: Double(size.height + 60))) - 30
                        let len = 20 + 40 * level
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: y0))
                        path.addLine(to: CGPoint(x: x, y: y0 + len))
                        ctx.stroke(path, with: .color(.white.opacity(0.35 + 0.3 * level)), lineWidth: 1.2)
                    }
                }
                .blendMode(.plusLighter)
                Color.black.opacity(0.3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Tide: horizontal wave bands rolling across, amplitude driven by the beat.
struct TideBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
            background
            canvas(t: t, level: level)
            Color.black.opacity(0.25)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var background: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFill() }
            placeholder: { Color.black }
            .blur(radius: 20).brightness(-0.35)
    }

    private func canvas(t: Double, level: CGFloat) -> some View {
        Canvas { ctx, size in
            for b in 0..<5 {
                drawTideBand(ctx: ctx, size: size, b: b, t: t, level: level)
            }
        }
        .blendMode(.plusLighter)
    }

    private func drawTideBand(ctx: GraphicsContext, size: CGSize, b: Int, t: Double, level: CGFloat) {
        let fb = CGFloat(b)
        let baseY = size.height * (0.3 + 0.1 * fb)
        let amp = 12 + 28 * level + 6 * sin(t * 0.7 + fb)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: baseY))
        for x in stride(from: 0, through: size.width, by: 3) {
            let yy = baseY + amp * sin(CGFloat(x) / size.width * .pi * 3 + t * (0.6 + 0.1 * fb) + fb)
            path.addLine(to: CGPoint(x: x, y: yy))
        }
        let hue = 0.55 + 0.05 * Double(fb)
        ctx.stroke(path, with: .color(Color(hue: hue, saturation: 0.6, brightness: 0.7).opacity(0.5)), lineWidth: 14)
        ctx.stroke(path, with: .color(Color(hue: hue, saturation: 0.7, brightness: 0.9).opacity(0.8)), lineWidth: 3)
    }
}
/// Silk: flowing ribbons that sway with the beat.
struct SilkBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
            background
            canvas(t: t, level: level)
            Color.black.opacity(0.2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var background: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFill() }
            placeholder: { Color.black }
            .blur(radius: 22).brightness(-0.3)
    }

    private func canvas(t: Double, level: CGFloat) -> some View {
        Canvas { ctx, size in
            for r in 0..<7 {
                drawSilkRibbon(ctx: ctx, size: size, r: r, t: t, level: level)
            }
        }
        .blendMode(.plusLighter)
    }

    private func drawSilkRibbon(ctx: GraphicsContext, size: CGSize, r: Int, t: Double, level: CGFloat) {
        let fr = CGFloat(r)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height * 0.5))
        for x in stride(from: 0, through: size.width, by: 2) {
            let fx = CGFloat(x) / size.width
            let y = size.height * (0.25 + 0.12 * fr)
                + 40 * sin(fx * .pi * 2 + t * 0.4 + fr * 0.9) * (0.6 + 0.4 * level)
                + 18 * sin(fx * .pi * 5 + t * 0.9 + fr)
            path.addLine(to: CGPoint(x: x, y: y))
        }
        let hue = 0.05 + 0.12 * Double(r)
        ctx.stroke(path, with: .color(Color(hue: hue, saturation: 0.55, brightness: 0.8).opacity(0.45)), lineWidth: 22)
        ctx.stroke(path, with: .color(Color(hue: hue, saturation: 0.6, brightness: 0.95).opacity(0.8)), lineWidth: 3)
    }
}

/// Veil: a soft fog that breathes with the music.
struct VeilBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.black }
                    .blur(radius: 30).brightness(-0.2)
                ForEach(0..<3, id: \.self) { i in
                    let fi = CGFloat(i)
                    RadialGradient(colors: [Color.white.opacity(0.18 + 0.12 * level), .clear],
                                   center: .center, startRadius: 0,
                                   endRadius: 220 + 80 * level)
                        .frame(width: 500, height: 500)
                        .offset(x: 120 * sin(t * 0.2 + fi * 2.1),
                                y: 80 * cos(t * 0.17 + fi * 1.7))
                        .blendMode(.screen)
                }
                Color.black.opacity(0.35)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Fall: leaves drifting down, count and speed tied to the beat.
struct FallBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.black }
                    .blur(radius: 16).brightness(-0.25)
                Canvas { ctx, size in
                    for i in 0..<24 {
                        let fi = CGFloat(i)
                        let x = CGFloat((Double(fi) * 53).truncatingRemainder(dividingBy: Double(size.width)))
                        let speed = 40.0 + 80.0 * Double(level)
                        let y = CGFloat((t * speed + Double(fi) * 97).truncatingRemainder(dividingBy: Double(size.height + 40))) - 20
                        let r: CGFloat = 4
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(Color(hue: 0.12 + Double(i) * 0.02, saturation: 0.6, brightness: 0.7).opacity(0.7)))
                    }
                }
                .blendMode(.normal)
                Color.black.opacity(0.2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shoal: small dots drifting like a school of fish, clustering on the beat.
struct ShoalBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
            background
            canvas(t: t, level: level)
            Color.black.opacity(0.3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var background: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFill() }
            placeholder: { Color.black }
            .blur(radius: 20).brightness(-0.3)
    }

    private func canvas(t: Double, level: CGFloat) -> some View {
        Canvas { ctx, size in
            for i in 0..<60 {
                drawShoalDot(ctx: ctx, size: size, i: i, t: t, level: level)
            }
        }
        .blendMode(.plusLighter)
    }

    private func drawShoalDot(ctx: GraphicsContext, size: CGSize, i: Int, t: Double, level: CGFloat) {
        let fi = CGFloat(i)
        let cx = size.width * 0.5 + 60 * sin(t * 0.3 + fi * 0.7) * (1 + level)
        let cy = size.height * 0.5 + 40 * cos(t * 0.25 + fi * 0.9) * (1 + level * 0.5)
        let x = cx + 80 * sin(fi * 1.3 + t * 0.6)
        let y = cy + 50 * cos(fi * 0.9 + t * 0.5)
        let r: CGFloat = 2 + 2 * level
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                 with: .color(.white.opacity(0.6 + 0.3 * level)))
    }
}

/// City: a grid of lights that flicker with the music.
struct CityBackdrop: View {
    let url: URL?
    let tint: Color
    let audio: AudioLevel

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let level = CGFloat(audio.level)
            return content(t: t, level: level)
        }
    }

    @ViewBuilder
    private func content(t: Double, level: CGFloat) -> some View {
        ZStack {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.black }
                    .blur(radius: 24).brightness(-0.4)
                Canvas { ctx, size in
                    let cols = 18, rows = 10
                    for c in 0..<cols {
                        for r in 0..<rows {
                            let fc = CGFloat(c), fr = CGFloat(r)
                            let x = size.width * (fc + 0.5) / CGFloat(cols)
                            let y = size.height * (0.35 + 0.05 * fr)
                            let flicker = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * 2.3 + fc * 0.7 + fr * 1.1))
                            let on = flicker * (0.5 + 0.5 * level) > 0.45
                            if on {
                                let r: CGFloat = 2.5
                                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                         with: .color(Color(hue: 0.08 + Double(c) * 0.01, saturation: 0.5, brightness: 1.0).opacity(Double(flicker))))
                            }
                        }
                    }
                }
                .blendMode(.plusLighter)
                Color.black.opacity(0.4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
