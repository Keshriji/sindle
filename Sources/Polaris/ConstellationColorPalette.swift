// ConstellationColorPalette.swift — Polaris
// ONE palette for the whole visualizer (lines, nodes, rings, labels, active word, glow), generated from the
// album artwork by the same pipeline as Orbit and Tideline: nothing here is a fixed colour except the
// neutral silver used for monochrome or missing artwork.
import SwiftUI

struct ConstellationColorPalette: Equatable, BlendablePalette {
    var primaryLineColor: OrbitRGB       // the thin network lines
    var secondaryLineColor: OrbitRGB     // lines attached to the word being sung
    var nodeColor: OrbitRGB              // small node sparkles
    var highlightColor: OrbitRGB         // active node, top of the active word
    var activeLyricColor: OrbitRGB       // the active word
    var labelColor: OrbitRGB             // small lyric labels
    var ringColor: OrbitRGB              // target ring + crosshair
    var glowColor: OrbitRGB              // bloom behind the active word

    static let neutral = ConstellationColorPalette(
        primaryLineColor: OrbitRGB(0.78, 0.80, 0.86), secondaryLineColor: OrbitRGB(0.92, 0.93, 0.97),
        nodeColor: OrbitRGB(0.97, 0.97, 1.0), highlightColor: OrbitRGB(0.99, 0.99, 1.0),
        activeLyricColor: OrbitRGB(0.95, 0.95, 0.97), labelColor: OrbitRGB(0.82, 0.84, 0.90),
        ringColor: OrbitRGB(0.88, 0.90, 0.95), glowColor: OrbitRGB(0.85, 0.87, 0.93))

    static func blend(_ a: ConstellationColorPalette, _ b: ConstellationColorPalette, _ t: Double) -> ConstellationColorPalette {
        func m(_ x: OrbitRGB, _ y: OrbitRGB) -> OrbitRGB { OKColor.mix(x, y, t) }
        return ConstellationColorPalette(
            primaryLineColor: m(a.primaryLineColor, b.primaryLineColor), secondaryLineColor: m(a.secondaryLineColor, b.secondaryLineColor),
            nodeColor: m(a.nodeColor, b.nodeColor), highlightColor: m(a.highlightColor, b.highlightColor),
            activeLyricColor: m(a.activeLyricColor, b.activeLyricColor), labelColor: m(a.labelColor, b.labelColor),
            ringColor: m(a.ringColor, b.ringColor), glowColor: m(a.glowColor, b.glowColor))
    }
}

enum ConstellationPaletteGenerator {
    static func palette(from r: ExtractionResult) -> ConstellationColorPalette {
        palette(from: LyricsGlowPaletteGenerator.palette(from: r))
    }

    static func palette(from g: LyricsGlowPalette) -> ConstellationColorPalette {
        if g == .neutral { return .neutral }
        let p = g.primaryGlowColor.lch, h = p.h
        // Thin lines need luminance to read on any backdrop: keep them bright and clearly coloured.
        let line = OrbitRGB(L: min(0.86, max(0.72, p.L)), C: min(0.22, max(0.12, p.C * 0.95)), h: h)
        let highlight = OrbitRGB(L: min(0.95, p.L + 0.11), C: p.C * 0.55, h: h)
        let node = OrbitRGB(L: min(0.93, p.L + 0.08), C: p.C * 0.65, h: h)
        let label = OKColor.mix(line, highlight, 0.30)
        return ConstellationColorPalette(
            primaryLineColor: line, secondaryLineColor: g.secondaryGlowColor, nodeColor: node, highlightColor: highlight,
            activeLyricColor: OrbitRGB(L: min(0.88, p.L + 0.03), C: p.C, h: h), labelColor: label,
            ringColor: OKColor.mix(line, highlight, 0.45), glowColor: g.outerBloomColor)
    }
}

/// Artwork → palette → smooth OKLab transition. Same behaviour as the other styles' engines:
/// 250 ms debounce, retargets from what is on screen, per-track cache, neutral only when there is no artwork.
final class ConstellationColorEngine: ObservableObject {
    private let analyzer = AlbumArtworkColorAnalyzer()
    private let animator = AlbumColorTransitionAnimator<ConstellationColorPalette>()
    private var pending: Task<Void, Never>?
    private var appliedKey: String?

    init() {}

    func updateArtwork(_ image: NSImage?, key: String) {
        let cg = AlbumArtworkColorAnalyzer.cgImage(from: image)
        if cg == nil, key == appliedKey { return }
        pending?.cancel()
        pending = Task.detached { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let extraction = await self.analyzer.extraction(for: cg, key: key)
            guard !Task.isCancelled else { return }
            let palette = extraction.map { ConstellationPaletteGenerator.palette(from: $0) } ?? .neutral
            self.appliedKey = key
            self.animator.retarget(to: palette, at: Date.timeIntervalSinceReferenceDate)
        }
    }

    func palette(at date: Date) -> ConstellationColorPalette { animator.current(at: date.timeIntervalSinceReferenceDate) }
}
