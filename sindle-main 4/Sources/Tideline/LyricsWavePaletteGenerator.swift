// LyricsWavePaletteGenerator.swift — Tideline
// Same colour pipeline as the Orbit glow (so a song has one colour identity everywhere): the artwork is
// analysed once, and this turns the result into lyric + wave colours.
import Foundation

enum LyricsWavePaletteGenerator {
    static func palette(from r: ExtractionResult) -> LyricsWaveColorPalette {
        palette(from: LyricsGlowPaletteGenerator.palette(from: r))
    }

    static func palette(from g: LyricsGlowPalette) -> LyricsWaveColorPalette {
        if g == .neutral { return .neutral }                      // monochrome / missing artwork
        let p = g.primaryGlowColor.lch
        let hue = p.h
        // Keep the lyric text bright enough to read on the dark background, whatever the artwork colour.
        let highlight = OrbitRGB(L: max(0.80, min(0.95, p.L + 0.10)), C: p.C * 0.55, h: hue)
        let lyrics = OrbitRGB(L: max(0.75, min(0.86, p.L + 0.02)), C: p.C, h: hue)
        let surrounding = OrbitRGB(L: max(0.55, p.L - 0.12), C: p.C * 0.85, h: hue)
        let upcoming = OrbitRGB(L: 0.90, C: 0.035, h: hue)       // pale, but tinted by the artwork
        let wave = OrbitRGB(L: p.L, C: max(0.15, p.C), h: hue)
        let waveGlow = OrbitRGB(L: max(0.55, p.L - 0.03), C: min(0.26, p.C * 1.05), h: hue)
        return LyricsWaveColorPalette(
            primaryColor: g.primaryGlowColor, secondaryColor: g.secondaryGlowColor, highlightColor: highlight,
            lyricsColor: lyrics, surroundingLyricsColor: surrounding, upcomingLyricsColor: upcoming,
            waveColor: wave, secondaryWaveColor: g.secondaryGlowColor, lyricsGlowColor: g.outerBloomColor,
            waveGlowColor: waveGlow, ambientColor: g.ambientTintColor)
    }
}
