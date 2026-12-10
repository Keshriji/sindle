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

typealias Ink = (Character) -> Color?

private func catInk(closed: Bool) -> Ink {
    { ch in
        switch ch {
        case "w": return CatInk.fur
        case "s": return CatInk.shade
        case "p": return CatInk.pink
        case "e": return closed ? CatInk.shade : CatInk.eye
        case "c": return CatInk.eye.opacity(0.7)
        case "b": return closed ? CatInk.shade : CatInk.blue
        case "k": return CatInk.whisker
        default:  return nil
        }
    }
}

/// Draws a character grid with the given colours.
private func paint(_ ctx: GraphicsContext, _ rows: [String], cell: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0,
                   skip: (Int, Int) -> Bool = { _, _ in false }, ink: Ink) {
    for (r, line) in rows.enumerated() {
        for (c, ch) in line.enumerated() where !skip(c, r) {
            if let color = ink(ch) {
                ctx.fill(Path(CGRect(x: dx + CGFloat(c) * cell, y: dy + CGFloat(r) * cell, width: cell, height: cell)), with: .color(color))
            }
        }
    }
}

/// Where a pacing pet is: it walks to the far end, rests, walks back, rests.
private func pace(_ t: Double, travel: CGFloat, speed: Double = 5) -> (x: CGFloat, forward: Bool, moving: Bool) {
    let span = max(Double(travel), 1)
    let leg = span / speed + 0.8
    let u = t.truncatingRemainder(dividingBy: leg * 2)
    let forward = u < leg
    let local = forward ? u : u - leg
    let moving = local < span / speed
    let along = moving ? local * speed : span
    return (CGFloat(forward ? along : span - along), forward, moving)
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
        paint(ctx, Self.sleeping, cell: cell, dy: breathe, ink: catInk(closed: false))
    }

    private func drawWalking(_ ctx: GraphicsContext, _ t: Double, _ size: CGSize) {
        let p = pace(t, travel: travel)
        let x = p.x, moving = p.moving
        let step = moving ? Int(t * 5) % 2 : 0
        let blink = t.truncatingRemainder(dividingBy: 3.7) < 0.15
        let tail = Int(t * 3) % Self.tails.count

        var c = ctx
        if !p.forward {                                        // heading back: mirror the cat
            c.translateBy(x: 2 * x + width, y: 0)
            c.scaleBy(x: -1, y: 1)
        }
        let bob: CGFloat = moving && step == 1 ? -cell * 0.5 : 0
        paint(c, Self.walking, cell: cell, dx: x, dy: bob, ink: catInk(closed: blink))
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

// MARK: - Bears (original pixel designs: a brown bear, a panda and a polar bear)

enum BearKind: Int, CaseIterable { case brown, panda, polar }

private struct BearPalette {
    var fur: Color, muzzle: Color, ear: Color, eye: Color, nose: Color, leg: Color, paw: Color
    var patch: Color, band: Color
    static func of(_ k: BearKind) -> BearPalette {
        switch k {
        case .brown:
            let fur = Color(red: 0.66, green: 0.43, blue: 0.26)
            return BearPalette(fur: fur, muzzle: Color(red: 0.87, green: 0.69, blue: 0.51), ear: Color(red: 0.55, green: 0.35, blue: 0.20),
                               eye: CatInk.eye, nose: Color(red: 0.10, green: 0.08, blue: 0.08), leg: fur,
                               paw: Color(red: 0.45, green: 0.28, blue: 0.17), patch: fur, band: fur)
        case .panda:
            let white = Color(red: 0.97, green: 0.97, blue: 0.97), black = Color(red: 0.17, green: 0.17, blue: 0.19)
            return BearPalette(fur: white, muzzle: white, ear: black, eye: .white, nose: Color(red: 0.08, green: 0.08, blue: 0.09), leg: black,
                               paw: Color(red: 0.30, green: 0.30, blue: 0.33), patch: black, band: black)
        case .polar:
            let fur = Color(red: 0.97, green: 0.97, blue: 0.95)
            return BearPalette(fur: fur, muzzle: Color(red: 0.90, green: 0.92, blue: 0.93), ear: Color(red: 0.84, green: 0.87, blue: 0.88),
                               eye: CatInk.eye, nose: Color(red: 0.12, green: 0.12, blue: 0.14), leg: fur,
                               paw: Color(red: 0.80, green: 0.78, blue: 0.72), patch: fur, band: fur)
        }
    }
    func ink(closed: Bool) -> Ink {
        { ch in
            switch ch {
            case "o": return fur
            case "m": return muzzle
            case "n": return nose
            case "e": return closed ? patch : eye
            case "c": return eye.opacity(0.7)
            case "r": return ear
            case "x": return patch
            case "b": return band
            default:  return nil
            }
        }
    }
}

private enum BearArt {
    // Side view, facing right. 12 x 6, legs are drawn separately.
    static let walking: [String] = [
        ".......rr...",
        "......ooxxoo",
        ".oooooooxeom",
        ".ooooooooomn",
        ".oooobbbbbo.",
        ".oooobbbbbo.",
    ]
    // Curled up asleep.
    static let sleeping: [String] = [
        "........rr..",
        ".ooooooooooo",
        ".oooooooocoo",
        ".ooooooooomn",
        ".oooooooooo.",
        "..oooooooooo",
        "..ooooooooo.",
    ]
    // Peeking face, 15 x 11.
    static let head: [String] = [
        ".rrr.......rrr.",
        ".rrrooooooorrr.",
        ".ooooooooooooo.",
        "ooooooooooooooo",
        "oooxxoooooxxooo",
        "oooxeooooooexoo",
        "ooooommmmmooooo",
        "ooooommnmmooooo",
        "ooooommmmmooooo",
        "ooooooooooooooo",
        ".ooooooooooooo.",
    ]
}

/// One bear, drawn at (x, y). `legs` nil = no legs (a bear standing on another bear); otherwise the step phase.
private func drawBear(_ ctx: GraphicsContext, _ kind: BearKind, x: CGFloat, y: CGFloat, cell: CGFloat,
                      legs: (moving: Bool, step: Int)?, blink: Bool) {
    let pal = BearPalette.of(kind)
    paint(ctx, BearArt.walking, cell: cell, dx: x, dy: y, ink: pal.ink(closed: blink))
    ctx.fill(Path(CGRect(x: x, y: y + 3 * cell, width: cell, height: 2 * cell)), with: .color(pal.fur))    // stub tail
    guard let legs else { return }
    for (i, col) in [2, 4, 8, 10].enumerated() {
        let lifted = legs.moving && ((i == 1 || i == 2) == (legs.step == 0))
        let lx = x + CGFloat(col) * cell
        ctx.fill(Path(CGRect(x: lx, y: y + 6 * cell, width: cell, height: cell)), with: .color(lifted ? pal.paw : pal.leg))
        if !lifted { ctx.fill(Path(CGRect(x: lx, y: y + 7 * cell, width: cell, height: cell)), with: .color(pal.paw)) }
    }
}

/// A single bear: asleep, or pacing about.
struct PixelBear: View {
    var kind: BearKind
    var mode: CatMode
    var cell: CGFloat = 1.5
    var travel: CGFloat = 8
    var width: CGFloat { 12 * cell }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, _ in
                if mode == .sleep {
                    let pal = BearPalette.of(kind)
                    let breathe = (CGFloat(sin(t * 1.6)) * 0.5).rounded() * cell * 0.5
                    paint(ctx, BearArt.sleeping, cell: cell, dy: breathe, ink: pal.ink(closed: false))
                } else {
                    let p = pace(t, travel: travel)
                    var c = ctx
                    if !p.forward { c.translateBy(x: 2 * p.x + width, y: 0); c.scaleBy(x: -1, y: 1) }
                    let step = p.moving ? Int(t * 5) % 2 : 0
                    drawBear(c, kind, x: p.x, y: p.moving && step == 1 ? -cell * 0.5 : 0, cell: cell,
                             legs: (p.moving, step), blink: t.truncatingRemainder(dividingBy: 3.7) < 0.15)
                }
            }
            .frame(width: width + (mode == .walk ? travel : 0), height: (mode == .walk ? 8 : 7) * cell)
        }
    }
}

