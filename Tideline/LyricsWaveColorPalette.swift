// LyricsWaveColorPalette.swift — Tideline
// One palette drives BOTH the lyrics and the waveform. Every value is generated from the album artwork.
import SwiftUI

struct LyricsWaveColorPalette: Equatable, BlendablePalette {
    var primaryColor: OrbitRGB
    var secondaryColor: OrbitRGB
    var highlightColor: OrbitRGB            // lighter, same colour family (letter centres, wave core)
    var lyricsColor: OrbitRGB               // the word being sung
    var surroundingLyricsColor: OrbitRGB    // words already sung: dimmer primary
    var upcomingLyricsColor: OrbitRGB       // words still to come: pale, tinted by the artwork
    var waveColor: OrbitRGB
    var secondaryWaveColor: OrbitRGB
    var lyricsGlowColor: OrbitRGB
    var waveGlowColor: OrbitRGB
    var ambientColor: OrbitRGB

    /// Only used for monochrome / missing artwork, and before the first track: soft white and silver.
    static let neutral = LyricsWaveColorPalette(
        primaryColor: OrbitRGB(0.92, 0.93, 0.96), secondaryColor: OrbitRGB(0.70, 0.73, 0.80),
        highlightColor: OrbitRGB(0.98, 0.98, 1.00), lyricsColor: OrbitRGB(0.95, 0.95, 0.97),
        surroundingLyricsColor: OrbitRGB(0.68, 0.70, 0.76), upcomingLyricsColor: OrbitRGB(0.88, 0.89, 0.92),
        waveColor: OrbitRGB(0.90, 0.92, 0.96), secondaryWaveColor: OrbitRGB(0.66, 0.70, 0.78),
        lyricsGlowColor: OrbitRGB(0.85, 0.87, 0.93), waveGlowColor: OrbitRGB(0.80, 0.84, 0.92),
        ambientColor: OrbitRGB(0.20, 0.22, 0.30))

    static func blend(_ a: LyricsWaveColorPalette, _ b: LyricsWaveColorPalette, _ t: Double) -> LyricsWaveColorPalette {
        func m(_ x: OrbitRGB, _ y: OrbitRGB) -> OrbitRGB { OKColor.mix(x, y, t) }
        return LyricsWaveColorPalette(
            primaryColor: m(a.primaryColor, b.primaryColor), secondaryColor: m(a.secondaryColor, b.secondaryColor),
            highlightColor: m(a.highlightColor, b.highlightColor), lyricsColor: m(a.lyricsColor, b.lyricsColor),
            surroundingLyricsColor: m(a.surroundingLyricsColor, b.surroundingLyricsColor),
            upcomingLyricsColor: m(a.upcomingLyricsColor, b.upcomingLyricsColor),
            waveColor: m(a.waveColor, b.waveColor), secondaryWaveColor: m(a.secondaryWaveColor, b.secondaryWaveColor),
            lyricsGlowColor: m(a.lyricsGlowColor, b.lyricsGlowColor), waveGlowColor: m(a.waveGlowColor, b.waveGlowColor),
            ambientColor: m(a.ambientColor, b.ambientColor))
    }
}
