// ActiveLyricsRenderer.swift — Tideline
// Draws every word of a frame, farthest from the sung word first so the sung word is always on top.
import SwiftUI

struct ActiveLyricsRenderer {
    var words = AdaptiveLyricsGlowRenderer()

    func draw(_ poses: [WaveWordPose], height: CGFloat, palette: LyricsWaveColorPalette, intensity: CGFloat,
              alphaScale: CGFloat = 1, glow: Bool = true, in ctx: inout GraphicsContext) {
        for pose in poses.sorted(by: { abs($0.offset) > abs($1.offset) }) {
            words.draw(pose, height: height, palette: palette, intensity: intensity,
                       alphaScale: alphaScale, glowEnabled: glow, in: &ctx)
        }
    }
}
