// OrbitGlowSupport.swift — supporting types for the Orbit beat glow engine
import SwiftUI
import AppKit
import CoreGraphics

/// An RGB colour used by the glow palette. Values are 0…1.
struct OrbitRGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    init(_ r: Double, _ g: Double, _ b: Double) { self.init(r: r, g: g, b: b) }
    /// Build from an OKLCh colour (L 0…1, C chroma, h radians).
    init(L: Double, C: Double, h: Double) {
        self = OKColor.rgb(L: L, C: C, h: h)
    }

    var color: Color { Color(red: r, green: g, blue: b) }

    /// The same colour in OKLCh.
    var lch: (L: Double, C: Double, h: Double) { OKColor.lch(self) }

    static let white = OrbitRGB(r: 1, g: 1, b: 1)
    static let neutral = OrbitRGB(r: 0.6, g: 0.65, b: 0.85)

    static func lerp(_ a: OrbitRGB, _ b: OrbitRGB, _ t: Double) -> OrbitRGB {
        OKColor.mix(a, b, t)
    }
}

/// The four colour roles the glow renderer uses.
struct LyricsGlowPalette: Equatable {
    var ambientTintColor: OrbitRGB
    var secondaryGlowColor: OrbitRGB
    var outerBloomColor: OrbitRGB
    var innerGlowColor: OrbitRGB

    /// The main colour of the artwork (what the words and the wave take their hue from).
    var primaryGlowColor: OrbitRGB { outerBloomColor }

    static let neutral = LyricsGlowPalette(
        ambientTintColor: OrbitRGB(r: 0.45, g: 0.50, b: 0.80),
        secondaryGlowColor: OrbitRGB(r: 0.55, g: 0.60, b: 0.85),
        outerBloomColor: OrbitRGB(r: 0.65, g: 0.70, b: 0.92),
        innerGlowColor: OrbitRGB(r: 0.95, g: 0.96, b: 1.0)
    )

    static func blend(_ a: LyricsGlowPalette, _ b: LyricsGlowPalette, _ t: Double) -> LyricsGlowPalette {
        LyricsGlowPalette(ambientTintColor: OKColor.mix(a.ambientTintColor, b.ambientTintColor, t),
                          secondaryGlowColor: OKColor.mix(a.secondaryGlowColor, b.secondaryGlowColor, t),
                          outerBloomColor: OKColor.mix(a.outerBloomColor, b.outerBloomColor, t),
                          innerGlowColor: OKColor.mix(a.innerGlowColor, b.innerGlowColor, t))
    }
}

// The analyzer and the palette transition live in AlbumArtworkColorAnalyzer.swift and
// AlbumColorTransitionAnimator.swift (shared with the Tideline style).
#if false
/// Extracts a glow palette from album artwork.
final class AlbumArtworkColorAnalyzer {
    static func cgImage(from image: NSImage?) -> CGImage? {
        guard let image else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func palette(for cg: CGImage?, key: String) async -> LyricsGlowPalette {
        guard let cg else { return .neutral }
        let avg = await averageColor(of: cg)
        return makePalette(from: avg)
    }

    private func averageColor(of cg: CGImage) async -> (Double, Double, Double) {
        await Task.detached(priority: .utility) {
            let side = 24
            var bytes = [UInt8](repeating: 0, count: side * side * 4)
            let info: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: info) else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            guard ok else { return (0.5, 0.55, 0.8) }
            var r = 0.0, g = 0.0, b = 0.0, n = 0.0
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let bb = Double(bytes[i]) / 255.0
                let gg = Double(bytes[i + 1]) / 255.0
                let rr = Double(bytes[i + 2]) / 255.0
                let aa = Double(bytes[i + 3]) / 255.0
                if aa < 0.05 { continue }
                r += rr; g += gg; b += bb; n += 1
            }
            guard n > 0 else { return (0.5, 0.55, 0.8) }
            return (r / n, g / n, b / n)
        }.value
    }

    private func makePalette(from avg: (Double, Double, Double)) -> LyricsGlowPalette {
        let (r, g, b) = avg
        // boost saturation slightly and create variants
        func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
        let base = (r, g, b)
        let bright = (clamp(r * 1.25 + 0.1), clamp(g * 1.25 + 0.1), clamp(b * 1.25 + 0.1))
        let dark = (clamp(r * 0.55), clamp(g * 0.55), clamp(b * 0.55))
        let shift = (clamp(b * 0.9 + 0.1), clamp(r * 0.9 + 0.05), clamp(g * 0.9 + 0.1))
        return LyricsGlowPalette(
            ambientTintColor: OrbitRGB(r: dark.0, g: dark.1, b: dark.2),
            secondaryGlowColor: OrbitRGB(r: shift.0, g: shift.1, b: shift.2),
            outerBloomColor: OrbitRGB(r: base.0, g: base.1, b: base.2),
            innerGlowColor: OrbitRGB(r: bright.0, g: bright.1, b: bright.2)
        )
    }
}

/// Smoothly transitions between palettes over time.
final class AlbumColorTransitionAnimator {
    private var from: LyricsGlowPalette = .neutral
    private var to: LyricsGlowPalette = .neutral
    private var start: TimeInterval = 0
    private var duration: TimeInterval = 0.9

    func retarget(to palette: LyricsGlowPalette, at time: TimeInterval) {
        // capture current as the starting point
        from = current(at: time)
        to = palette
        start = time
    }

    func current(at time: TimeInterval) -> LyricsGlowPalette {
        let t = min(1.0, max(0.0, (time - start) / duration))
        let s = t * t * (3 - 2 * t)
        return LyricsGlowPalette(
            ambientTintColor: OrbitRGB.lerp(from.ambientTintColor, to.ambientTintColor, s),
            secondaryGlowColor: OrbitRGB.lerp(from.secondaryGlowColor, to.secondaryGlowColor, s),
            outerBloomColor: OrbitRGB.lerp(from.outerBloomColor, to.outerBloomColor, s),
            innerGlowColor: OrbitRGB.lerp(from.innerGlowColor, to.innerGlowColor, s)
        )
    }
}
#endif
