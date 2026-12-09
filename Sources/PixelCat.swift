import SwiftUI

/// What the cat is doing in the closed island.
enum CatMode { case sleep, walk }

private enum CatInk {
    static let fur   = Color(red: 0.98, green: 0.98, blue: 1.0)
    static let pink  = Color(red: 1.0, green: 0.55, blue: 0.68)
    static let eye   = Color(red: 0.10, green: 0.09, blue: 0.14)
    static let shade = Color(red: 0.84, green: 0.86, blue: 0.92)
    static let blue  = Color(red: 0.50, green: 0.76, blue: 0.97)
    static let whisker = Color(red: 0.78, green: 0.80, blue: 0.88)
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
            case "b": color = eyesClosed ? CatInk.shade : CatInk.blue
            case "k": color = CatInk.whisker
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
        "........wwwbw",
        ".wwwwwwwwpwwp",
        ".wwwwwwwwwww.",
        ".wwwwwwwwwww.",
        ".wsssssssss..",
    ]
    private static let tails: [[(Int, Int)]] = [
        [(0, 5), (0, 4), (0, 3), (0, 2), (0, 1), (1, 0)],
        [(0, 5), (0, 4), (0, 3), (0, 2), (1, 1), (1, 0)],
        [(0, 5), (0, 4), (0, 3), (1, 2), (1, 1), (2, 1)],
        [(0, 5), (0, 4), (0, 3), (0, 2), (1, 1), (2, 0)],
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

enum PeekSide { case left, right, top, bottom }

/// While music plays the cat stays out of the way. Every 10 seconds its head slides out from behind an edge of the
/// island with its paws gripping the edge, looks about, blinks, and slips back. The edge changes each time: left,
/// bottom, right, bottom. (The top edge is added when the island floats: attached, it touches the top of the screen,
/// so there is no room above it.) Put this as an overlay on the island, same size as the island.
struct PixelCatPeek: View {
    var cell: CGFloat = 1.5
    var floating = false

    // A round white kitten face: pointed ears with pink insides, big blue eyes, pink nose, whiskers.
    private static let head: [String] = [
        ".ww.........ww.",
        ".wpw.......wpw.",
        ".wwwwwwwwwwwww.",
        "wwwwwwwwwwwwwww",
        "wwwbbwwwwwwbbww",
        "wwwbewwwwwwebww",
        "wwwwwwwwwwwwwww",
        "kkwwwwwpwwwwwkk",
        "wwwwwwkwkwwwwww",
        "wwwwwwwwwwwwwww",
        ".wwwwwwwwwwwww.",
    ]
    static let cols = 15

    var body: some View {
        GeometryReader { geo in
            TimelineView(.periodic(from: .now, by: 0.07)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                let n = Int(t / 10)
                let p = t.truncatingRemainder(dividingBy: 10)               // one peek every 10 seconds
                let v = Self.visible(p)
                let sides: [PeekSide] = floating ? [.left, .top, .right, .bottom] : [.left, .bottom, .right, .bottom]
                if v > 0.001 { cat(sides[n % sides.count], p, v, geo.size) }
            }
        }
        .allowsHitTesting(false)
    }

    private func cat(_ side: PeekSide, _ p: Double, _ v: CGFloat, _ size: CGSize) -> some View {
        let hw = CGFloat(Self.cols) * cell, hh = CGFloat(Self.head.count) * cell, pd = 3 * cell
        let horizontal = side == .left || side == .right
        let win = horizontal ? CGSize(width: hw + pd, height: hh) : CGSize(width: hw, height: hh + pd)
        let center: CGPoint
        switch side {
        case .left:   center = CGPoint(x: (pd - hw) / 2, y: size.height / 2)
        case .right:  center = CGPoint(x: size.width + (hw - pd) / 2, y: size.height / 2)
        case .bottom: center = CGPoint(x: size.width * 0.28, y: size.height + (hh - pd) / 2)
        case .top:    center = CGPoint(x: size.width * 0.28, y: (pd - hh) / 2)
        }
        let glance = p > 1.1 && p < 2.1 ? (Int((p - 1.1) * 4) % 2 == 1) : false     // looks aside, then back
        let blink = p > 2.0 && p < 2.15
        return Canvas { ctx, sz in
            var c = ctx
            if side == .right { c.translateBy(x: sz.width, y: 0); c.scaleBy(x: -1, y: 1) }
            let o: CGPoint
            switch side {
            case .left, .right: o = CGPoint(x: (hw + pd) * (1 - v), y: 0)
            case .bottom:       o = CGPoint(x: 0, y: -hh + (hh + pd) * v)
            case .top:          o = CGPoint(x: 0, y: (hh + pd) * (1 - v))
            }
            paint(c, Self.head, cell: cell, dx: o.x, dy: o.y,
                  skip: { col, row in glance && row == 5 && (col == 4 || col == 10) }, eyesClosed: blink)
            if glance && !blink {                       // the pupils slide outwards
                for (col, ink) in [(4, CatInk.blue), (10, CatInk.blue), (3, CatInk.eye), (11, CatInk.eye)] {
                    c.fill(Path(CGRect(x: o.x + CGFloat(col) * cell, y: o.y + 5 * cell, width: cell, height: cell)), with: .color(ink))
                }
            }
            // Paws on the edge.
            func rect(_ x: CGFloat, _ y: CGFloat, _ ink: Color) {
                c.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(ink))
            }
            switch side {
            case .left, .right:
                for row in [6, 8] {
                    rect(o.x + hw, o.y + CGFloat(row) * cell, CatInk.fur)
                    rect(o.x + hw + cell, o.y + CGFloat(row) * cell, CatInk.fur)
                    rect(o.x + hw + 2 * cell, o.y + CGFloat(row) * cell, CatInk.pink)
                }
            case .bottom:
                for col in [3, 4, 10, 11] {
                    rect(o.x + CGFloat(col) * cell, o.y - 3 * cell, CatInk.pink)
                    rect(o.x + CGFloat(col) * cell, o.y - 2 * cell, CatInk.fur)
                    rect(o.x + CGFloat(col) * cell, o.y - cell, CatInk.fur)
                }
            case .top:
                for col in [3, 4, 10, 11] {
                    rect(o.x + CGFloat(col) * cell, o.y + hh, CatInk.fur)
                    rect(o.x + CGFloat(col) * cell, o.y + hh + cell, CatInk.fur)
                    rect(o.x + CGFloat(col) * cell, o.y + hh + 2 * cell, CatInk.pink)
                }
            }
        }
        .frame(width: win.width, height: win.height)
        .position(center)
    }

    /// 0 hidden, 1 fully out: slide out (0.5 s), stay (2 s), slide back (0.5 s).
    private static func visible(_ p: Double) -> CGFloat {
        let x: Double
        if p < 0.5 { x = p / 0.5 } else if p < 2.5 { x = 1 } else if p < 3.0 { x = 1 - (p - 2.5) / 0.5 } else { x = 0 }
        return CGFloat(x * x * (3 - 2 * x))
    }
}
