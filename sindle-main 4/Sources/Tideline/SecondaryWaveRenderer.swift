// SecondaryWaveRenderer.swift — Tideline
// Three thin traces that drift across the primary wave, in the artwork's secondary colour and wave colour.
import SwiftUI

struct SecondaryWaveRenderer {
    var glow = AdaptiveWaveGlowRenderer()

    func draw(engine: LyricsWaveEngine, t: Double, energy: CGFloat, palette pal: LyricsWaveColorPalette,
              intensity: CGFloat, in ctx: inout GraphicsContext) {
        let s = engine.size.height / 900
        let k = Double(intensity)
        let look: [(OrbitRGB, Double)] = [(pal.secondaryWaveColor, 0.50), (pal.waveColor, 0.34), (pal.secondaryWaveColor, 0.26)]
        for (i, l) in look.enumerated() {
            let path = engine.path(trace: i + 1, t: t, energy: energy)
            glow.stroke(path, xStart: engine.xStart, xEnd: engine.xEnd, color: l.0, width: 5 * s, blur: 4 * s, opacity: l.1 * 0.45 * k, in: &ctx)
            glow.stroke(path, xStart: engine.xStart, xEnd: engine.xEnd, color: l.0, width: 1.1 * s, blur: 0.4, opacity: l.1, in: &ctx)
        }
    }
}
