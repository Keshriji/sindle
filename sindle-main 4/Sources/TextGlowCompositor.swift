// TextGlowCompositor.swift — Orbit glow
// Four layers, back to front: secondary ambient bloom, outer bloom, inner glow, crisp text.
// Blurs run on the GPU through SwiftUI's Canvas filters; only the word being sung gets them.
import SwiftUI

struct TextGlowCompositor {
    /// `c` is already translated to the word's centre, rotated, and carries the word's opacity.
    func draw(text: String, font: Font, em: CGFloat, focus: CGFloat, crisp: Color,
              frame gf: GlowFrame, in c: inout GraphicsContext) {
        let pal = gf.palette
        let k = Double(gf.strength * focus)
        let baseOpacity = c.opacity
        let bloom = gf.bloomScale

        func layer(_ rgb: OrbitRGB, blur: CGFloat, opacity: Double, passes: Int = 1) {
            guard opacity > 0.003 else { return }
            var g = c
            g.opacity = baseOpacity * min(1, opacity)
            g.addFilter(.blur(radius: blur))
            let resolved = g.resolve(Text(text).font(font).foregroundColor(rgb.color))
            for _ in 0..<passes { g.draw(resolved, at: .zero, anchor: .center) }
        }

        layer(pal.secondaryGlowColor, blur: em * 0.95 * bloom, opacity: 0.30 * k)            // depth, barely visible
        layer(pal.outerBloomColor,    blur: em * 0.42 * bloom, opacity: 0.85 * k, passes: 2) // the light the word gives off
        layer(pal.innerGlowColor,     blur: em * 0.09,         opacity: 0.75 * k)            // tight halo, edges stay sharp

        let resolved = c.resolve(Text(text).font(font).foregroundColor(crisp))
        c.draw(resolved, at: .zero, anchor: .center)
    }
}