/// All three bears: the brown bear on top of the panda on top of the polar bear, walking along as one tower.
/// Drawn at 1 pt per cell so the tower (18 rows) fits the island.
struct PixelBearStack: View {
    var mode: CatMode
    var travel: CGFloat = 12
    private let cell: CGFloat = 1
    var width: CGFloat { 12 * cell }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let asleep = mode == .sleep
                let p = asleep ? (x: CGFloat(0), forward: true, moving: false) : pace(t, travel: travel, speed: 4)
                var c = ctx
                if !p.forward { c.translateBy(x: 2 * p.x + width, y: 0); c.scaleBy(x: -1, y: 1) }
                let step = p.moving ? Int(t * 4) % 2 : 0
                let blink = asleep || t.truncatingRemainder(dividingBy: 3.7) < 0.15
                let base = size.height - 8 * cell                       // top of the bottom bear
                drawBear(c, .polar, x: p.x, y: base, cell: cell, legs: (p.moving, step), blink: blink)
                drawBear(c, .panda, x: p.x, y: base - 5 * cell + (step == 1 ? -cell : 0), cell: cell, legs: nil, blink: blink)
                drawBear(c, .brown, x: p.x, y: base - 10 * cell + (step == 1 ? -cell : 0), cell: cell, legs: nil, blink: blink)
            }
            .frame(width: width + (mode == .walk ? travel : 0), height: 19 * cell)
        }
    }
}

