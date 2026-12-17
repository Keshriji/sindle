import SwiftUI

/// What the cat is doing in the closed island.
enum CatMode { case sleep, walk }

private enum CatInk {
    static let fur   = Color(red: 0.98, green: 0.98, blue: 1.0)
    static let pink  = Color(red: 1.0, green: 0.55, blue: 0.68)
    static let eye   = Color(red: 0.10, green: 0.09, blue: 0.14)
    static let shade = Color(red: 0.84, green: 0.86, blue: 0.92)
}

/// Draws a character grid: w white fur, s soft shade, p pink, e eye, c closed eye.
private func paint(_ ctx: GraphicsContext, _ rows: [String], cell: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0,
                   skip: (Int, Int) -> Bool = { _, _ in false }, eyesClosed: Bool = false) {
    for (r, line) in rows.enumerated() {
        for (c, ch) in line.enumerated() where !skip(c, r) {
            let color: Color?
            switch ch {
            case "w": color = CatInk.fur
            case "s": color = CatInk.shade
            case "p": color = CatInk.pink
            case "e": color = eyesClosed ? CatInk.shade : CatInk.eye
            case "c": color = CatInk.eye.opacity(0.7)
            default:  color = nil
            }
            if let color {
                ctx.fill(Path(CGRect(x: dx + CGFloat(c) * cell, y: dy + CGFloat(r) * cell, width: cell, height: cell)), with: .color(color))
            }
        }
    }
}

/// A little white pixel cat with pink paws. Asleep it is curled up and breathing; walking it paces to and fro,
/// legs stepping, tail swishing, blinking now and then. `travel` is how far it may roam, in points.
struct PixelCat: View {
    var mode: CatMode
    var cell: CGFloat = 1.5
    var travel: CGFloat = 8

    // Facing right (towards the camera). Ears on row 0, pink cheek and nose on row 3.
    private static let walking: [String] = [
        ".........w.w.",
        "........wwwww",
        "........wwwew",
        ".wwwwwwwwpwwp",
        ".wwwwwwwwwww.",
        ".wwwwwwwwwww.",
        ".wsssssssss..",
    ]
    private static let tails: [[(Int, Int)]] = [
        [(0, 5), (0, 4), (0, 3), (0, 2)],
        [(0, 5), (0, 4), (0, 3), (1, 2)],
        [(0, 5), (0, 4), (0, 3), (1, 2), (2, 2)],
        [(0, 5), (0, 4), (0, 3), (1, 2)],
    ]
    // Curled up, head on its paws.
    private static let sleeping: [String] = [
        "........w.w.",
        ".wwwwwwwwwww",
        ".wwwwwwwwcww",
        ".wwwwwwwwwwp",
        ".wwwwwwwwwww",
        "..wwwwwwwwpw",
        "..pwwwwwwwp.",
    ]
    private var cols: Int { mode == .walk ? 13 : 12 }
    private var rows: Int { mode == .walk ? 9 : 7 }
    var width: CGFloat { CGFloat(cols) * cell }
    var height: CGFloat { CGFloat(rows) * cell }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                if mode == .sleep { drawSleeping(ctx, t) } else { drawWalking(ctx, t, size) }
            }
            .frame(width: width + (mode == .walk ? travel : 0), height: height)
        }
    }

    private func drawSleeping(_ ctx: GraphicsContext, _ t: Double) {
        let breathe = (CGFloat(sin(t * 1.6)) * 0.5).rounded() * cell * 0.5          // a slow rise and fall
        paint(ctx, Self.sleeping, cell: cell, dy: breathe)
    }

    private func drawWalking(_ ctx: GraphicsContext, _ t: Double, _ size: CGSize) {
        // Paces back and forth, with a short rest at each end.
        let speed = 5.0
        let span = max(Double(travel), 1)
        let cycle = (span / speed + 0.8) * 2
        let u = t.truncatingRemainder(dividingBy: cycle)
        let leg = span / speed + 0.8
        let forward = u < leg
        let local = forward ? u : u - leg
        let moving = local < span / speed
        let along = moving ? local * speed : span
        let x = CGFloat(forward ? along : span - along)
        let step = moving ? Int(t * 5) % 2 : 0
        let blink = t.truncatingRemainder(dividingBy: 3.7) < 0.15
        let tail = Int(t * 3) % Self.tails.count

        var c = ctx
        if !forward {                                          // heading back: mirror the cat
            c.translateBy(x: 2 * x + width, y: 0)
            c.scaleBy(x: -1, y: 1)
        }
        let bob: CGFloat = moving && step == 1 ? -cell * 0.5 : 0
        paint(c, Self.walking, cell: cell, dx: x, dy: bob, eyesClosed: blink)
        for (col, row) in Self.tails[tail] {
            c.fill(Path(CGRect(x: x + CGFloat(col) * cell, y: CGFloat(row) * cell + bob, width: cell, height: cell)), with: .color(CatInk.fur))
        }
        // Four legs with pink paws. Diagonal pairs step together; the lifted pair shows only its paws.
        for (i, col) in [2, 4, 8, 10].enumerated() {
            let lifted = moving && ((i == 1 || i == 2) == (step == 0))
            let lx = x + CGFloat(col) * cell
            c.fill(Path(CGRect(x: lx, y: 7 * cell, width: cell, height: cell)), with: .color(lifted ? CatInk.pink : CatInk.fur))
            if !lifted { c.fill(Path(CGRect(x: lx, y: 8 * cell, width: cell, height: cell)), with: .color(CatInk.pink)) }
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

/// While music plays the cat stays out of the way, and only peeks round the left edge of the island every 10 seconds:
/// the head slides out from behind it, looks about, blinks, and slips back. Draw this BEHIND the island so the
/// island covers the part that is still hiding.
struct PixelCatPeek: View {
    var cell: CGFloat = 1.5
    private static let head: [String] = [
        "w.......w",
        "wp.....pw",
        "wwwwwwwww",
        "wwewwwewp",
        "wwwwpwwww",
        "wwwwwwwww",
        "pp.....pp",
    ]
    static let cols = 9
    var width: CGFloat { CGFloat(Self.cols) * cell }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.07)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let p = t.truncatingRemainder(dividingBy: 10)            // one peek per 10 seconds
            let v = Self.visible(p)
            let look = p > 1.2 && p < 2.2 ? (Int((p - 1.2) * 4) % 2 == 0 ? 0 : 1) : 0
            let blink = p > 2.0 && p < 2.15
            Canvas { ctx, _ in
                // Pupils glance left, then forward, while the head is out.
                let eyes: Set<Int> = look == 0 ? [2, 6] : [1, 5]
                paint(ctx, Self.head, cell: cell, skip: { c, r in r == 3 && (c == 2 || c == 6) && !eyes.contains(c) }, eyesClosed: blink)
                if look == 1 && !blink {
                    for c in [1, 5] { ctx.fill(Path(CGRect(x: CGFloat(c) * cell, y: 3 * cell, width: cell, height: cell)), with: .color(CatInk.eye)) }
                }
            }
            .frame(width: width, height: 7 * cell)
            .offset(x: -(width - 2 * cell) * v)
            .opacity(v > 0.001 ? 1 : 0)
        }
    }

    /// 0 hidden, 1 fully out: slide out (0.5 s), stay (2 s), slide back (0.5 s).
    private static func visible(_ p: Double) -> CGFloat {
        let x: Double
        if p < 0.5 { x = p / 0.5 } else if p < 2.5 { x = 1 } else if p < 3.0 { x = 1 - (p - 2.5) / 0.5 } else { x = 0 }
        return CGFloat(x * x * (3 - 2 * x))
    }
}
