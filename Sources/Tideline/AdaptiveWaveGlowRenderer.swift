// AdaptiveWaveGlowRenderer.swift — Tideline
// Strokes a wave path in one layer: colour, width, blur and opacity, tapering to nothing at both ends.
import SwiftUI

struct AdaptiveWaveGlowRenderer {
    func stroke(_ path: Path, xStart: CGFloat, xEnd: CGFloat, color: OrbitRGB, width: CGFloat,
                blur: CGFloat, opacity: Double, in ctx: inout GraphicsContext) {
        guard opacity > 0.003 else { return }
        var g = ctx
        if blur > 0 { g.addFilter(.blur(radius: blur)) }
        let c = color.color
        let grad = Gradient(stops: [.init(color: c.opacity(0), location: 0),
                                    .init(color: c.opacity(opacity), location: 0.14),
                                    .init(color: c.opacity(opacity), location: 0.86),
                                    .init(color: c.opacity(0), location: 1)])
        g.stroke(path, with: .linearGradient(grad, startPoint: CGPoint(x: xStart, y: 0), endPoint: CGPoint(x: xEnd, y: 0)),
                 style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    /// A small bright bead of light with a soft halo.
    func bead(at p: CGPoint, radius r: CGFloat, core: OrbitRGB, glow: OrbitRGB, in ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(.blur(radius: r * 2.6))
        g.fill(Path(ellipseIn: CGRect(x: p.x - r * 2.2, y: p.y - r * 2.2, width: r * 4.4, height: r * 4.4)),
               with: .color(glow.color.opacity(0.75)))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(core.color))
    }
}
