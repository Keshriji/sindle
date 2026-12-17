// ArtworkExtraction.swift — the artwork colour analysis shared by the Orbit glow and Tideline.
// The artwork is drawn small once, then the pixels are grouped by hue. The group that is both common and
// vivid becomes the main colour, the next different group becomes the second colour. Grey artwork gives
// no colour at all, so the styles fall back to their neutral palette.
import AppKit
import CoreGraphics
import Foundation

/// What came out of one artwork.
struct ExtractionResult: Equatable {
    var primary: OrbitRGB          // the colour the words take
    var secondary: OrbitRGB        // a second, different colour for the other layer
    var isMonochrome: Bool         // no usable colour (black and white cover)

    static let none = ExtractionResult(primary: OrbitRGB(0.6, 0.65, 0.85), secondary: OrbitRGB(0.55, 0.6, 0.85), isMonochrome: true)
}

final class DominantColorExtractor {
    private let side = 32

    func extract(from image: CGImage) -> ExtractionResult? {
        let n = side
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        let info: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                      bytesPerRow: n * 4, space: space, bitmapInfo: info) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }

        // Twelve hue buckets of 30 degrees.
        var sumR = [Double](repeating: 0, count: 12), sumG = sumR, sumB = sumR, weight = sumR
        var greyCount = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let b = Double(bytes[i]) / 255
            let g = Double(bytes[i + 1]) / 255
            let r = Double(bytes[i + 2]) / 255
            let a = Double(bytes[i + 3]) / 255
            if a < 0.1 { continue }
            let p = OKColor.lch(OrbitRGB(r, g, b))
            let w = a * (0.15 + p.C * 2.2)
            let bucket = p.C < 0.02 ? 0 : Int(((p.h < 0 ? p.h + 2 * .pi : p.h) / (2 * .pi)) * 12) % 12
            if p.C < 0.02 { greyCount += a; continue }
            sumR[bucket] += r * w; sumG[bucket] += g * w; sumB[bucket] += b * w; weight[bucket] += w
        }

        var ranked = (0..<12).filter { weight[$0] > 0 }.sorted { weight[$0] > weight[$1] }
        guard let first = ranked.first else { return ExtractionResult.none }
        let primary = OrbitRGB(sumR[first] / weight[first], sumG[first] / weight[first], sumB[first] / weight[first])
        ranked.removeAll { $0 == first || ($0 + 12) % 12 == (first + 12) % 12 }
        let secondIdx = ranked.first
        let secondary: OrbitRGB = secondIdx.map {
            OrbitRGB(sumR[$0] / weight[$0], sumG[$0] / weight[$0], sumB[$0] / weight[$0])
        } ?? primary

        let total = weight.reduce(0, +) + greyCount
        let vivid = total > 0 ? weight.reduce(0, +) / total : 0
        return ExtractionResult(primary: primary, secondary: secondary, isMonochrome: vivid < 0.06)
    }
}

enum LyricsGlowPaletteGenerator {
    static func palette(from r: ExtractionResult) -> LyricsGlowPalette {
        if r.isMonochrome { return .neutral }
        let p = OKColor.lch(r.primary)
        let s = OKColor.lch(r.secondary)
        let ambient = OrbitRGB(L: max(0.18, p.L * 0.45), C: p.C * 0.9, h: p.h)
        let outer = OrbitRGB(L: min(0.88, max(0.45, p.L)), C: min(0.30, max(0.08, p.C)), h: p.h)
        let secondary = OrbitRGB(L: min(0.90, max(0.40, s.L)), C: min(0.28, max(0.06, s.C)), h: s.h)
        let o = OKColor.lch(outer)
        let inner = OrbitRGB(L: min(0.98, o.L + 0.22), C: o.C * 0.45, h: p.h)
        return LyricsGlowPalette(ambientTintColor: ambient,
                                 secondaryGlowColor: secondary,
                                 outerBloomColor: outer,
                                 innerGlowColor: inner)
    }
}
