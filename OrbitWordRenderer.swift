// OrbitWordRenderer.swift — Orbit lyric style
import SwiftUI

struct OrbitWordRenderer {
    var fontDesign: Font.Design = .default       // the reference is SF Pro; use .rounded for SF Pro Rounded
    var activeColor = Color(red: 0.973, green: 0.969, blue: 0.953)   // #F8F7F3 warm white
    var orbitColor = Color(red: 0.86, green: 0.87, blue: 0.91)       // slightly cooler for the ring words
    var glow = true

    func draw(_ pose: OrbitWordPose, height: CGFloat, alphaScale: CGFloat = 1,
              glowFrame: GlowFrame? = nil,
              in context: inout GraphicsContext) {
        let alpha = min(1, pose.opacity * alphaScale)
        guard alpha > 0.01 else { return }
        var c = context
        c.translateBy(x: pose.x, y: pose.y)
        c.rotate(by: .radians(Double(pose.rotation)))
        c.opacity = Double(alpha)

        let weight = WordScaleEngine.weight(forEmFraction: pose.em / height)
        let color = pose.focus > 0.5 ? activeColor : orbitColor
        let font: Font = .system(size: pose.em, weight: weight, design: fontDesign)

        if glow, let gf = glowFrame, pose.focus > 0.05 {
            let compositor = TextGlowCompositor()
            compositor.draw(text: pose.text, font: font, em: pose.em, focus: CGFloat(pose.focus),
                           crisp: color, frame: gf, in: &c)
        } else {
            let text = Text(pose.text).font(font).foregroundColor(color)
            let resolved = c.resolve(text)
            // a very faint shadow keeps small words separate from the rings
            var g = c
            g.addFilter(.shadow(color: .black.opacity(0.35), radius: 1.5, x: 0, y: 0.5))
            g.draw(resolved, at: .zero, anchor: .center)
            if glow && pose.focus > 0.05 {
                var g2 = c
                g2.addFilter(.shadow(color: activeColor.opacity(0.38 * Double(pose.focus)),
                                     radius: pose.em * 0.16, x: 0, y: 0))
                g2.draw(resolved, at: .zero, anchor: .center)
            }
            c.draw(resolved, at: .zero, anchor: .center)
        }
    }
}
