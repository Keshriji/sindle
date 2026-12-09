import SwiftUI

/// A little pixel-art cat. It sits, swishes its tail, blinks, and falls asleep when nothing has played for a while.
/// Drawn from a character grid so it stays crisp at any size: one grid cell = `cell` points.
struct PixelCat: View {
    var cell: CGFloat = 1.5
    var asleep = false

    private static let body: [String] = [
        "..o.......o..",
        "..op.....po..",
        "..ooooooooo..",
        ".ooooooooooo.",
        ".ooeoooooeoo.",
        ".ooooopooooo.",
        "..ooooooooo..",
        "..ooooooooo..",
        ".ooooooooooo.",
        ".ooooooooooo.",
        ".ooooooooooo.",
        "..ooo.o.ooo.."
    ]
    // Tail pixels (column, row), three poses; it swings between them.
    private static let tails: [[(Int, Int)]] = [
        [(12, 10), (13, 9), (13, 8), (13, 7)],
        [(12, 10), (13, 10), (13, 9), (13, 8)],
        [(12, 10), (13, 10), (14, 10), (14, 9)]
    ]
    static let columns = 15, rows = 12

    var width: CGFloat { CGFloat(Self.columns) * cell }
    var height: CGFloat { CGFloat(Self.rows) * cell }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.12)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let blink = !asleep && t.truncatingRemainder(dividingBy: 4.2) < 0.18
            let pose = Int((t * 1.6).truncatingRemainder(dividingBy: 3))
            let breathe: CGFloat = asleep ? CGFloat(sin(t * 1.4)) * 0.25 * cell : 0
            Canvas { ctx, _ in
                func px(_ c: Int, _ r: Int, _ color: Color) {
                    ctx.fill(Path(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell + breathe, width: cell, height: cell)), with: .color(color))
                }
                let fur = Color(red: 1.0, green: 0.62, blue: 0.26)
                let dark = Color(red: 0.16, green: 0.10, blue: 0.08)
                let pink = Color(red: 1.0, green: 0.55, blue: 0.65)
                for (r, line) in Self.body.enumerated() {
                    for (c, ch) in line.enumerated() {
                        switch ch {
                        case "o": px(c, r, fur)
                        case "p": px(c, r, pink)
                        case "e": px(c, r, (blink || asleep) ? fur : dark)
                        default: break
                        }
                    }
                }
                if blink || asleep { for c in [3, 9] { px(c, 4, dark.opacity(0.55)) } }        // closed eyes: a thin line
                for (c, r) in Self.tails[asleep ? 2 : pose] { px(c, r, fur) }
                px(6, 5, pink)                                                                // nose
                for r in [8, 10] where !asleep { px(3, r, fur.opacity(0.7)); px(9, r, fur.opacity(0.7)) }
                px(4, 9, dark.opacity(0.35)); px(7, 9, dark.opacity(0.35))                    // stripes
            }
            .frame(width: width, height: height)
        }
    }
}

/// Tiny drifting "z z" that goes with the sleeping cat.
struct PixelZZ: View {
    var cell: CGFloat = 1.5
    private static let z: [String] = ["ooo", "..o", ".o.", "o..", "ooo"]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, _ in
                for k in 0..<2 {
                    let phase = (t * 0.5 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                    let ox = CGFloat(k) * 4 * cell + CGFloat(phase) * 2 * cell
                    let oy = (1 - CGFloat(phase)) * 5 * cell
                    let scale: CGFloat = k == 0 ? 1 : 0.8
                    for (r, line) in Self.z.enumerated() {
                        for (c, ch) in line.enumerated() where ch == "o" {
                            ctx.fill(Path(CGRect(x: ox + CGFloat(c) * cell * scale, y: oy + CGFloat(r) * cell * scale,
                                                 width: cell * scale, height: cell * scale)),
                                     with: .color(.white.opacity(0.85 - phase * 0.6)))
                        }
                    }
                }
            }
            .frame(width: 12 * cell, height: 12 * cell)
        }
    }
}