/// The chosen pet: 0 cat, 1 brown bear, 2 panda, 3 polar bear, 4 all three stacked.
struct PetView: View {
    var choice: Int
    var mode: CatMode
    var travel: CGFloat
    var body: some View {
        switch choice {
        case 1: PixelBear(kind: .brown, mode: mode, travel: travel)
        case 2: PixelBear(kind: .panda, mode: mode, travel: travel)
        case 3: PixelBear(kind: .polar, mode: mode, travel: travel)
        case 4: PixelBearStack(mode: mode, travel: mode == .sleep ? 0 : travel + 4)
        case 5: GokuPet(mode: mode)
        default: PixelCat(mode: mode, cell: 1.5, travel: travel)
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
    var pet = 0                 // 0 cat, 1 brown, 2 panda, 3 polar, 4 all three (they take turns)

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
        // Which animal is peeking this time (the three bears take turns).
        let n = Int(Date().timeIntervalSinceReferenceDate / 10)
        let bear: BearKind? = pet == 0 ? nil : (pet == 4 ? BearKind(rawValue: n % 3) : BearKind(rawValue: pet - 1))
        let pal = bear.map { BearPalette.of($0) }
        let pawFur = pal?.leg ?? CatInk.fur, pawTip = pal?.paw ?? CatInk.pink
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
            if pet == 5 {                                // the artwork itself, not pixels
                let t = Date().timeIntervalSinceReferenceDate
                var art = c
                if side == .right {                      // the whole window is mirrored for the right edge: flip the picture back
                    art.translateBy(x: o.x + hw / 2, y: 0); art.scaleBy(x: -1, y: 1); art.translateBy(x: -(o.x + hw / 2), y: 0)
                }
                Aura.draw(art, image: GokuArt.wide, rect: CGRect(x: o.x, y: o.y, width: hw, height: hh), t: t, intensity: 1, circle: false)
                return
            }
            let face = bear == nil ? Self.head : BearArt.head
            paint(c, face, cell: cell, dx: o.x, dy: o.y,
                  skip: { col, row in glance && row == 5 && (col == 4 || col == 10) },
                  ink: pal?.ink(closed: blink) ?? catInk(closed: blink))
            if glance && !blink {                       // the pupils slide outwards
                let under = pal?.patch ?? CatInk.blue, pupil = pal?.eye ?? CatInk.eye
                for (col, ink) in [(4, under), (10, under), (3, pupil), (11, pupil)] {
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
                    rect(o.x + hw, o.y + CGFloat(row) * cell, pawFur)
                    rect(o.x + hw + cell, o.y + CGFloat(row) * cell, pawFur)
                    rect(o.x + hw + 2 * cell, o.y + CGFloat(row) * cell, pawTip)
                }
            case .bottom:
                for col in [3, 4, 10, 11] {
                    rect(o.x + CGFloat(col) * cell, o.y - 3 * cell, pawTip)
                    rect(o.x + CGFloat(col) * cell, o.y - 2 * cell, pawFur)
                    rect(o.x + CGFloat(col) * cell, o.y - cell, pawFur)
                }
            case .top:
                for col in [3, 4, 10, 11] {
                    rect(o.x + CGFloat(col) * cell, o.y + hh, pawFur)
                    rect(o.x + CGFloat(col) * cell, o.y + hh + cell, pawFur)
                    rect(o.x + CGFloat(col) * cell, o.y + hh + 2 * cell, pawTip)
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
