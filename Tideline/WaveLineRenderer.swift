// WaveLineRenderer.swift — Tideline
// The primary wave: diffuse bloom, tighter glow, sharp coloured line, bright core, and the bead of light.
import SwiftUI

struct WaveLineRenderer {
    var glow = AdaptiveWaveGlowRenderer()

    func draw(engine: LyricsWaveEngine, t: Double, energy: CGFloat, palette pal: LyricsWaveColorPalette,
              beadX: CGFloat, intensity: CGFloat, in ctx: inout GraphicsContext) {
        let s = engine.size.height / 900
        let path = engine.path(trace: 0, t: t, energy: energy)
        let (x0, x1) = (engine.xStart, engine.xEnd)
        let k = Double(intensity)
        glow.stroke(path, xStart: x0, xEnd: x1, color: pal.waveGlowColor, width: 18 * s, blur: 13 * s, opacity: 0.50 * k, in: &ctx)  // bloom
        glow.stroke(path, xStart: x0, xEnd: x1, color: pal.waveGlowColor, width: 7 * s,  blur: 4 * s,  opacity: 0.70 * k, in: &ctx)  // light spill
        glow.stroke(path, xStart: x0, xEnd: x1, color: pal.waveColor,     width: 2.6 * s, blur: 0,     opacity: 0.95, in: &ctx)      // sharp line
        glow.stroke(path, xStart: x0, xEnd: x1, color: pal.highlightColor, width: 1.0 * s, blur: 0,    opacity: 0.85, in: &ctx)      // bright core
        let by = engine.primaryY(atX: beadX, t: t, energy: energy)
        glow.bead(at: CGPoint(x: beadX, y: by), radius: 2.4 * s + 0.4, core: pal.highlightColor, glow: pal.waveGlowColor, in: &ctx)
    }
}
