// AdaptiveLyricsGlowRenderer.swift — Tideline
// One word, in the album's colours. The word being sung gets four layers (back to front):
// secondary ambient light, outer bloom, inner glow, then sharp type filled top-to-bottom from the
// highlight to the lyric colour. Sung words keep a faint glow; upcoming words are plain.
import SwiftUI

struct AdaptiveLyricsGlowRenderer {
    var fontDesign: Font.Design = .default

    private func roleColor(_ d: CGFloat, _ pal: LyricsWaveColorPalette) -> OrbitRGB {
        let base = d < 0 ? pal.surroundingLyricsColor : pal.upcomingLyricsColor
        let a = Double(max(0, 1 - abs(d)))
        return a > 0.001 ? OKColor.mix(base, pal.lyricsColor, min(1, a * 1.15)) : base
    }

    func draw(_ pose: WaveWordPose, height: CGFloat, palette pal: LyricsWaveColorPalette,
              intensity: CGFloat, alphaScale: CGFloat = 1, glowEnabled: Bool = true,
              in context: inout GraphicsContext) {
        let alpha = min(1, pose.opacity * alphaScale)
        guard alpha > 0.01 else { return }
        var c = context
        c.translateBy(x: pose.x, y: pose.y)
        c.rotate(by: .radians(Double(pose.rotation)))
        c.opacity = Double(alpha)

        let weight = WordScaleEngine.weight(forEmFraction: pose.em / height)
        let font = Font.system(size: pose.em, weight: weight, design: fontDesign)
        let active = max(0, 1 - abs(pose.offset))
        let color = roleColor(pose.offset, pal)
        let base = c.opacity

        func layer(_ rgb: OrbitRGB, blur: CGFloat, opacity: Double, passes: Int = 1) {
            guard opacity > 0.004 else { return }
            var g = c
            g.opacity = base * min(1, opacity)
            g.addFilter(.blur(radius: blur))
            let r = g.resolve(Text(pose.text).font(font).foregroundColor(rgb.color))
            for _ in 0..<passes { g.draw(r, at: .zero, anchor: .center) }
        }

        if glowEnabled {
            let k = Double(intensity)
            let sungGlow = pose.offset < 0 ? 0.22 * max(0, 1 - (-pose.offset - 1) / 3) : 0
            let g = Double(active) + sungGlow * (1 - Double(active))
            layer(pal.secondaryColor,   blur: pose.em * 0.90, opacity: 0.26 * k * Double(active))        // ambient light
            layer(pal.lyricsGlowColor,  blur: pose.em * 0.40, opacity: 0.85 * k * g, passes: 2)           // outer bloom
            layer(pal.primaryColor,     blur: pose.em * 0.08, opacity: 0.70 * k * Double(active))         // inner glow
        }

        // Sharp type
        let text = Text(pose.text).font(font)
        let styled: Text
        if active > 0.5 {
            styled = text.foregroundStyle(LinearGradient(colors: [pal.highlightColor.color, color.color],
                                                         startPoint: .top, endPoint: .bottom))
        } else {
            styled = text.foregroundColor(color.color)
        }
        c.draw(c.resolve(styled), at: .zero, anchor: .center)
    }
}
