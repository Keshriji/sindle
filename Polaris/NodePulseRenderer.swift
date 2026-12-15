// NodePulseRenderer.swift — Polaris
// Thin straight edges, tiny node sparkles, and the target marker: a fine ring that gently breathes and now
// and then sends out a faint expanding ripple, with a crosshair and a four-point star on the sung node.
import SwiftUI

struct NodePulseRenderer {

    func drawEdges(_ edges: [ConstellationDrawEdge], palette pal: ConstellationColorPalette, height H: CGFloat,
                   in ctx: inout GraphicsContext) {
        let w = max(1.1, 0.0024 * H)
        // a soft glow under the whole network (one blurred pass)
        var all = Path(); var avg: CGFloat = 0, n: CGFloat = 0
        for e in edges where e.alpha > 0.01 { all.move(to: e.a); all.addLine(to: e.b); avg += e.alpha; n += 1 }
        if n > 0 {
            var g = ctx; g.addFilter(.blur(radius: w * 2.2))
            g.stroke(all, with: .color(pal.primaryLineColor.color.opacity(Double(avg / n) * 0.55)),
                     style: StrokeStyle(lineWidth: w * 2.6, lineCap: .round))
        }
        // crisp lines: network first, then the lines touching the sung word on top
        for e in edges where !e.selected && e.alpha > 0.01 {
            var p = Path(); p.move(to: e.a); p.addLine(to: e.b)
            ctx.stroke(p, with: .color(pal.primaryLineColor.color.opacity(Double(e.alpha))),
                       style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
        for e in edges where e.selected && e.alpha > 0.01 {
            var p = Path(); p.move(to: e.a); p.addLine(to: e.b)
            var g = ctx; g.addFilter(.blur(radius: w * 2))
            g.stroke(p, with: .color(pal.secondaryLineColor.color.opacity(Double(e.alpha) * 0.6)),
                     style: StrokeStyle(lineWidth: w * 3, lineCap: .round))
            ctx.stroke(p, with: .color(pal.secondaryLineColor.color.opacity(Double(min(1, e.alpha + 0.1)))),
                       style: StrokeStyle(lineWidth: w * 1.15, lineCap: .round))
        }
    }

    /// Four-point sparkle with concave sides.
    private func sparkle(at c: CGPoint, radius r: CGFloat) -> Path {
        var p = Path(); let k = r * 0.16
        p.move(to: CGPoint(x: c.x + r, y: c.y))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        p.closeSubpath()
        return p
    }

    func drawNodes(_ nodes: [ConstellationDrawNode], palette pal: ConstellationColorPalette, height H: CGFloat,
                   in ctx: inout GraphicsContext) {
        // soft halo for all nodes in one blurred pass, then the crisp sparkles
        var halo = Path()
        for n in nodes where n.alpha > 0.05 { halo.addPath(sparkle(at: n.position, radius: (0.014 + 0.012 * n.activeness) * H)) }
        var g = ctx; g.addFilter(.blur(radius: 0.006 * H)); g.opacity = 0.55
        g.fill(halo, with: .color(pal.glowColor.color))
        for n in nodes where n.alpha > 0.01 {
            let r = (0.0095 + 0.010 * n.activeness) * H
            var c = ctx
            c.opacity = Double(n.alpha)
            c.fill(sparkle(at: n.position, radius: r), with: .color(pal.nodeColor.color))
        }
    }

    /// Ring, ripple, crosshair and star. `t` is wall-clock seconds, used only for the gentle pulse.
    func drawMarkers(_ nodes: [ConstellationDrawNode], palette pal: ConstellationColorPalette, height H: CGFloat,
                     time t: Double, in ctx: inout GraphicsContext) {
        let s = max(0.6, H / 900)
        let breathe = 1 + 0.06 * CGFloat(sin(t * 2 * .pi / 1.7))
        let phase = t.truncatingRemainder(dividingBy: 3.4) / 1.2            // an occasional ripple
        for n in nodes where n.ring > 0.02 && n.alpha > 0.01 {
            let a = n.activeness
            let radius = OrbitMath.lerp(0.020 * H, 0.050 * H, a) * (a > 0.3 ? breathe : 1)
            let op = Double(n.alpha * n.ring)
            var c = ctx
            c.opacity = op
            let ring = Path(ellipseIn: CGRect(x: n.position.x - radius, y: n.position.y - radius, width: radius * 2, height: radius * 2))
            c.stroke(ring, with: .color(pal.ringColor.color), style: StrokeStyle(lineWidth: max(1.2, 0.0024 * H)))

            guard a > 0.05 else { continue }
            // ripple
            if phase < 1 {
                let rr = radius * (1 + 0.9 * CGFloat(phase))
                var rp = ctx; rp.opacity = op * Double(a) * 0.35 * (1 - phase)
                rp.stroke(Path(ellipseIn: CGRect(x: n.position.x - rr, y: n.position.y - rr, width: rr * 2, height: rr * 2)),
                          with: .color(pal.ringColor.color), style: StrokeStyle(lineWidth: 0.8 * s))
            }
            // crosshair: faint long lines through the node
            var ch = Path()
            let lx = 0.115 * H * a, ly = 0.115 * H * a
            ch.move(to: CGPoint(x: n.position.x - lx, y: n.position.y)); ch.addLine(to: CGPoint(x: n.position.x + lx, y: n.position.y))
            ch.move(to: CGPoint(x: n.position.x, y: n.position.y - ly)); ch.addLine(to: CGPoint(x: n.position.x, y: n.position.y + ly))
            var cc = ctx; cc.opacity = op * 0.5
            cc.stroke(ch, with: .color(pal.ringColor.color), style: StrokeStyle(lineWidth: 0.7 * s))
            // star with a soft halo
            let starR = (0.024 * H) * a * breathe
            var halo = ctx; halo.opacity = op * 0.8
            halo.addFilter(.blur(radius: starR * 0.9))
            halo.fill(sparkle(at: n.position, radius: starR * 1.5), with: .color(pal.glowColor.color))
            var st = ctx; st.opacity = op
            st.fill(sparkle(at: n.position, radius: starR), with: .color(pal.highlightColor.color))
        }
    }
}
