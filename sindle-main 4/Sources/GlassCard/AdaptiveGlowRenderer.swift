// AdaptiveGlowRenderer.swift — Glass card experience
// Colour for everything that glows here (click ripple, the bright-blur transition, soft reflections) comes
// from the same album palette as the constellation lyrics. Nothing is a fixed accent colour.
import SwiftUI

struct AdaptiveGlowRenderer {
    let palette: ConstellationColorPalette

    /// Ripple / reflection tint: mostly white with a little of the album's glow, so glass stays neutral.
    var rippleColor: Color { OrbitRGB.lerp(OrbitRGB(1, 1, 1), palette.glowColor, 0.28).color }
    /// Active toggles (shuffle / repeat on).
    var accentColor: Color { palette.highlightColor.color }
}

/// The bloom used by the bright-blur transition: a soft, colour-derived light that swells from the middle.
/// Capped so it never turns into a white flash.
struct AdaptiveGlowOverlay: View {
    let palette: ConstellationColorPalette
    var amount: CGFloat                 // 0…1

    var body: some View {
        GeometryReader { geo in
            let r = max(geo.size.width, geo.size.height)
            ZStack {
                RadialGradient(colors: [palette.glowColor.color.opacity(0.50 * Double(amount)),
                                        palette.primaryLineColor.color.opacity(0.18 * Double(amount)),
                                        .clear],
                               center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: r * 0.62)
                RadialGradient(colors: [Color.white.opacity(0.10 * Double(amount)), .clear],
                               center: UnitPoint(x: 0.5, y: 0.40), startRadius: 0, endRadius: r * 0.30)
            }
            .blendMode(.screen)
        }
        .allowsHitTesting(false)
    }
}
