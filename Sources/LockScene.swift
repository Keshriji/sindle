import SwiftUI

/// A live GPU scene that reacts to the song, in the spirit of Needle's `wall, dream, aurora, …` scenes.
/// Currently ships one scene (Aurora); more can be added to `LiveScene` and rendered here.
enum LiveScene: Int, CaseIterable {
    case off = 0
    case aurora = 1
    case rain = 2
    case tide = 3

    var name: String {
        switch self {
        case .off: return "Off"
        case .aurora: return "Aurora"
        case .rain: return "Rain"
        case .tide: return "Tide"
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
            ZStack {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.black }
                    .blur(radius: 24)
                    .saturation(1.3)
                    .brightness(-0.25)
                Canvas { ctx, size in
                    for i in 0..<6 {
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
                .blendMode(.plusLighter)
                Color.black.opacity(0.25)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
            ZStack {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.black }
                    .blur(radius: 20).brightness(-0.35)
                Canvas { ctx, size in
                    for b in 0..<5 {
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
                .blendMode(.plusLighter)
                Color.black.opacity(0.25)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}