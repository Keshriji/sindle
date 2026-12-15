// ActiveLyricRenderer.swift — Polaris
// Small labels beside their nodes, and the large glowing active word. Both read the same palette.
// The word is always drawn as ONE unit exactly as supplied (hyphens, punctuation and elongations intact).
import SwiftUI

struct ActiveLyricRenderer {
    var fontDesign: Font.Design = .default
    var glow = true

    func draw(_ labels: [LyricNodeLabel], palette pal: ConstellationColorPalette, height H: CGFloat,
              in ctx: inout GraphicsContext) {
        // small first, the most active word last (on top)
        for l in labels.sorted(by: { $0.activeness < $1.activeness }) where l.opacity > 0.01 {
            drawOne(l, pal, H, &ctx)
        }
    }

    private func drawOne(_ l: LyricNodeLabel, _ pal: ConstellationColorPalette, _ H: CGFloat, _ ctx: inout GraphicsContext) {
        var c = ctx
        c.translateBy(x: l.center.x, y: l.center.y)
        c.opacity = Double(min(1, l.opacity))
        let a = Double(l.activeness)
        let weight: Font.Weight = a > 0.5 ? .heavy : .bold
        let font = Font.system(size: l.em, weight: weight, design: fontDesign)
        let base = c.opacity

        if glow && a > 0.04 {
            func layer(_ rgb: OrbitRGB, blur: CGFloat, opacity: Double, passes: Int = 1) {
                var g = c
                g.opacity = base * min(1, opacity)
                g.addFilter(.blur(radius: blur))
                let r = g.resolve(Text(l.text).font(font).foregroundColor(rgb.color))
                for _ in 0..<passes { g.draw(r, at: .zero, anchor: .center) }
            }
            layer(pal.secondaryLineColor, blur: l.em * 0.90, opacity: 0.22 * a)            // ambient light
            layer(pal.glowColor,          blur: l.em * 0.38, opacity: 0.80 * a, passes: 2)  // outer bloom
            layer(pal.primaryLineColor,   blur: l.em * 0.07, opacity: 0.60 * a)            // tight inner glow
        }

        let color = OKColor.mix(pal.labelColor, pal.activeLyricColor, a)
        let text = Text(l.text).font(font)
        let styled: Text = a > 0.5
            ? text.foregroundStyle(LinearGradient(colors: [pal.highlightColor.color, color.color], startPoint: .top, endPoint: .bottom))
            : text.foregroundColor(color.color)
        c.draw(c.resolve(styled), at: .zero, anchor: .center)
    }
}
