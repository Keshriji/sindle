import SwiftUI
import AppKit
import MetalKit
import CoreGraphics

// FluidAlbumGradientView: a slow, organic colour atmosphere built from an album cover.
//
//   FluidAlbumGradientView(albumArtwork: artwork)      // an NSImage
//   FluidAlbumGradientView(artworkURL: url)            // or a cover URL
//
// How it works
//  - Palette (FluidPaletteExtractor): the cover is shrunk to 64x64 and read in OKLab. It yields a dominant, secondary and
//    accent colour, the darkest and the lightest, plus three intermediates (eight colours in all). Chroma and lightness
//    are tuned so the result is never muddy or neon: dark covers stay dark, pastel covers stay soft, and black and
//    white covers get a faintly warm-and-cool neutral palette instead of a flat grey.
//  - Shader (fluidShaderSource): six independently drifting colour fields (each with its own colour, softness, scale,
//    speed, orbit, phase and blend mode) seen through a slowly flowing noise warp, so none of them is ever a circle.
//    A haze layer drifts on its own clock above them, with two soft pools of light and a gentle vignette. Everything is
//    a function of time (sines of different periods and low-frequency noise), so it never restarts and never jumps.
//  - Transitions: a new cover's palette is eased in over 2 seconds, in OKLab, while the motion keeps running.
//  - Cost: one full-screen pass on the GPU, drawn at half resolution on big screens (it is all soft gradient, so it
//    cannot be told from native), nothing recomputed per frame on the CPU but eight colours, palettes cached by cover,
//    and the drawing pauses when the view is hidden, covered, minimised or told to pause.

// MARK: - OKLab

enum OKLab {
    static func toLinearComponent(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    /// Linear sRGB to OKLab.
    static func fromLinear(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> {
        let l: Double = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m: Double = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s: Double = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// OKLab to linear sRGB (not clamped).
    static func toLinear(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let l_: Double = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
        let m_: Double = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
        let s_: Double = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
        let l: Double = l_ * l_ * l_
        let m: Double = m_ * m_ * m_
        let s: Double = s_ * s_ * s_
        return SIMD3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                     -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                     -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    static func lch(_ L: Double, _ C: Double, _ hDeg: Double) -> SIMD3<Double> {
        let h: Double = hDeg * Double.pi / 180
        return SIMD3(L, C * cos(h), C * sin(h))
    }

    static func chroma(_ lab: SIMD3<Double>) -> Double { (lab.y * lab.y + lab.z * lab.z).squareRoot() }

    static func hue(_ lab: SIMD3<Double>) -> Double {
        var h: Double = atan2(lab.z, lab.y) * 180 / Double.pi
        if h < 0 { h += 360 }
        return h
    }

    /// Pulls the chroma in until the colour fits inside sRGB, so a tuned colour never clips into a different hue.
    static func fit(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let L: Double = min(max(lab.x, 0), 1)
        var a: Double = lab.y
        var b: Double = lab.z
        for _ in 0..<24 {
            let rgb: SIMD3<Double> = toLinear(SIMD3(L, a, b))
            let eps: Double = 1e-4
            if rgb.x >= -eps && rgb.y >= -eps && rgb.z >= -eps && rgb.x <= 1 + eps && rgb.y <= 1 + eps && rgb.z <= 1 + eps { break }
            a *= 0.92
            b *= 0.92
        }
        return SIMD3(L, a, b)
    }
}

// MARK: - the palette

/// Eight colours in OKLab: dominant, secondary, accent, darkest, lightest, then three in-betweens.
struct FluidPalette: Equatable {
    var labs: [SIMD3<Float>]

    /// What shows before the first cover has been read: a deep, quiet blue-grey.
    static let quiet: FluidPalette = {
        let dom = OKLab.lch(0.24, 0.028, 265)
        let sec = OKLab.lch(0.30, 0.016, 60)
        let acc = OKLab.lch(0.26, 0.026, 280)
        let dark = OKLab.lch(0.12, 0.006, 250)
        let light = OKLab.lch(0.80, 0.008, 260)
        let mid1: SIMD3<Double> = (dom + sec) * 0.5
        let mid2: SIMD3<Double> = (sec + acc) * 0.5
        let mid3: SIMD3<Double> = dom * 0.6 + light * 0.4
        let all: [SIMD3<Double>] = [dom, sec, acc, dark, light, mid1, mid2, mid3]
        return FluidPalette(all: all)
    }()

    init(all: [SIMD3<Double>]) {
        labs = all.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) }
    }

    init(labs: [SIMD3<Float>]) { self.labs = labs }

    static func mix(_ a: FluidPalette, _ b: FluidPalette, _ t: Float) -> FluidPalette {
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(8)
        for i in 0..<8 { out.append(a.labs[i] * (1 - t) + b.labs[i] * t) }
        return FluidPalette(labs: out)
    }

    /// The colours as linear-light RGB, the way the shader composites them.
    var linearColours: [SIMD4<Float>] {
        labs.map { l in
            let rgb: SIMD3<Double> = OKLab.toLinear(SIMD3(Double(l.x), Double(l.y), Double(l.z)))
            return SIMD4<Float>(Float(min(max(rgb.x, 0), 1)), Float(min(max(rgb.y, 0), 1)), Float(min(max(rgb.z, 0), 1)), 1)
        }
    }
}

enum FluidPaletteExtractor {
    static let side: Int = 64            // the palette is read from 64x64
    static let texSide: Int = 256        // the cover texture is kept at 256x256

    /// Reads a palette from a 64x64 BGRA thumbnail (see `FluidArtworkCache.thumb`).
    static func extract(thumb: [UInt8]) -> FluidPalette {
        let n: Int = side * side
        guard thumb.count >= n * 4 else { return .quiet }

        var labs: [SIMD3<Double>] = []
        labs.reserveCapacity(n)
        var chromas: [Double] = []
        chromas.reserveCapacity(n)
        var hues: [Double] = []
        hues.reserveCapacity(n)
        var sumLab = SIMD3<Double>(0, 0, 0)
        for i in 0..<n {
            let b: Double = OKLab.toLinearComponent(Double(thumb[i * 4]) / 255)
            let g: Double = OKLab.toLinearComponent(Double(thumb[i * 4 + 1]) / 255)
            let r: Double = OKLab.toLinearComponent(Double(thumb[i * 4 + 2]) / 255)
            let lab: SIMD3<Double> = OKLab.fromLinear(r, g, b)
            labs.append(lab)
            chromas.append(OKLab.chroma(lab))
            hues.append(OKLab.hue(lab))
            sumLab += lab
        }
        let mean: SIMD3<Double> = sumLab / Double(n)
        let meanL: Double = mean.x
        let meanC: Double = chromas.reduce(0, +) / Double(n)
        let sortedC: [Double] = chromas.sorted()
        let p90: Double = sortedC[Int(Double(n - 1) * 0.9)]
        var neutral: Bool = p90 < 0.035

        // darkest and lightest: the mean of the darkest 12% and the lightest 8% of the pixels
        let order: [Int] = (0..<n).sorted { labs[$0].x < labs[$1].x }
        let darkCount: Int = max(1, Int(Double(n) * 0.12))
        let lightCount: Int = max(1, Int(Double(n) * 0.08))
        var dk = SIMD3<Double>(0, 0, 0)
        for i in order.prefix(darkCount) { dk += labs[i] }
        dk /= Double(darkCount)
        var lt = SIMD3<Double>(0, 0, 0)
        for i in order.suffix(lightCount) { lt += labs[i] }
        lt /= Double(lightCount)

        // twelve hue bins, each weighted towards saturated mid-tones
        let bins: Int = 12
        var wbin = [Double](repeating: 0, count: bins)
        var sbin = [SIMD3<Double>](repeating: SIMD3(0, 0, 0), count: bins)
        for i in 0..<n where chromas[i] >= 0.03 {
            let off: Double = abs(labs[i].x - 0.6) * 1.4
            let midTone: Double = max(0, 1 - off)
            let w: Double = chromas[i] * (0.4 + 0.6 * midTone)
            let b: Int = Int(hues[i] / 30) % bins
            wbin[b] += w
            sbin[b] += labs[i] * w
        }
        let total: Double = wbin.reduce(0, +)
        if total < 1e-6 { neutral = true }

        func binColour(_ b: Int) -> SIMD3<Double>? { wbin[b] > 0 ? sbin[b] / wbin[b] : nil }
        func hueDistance(_ a: Int, _ b: Int) -> Int { let d: Int = abs(a - b) % bins; return min(d, bins - d) }
        // Split into steps: the one-line map took too long for the type checker to solve.
        var smooth: [Double] = []
        smooth.reserveCapacity(bins)
        for b in 0..<bins {
            let prev: Int = (b + bins - 1) % bins
            let next: Int = (b + 1) % bins
            let neighbours: Double = wbin[prev] + wbin[next]
            let value: Double = wbin[b] + 0.5 * neighbours
            smooth.append(value)
        }

        var dom: SIMD3<Double>
        var sec: SIMD3<Double>
        var acc: SIMD3<Double>

        if neutral {
            // Black and white, or nearly: a neutral palette that follows the artwork's brightness, with a cool main
            // tone and a faintly warm second one, so there is still a warm-and-cool play of light.
            let rawBase: Double = 0.10 + meanL * 0.75
            let base: Double = min(max(rawBase, 0.18), 0.58)
            let tintHue: Double = OKLab.chroma(mean) > 0.008 ? OKLab.hue(mean) : 250
            let tintC: Double = min(max(OKLab.chroma(mean) * 1.5, 0.012), 0.05)
            let secL: Double = min(base + 0.10, 0.72)
            let accL: Double = max(base - 0.05, 0.16)
            let accC: Double = max(tintC, 0.022)
            let accH: Double = (tintHue + 15).truncatingRemainder(dividingBy: 360)
            dom = OKLab.lch(base, tintC, tintHue)
            sec = OKLab.lch(secL, 0.016, 60)
            acc = OKLab.lch(accL, accC, accH)
        } else {
            var bd: Int = 0
            for b in 1..<bins where smooth[b] > smooth[bd] { bd = b }
            dom = binColour(bd) ?? OKLab.lch(0.5, 0.08, Double(bd) * 30 + 15)

            var bs: Int? = nil
            let secFloor: Double = 0.12 * smooth[bd]
            for b in 0..<bins {
                let farEnough: Bool = hueDistance(b, bd) >= 2
                if !farEnough || wbin[b] <= 0 || smooth[b] < secFloor { continue }
                if let cur = bs {
                    if smooth[b] > smooth[cur] { bs = b }
                } else {
                    bs = b
                }
            }
            if let bs, let c = binColour(bs) {
                sec = c
            } else {
                let secC: Double = OKLab.chroma(dom) * 0.9
                let secH: Double = (OKLab.hue(dom) + 30).truncatingRemainder(dividingBy: 360)
                sec = OKLab.lch(dom.x + 0.06, secC, secH)
            }

            var ba: Int? = nil
            let accFloor: Double = 0.04 * total
            for b in 0..<bins {
                if hueDistance(b, bd) < 2 || wbin[b] <= 0 || wbin[b] < accFloor { continue }
                if let s2 = bs, hueDistance(b, s2) < 2 { continue }
                if let cur = ba {
                    if wbin[b] > wbin[cur] { ba = b }
                } else {
                    ba = b
                }
            }
            if let ba, let c = binColour(ba) {
                acc = c
            } else {
                // an analogous, slightly lighter accent: a complementary one turns warm covers grey where they overlap
                let accL: Double = min(dom.x + 0.08, 0.8)
                let accC: Double = max(OKLab.chroma(dom) * 0.85, 0.05)
                let accH: Double = (OKLab.hue(dom) + 322).truncatingRemainder(dividingBy: 360)
                acc = OKLab.lch(accL, accC, accH)
            }
        }

        // Tuning: keep colours out of mud and out of neon. Dark artwork keeps a dark atmosphere.
        let darkness: Double = min(max((meanL - 0.10) / 0.40, 0), 1)
        let lo: Double = 0.20 + 0.22 * darkness
        func tune(_ lab: SIMD3<Double>, _ lo: Double, _ hi: Double, _ cmin: Double, _ cmax: Double) -> SIMD3<Double> {
            var L: Double = lab.x
            var C: Double = OKLab.chroma(lab)
            let h: Double = OKLab.hue(lab)
            if !neutral {
                if h >= 70 && h <= 130 { L = max(L, 0.62); C = max(C, 0.09) }     // yellows and olives go muddy when dark
                C = min(max(C * (meanC > 0.05 ? 1.0 : 1.5), cmin), cmax)
            }
            L = min(max(L, lo), hi)
            return OKLab.fit(OKLab.lch(L, C, h))
        }
        dom = tune(dom, lo, 0.70, 0.07, 0.17)
        sec = tune(sec, lo, 0.74, 0.06, 0.17)
        acc = tune(acc, lo + 0.02, 0.78, 0.05, 0.17)

        // the darkest takes a trace of the dominant hue; the lightest stays pale
        let darkL: Double = min(max(dk.x, 0.06), 0.20)
        let dark: SIMD3<Double>
        if neutral {
            dark = OKLab.fit(OKLab.lch(darkL, 0.006, 250))
        } else {
            dark = OKLab.fit(OKLab.lch(darkL, max(min(OKLab.chroma(dk), 0.035), 0.02), OKLab.hue(dom)))
        }
        let lightL: Double = min(max(lt.x, 0.80), 0.95)
        let lightHue: Double = OKLab.chroma(lt) > 0.01 ? OKLab.hue(lt) : OKLab.hue(dom)
        let light: SIMD3<Double> = OKLab.fit(OKLab.lch(lightL, neutral ? 0.008 : min(OKLab.chroma(lt), 0.05), lightHue))

        let mid1: SIMD3<Double> = (dom + sec) * 0.5
        let mid2: SIMD3<Double> = (sec + acc) * 0.5
        let mid3: SIMD3<Double> = dom * 0.6 + light * 0.4
        return FluidPalette(all: [dom, sec, acc, dark, light, mid1, mid2, mid3].map { OKLab.fit($0) })
    }
}

// MARK: - cache

/// Everything the renderer needs from one cover: its palette and a 64x64 thumbnail for the soft colour field.
struct FluidArtworkInfo {
    let palette: FluidPalette
    let tex: [UInt8]         // BGRA, opaque, texSide x texSide: the cover's own colour, sharp enough for a low blur setting
    let texSide: Int
}

final class FluidArtworkCache {
    static let shared = FluidArtworkCache()
    private final class Box { let info: FluidArtworkInfo; init(_ i: FluidArtworkInfo) { info = i } }
    private let cache = NSCache<NSString, Box>()
    private init() { cache.countLimit = 48 }

    /// A cover by URL. Downloaded and read once; later calls come from the cache.
    func info(for url: URL) async -> FluidArtworkInfo? {
        let key: NSString = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit.info }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        if Task.isCancelled { return nil }
        guard let made = Self.build(data: data) else { return nil }
        cache.setObject(Box(made), forKey: key)
        return made
    }

    /// A cover already in memory. Cached by its content, so the same picture is only ever read once.
    func info(for image: NSImage) async -> FluidArtworkInfo? {
        await Task.detached(priority: .utility) { [weak self] () -> FluidArtworkInfo? in
            guard let self, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let tex = Self.thumb(from: cg, side: FluidPaletteExtractor.texSide) else { return nil }
            let key: NSString = ("img-" + String(Self.fingerprint(tex))) as NSString
            if let hit = self.cache.object(forKey: key) { return hit.info }
            guard let small = Self.thumb(from: cg) else { return nil }
            let made = FluidArtworkInfo(palette: FluidPaletteExtractor.extract(thumb: small), tex: tex, texSide: FluidPaletteExtractor.texSide)
            self.cache.setObject(Box(made), forKey: key)
            return made
        }.value
    }

    private static func build(data: Data) -> FluidArtworkInfo? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Decode small: a thumbnail of the picture, never the full-resolution bitmap.
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 512,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let small = thumb(from: cg),
              let tex = thumb(from: cg, side: FluidPaletteExtractor.texSide) else { return nil }
        return FluidArtworkInfo(palette: FluidPaletteExtractor.extract(thumb: small), tex: tex, texSide: FluidPaletteExtractor.texSide)
    }

    /// Draws the picture, filling the square, into side x side BGRA over black.
    static func thumb(from cg: CGImage, side: Int = FluidPaletteExtractor.side) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let info: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let ok: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: info) else { return false }
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.interpolationQuality = .high
            let w: CGFloat = CGFloat(cg.width)
            let h: CGFloat = CGFloat(cg.height)
            let scale: CGFloat = CGFloat(side) / min(w, h)
            let dw: CGFloat = w * scale
            let dh: CGFloat = h * scale
            ctx.draw(cg, in: CGRect(x: (CGFloat(side) - dw) / 2, y: (CGFloat(side) - dh) / 2, width: dw, height: dh))
            return true
        }
        return ok ? bytes : nil
    }

    private static func fingerprint(_ bytes: [UInt8]) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in bytes { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}

// MARK: - the shader

/// A full-screen triangle and one fragment function. Compositing is done in linear light: six colour fields with their
/// own colour, softness, scale, orbit and blend mode, seen through a flowing warp, then the cover's own soft colour,
/// a haze on its own clock, two pools of light, a vignette and a trace of dither (soft gradients band without it).
private let fluidShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct FluidHeader {
    float2 res;
    float time;
    float mixT;
    float cover;
    float vignette;
    float haze;
    float motion;
    float blur;
    float pad;
};

struct FluidOut {
    float4 pos [[position]];
    float2 uv;
};

vertex FluidOut fluid_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));
    FluidOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

constant float TAU = 6.2831853;

static float fh(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float a = fh(i);
    float b = fh(i + float2(1.0, 0.0));
    float c = fh(i + float2(0.0, 1.0));
    float d = fh(i + float2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

static float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        v += a * vnoise(p);
        p = p * 2.03 + 17.1;
        a *= 0.5;
    }
    return v;
}

static float3 screenBlend(float3 a, float3 b) { return 1.0 - (1.0 - a) * (1.0 - b); }
static float3 softLight(float3 a, float3 b) { return (1.0 - 2.0 * b) * a * a + 2.0 * b * a; }
static float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

// One drifting colour field: an orbit round a base point, a turning stretched axis, an irregular edge from noise,
// and a softness that breathes. `q` is the already-warped position.
static float fld(float2 q, float2 per, float2 ph, float2 amp, float2 base, float sigma, float2 ax,
                 float ang0, float angSpd, float seed, float T, float asp, float soft) {
    float2 c = float2((base.x + amp.x * sin(TAU / per.x * T + ph.x)) * asp,
                      base.y + amp.y * cos(TAU / per.y * T + ph.y));
    float ang = ang0 + angSpd * T;
    float2 d = q - c;
    float ca = cos(ang);
    float sa = sin(ang);
    float2 r = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y) / ax;
    float irr = 0.70 + 0.60 * fbm(float2(q.x * 1.4 + seed + sin(T * 0.03 + seed) * 0.8,
                                         q.y * 1.4 + seed * 1.7 + cos(T * 0.026 + seed) * 0.8));
    float sg = sigma * soft * (1.0 + 0.12 * sin(TAU / per.x * 0.6 * T + ph.y));
    float d2 = dot(r, r) / (sg * sg * irr * irr);
    return exp(-0.5 * d2);
}

static float breathe(float per, float ph, float T) { return 0.85 + 0.15 * sin(TAU / per * T + ph); }

fragment float4 fluid_fragment(FluidOut in [[stage_in]],
                               constant FluidHeader& u [[buffer(0)]],
                               constant float4* C [[buffer(1)]],
                               texture2d<float> texA [[texture(0)]],
                               texture2d<float> texB [[texture(1)]],
                               sampler smp [[sampler(0)]]) {
    float T = u.time * u.motion;
    float asp = u.res.x / u.res.y;
    float2 uv = in.uv;
    float2 p = float2(uv.x * asp, uv.y);
    // blur 1 is the original, fully soft look; lower blur keeps the same flow with tighter fields and a sharper cover
    float soft = 0.75 + 0.25 * u.blur;

    float3 c0 = C[0].rgb;   // dominant
    float3 c1 = C[1].rgb;   // secondary
    float3 c2 = C[2].rgb;   // accent
    float3 c3 = C[3].rgb;   // darkest
    float3 c4 = C[4].rgb;   // lightest
    float3 c5 = C[5].rgb;   // dominant / secondary
    float3 c6 = C[6].rgb;   // secondary / accent
    float3 c7 = C[7].rgb;   // dominant / lightest

    // the slow flow every field is seen through
    float2 wp = p * 0.9;
    float fx = fbm(float2(wp.x + sin(T * 0.050) * 1.3 + 3.1, wp.y + cos(T * 0.043) * 1.3 + 3.1));
    float fy = fbm(float2(wp.x + cos(T * 0.037) * 1.3 + 9.7, wp.y + sin(T * 0.057) * 1.3 + 9.7));
    float2 q = p + (float2(fx, fy) - 0.44) * 0.55;

    // the floor: the darkest colour, lifted a little by the dominant
    float fl = fbm(float2(p.x * 0.7 + 4.0 + sin(T * 0.02), p.y * 0.7 + cos(T * 0.017)));
    float lift = 0.15 + 0.35 * fl;
    float3 col = c3 * (1.0 - lift) + (c0 * 0.22) * lift;

    // 0: the big dominant wash (alpha)
    float w0 = fld(q, float2(22.0, 17.0), float2(0.0, 1.3), float2(0.22, 0.16), float2(0.33, 0.42), 0.50, float2(1.25, 0.85), 0.3, 0.020, 1.0, T, asp, soft)
             * breathe(31.0, 0.5, T);
    col = mix(col, c0, 0.95 * w0);
    // 1: the secondary (alpha)
    float w1 = fld(q, float2(17.0, 23.0), float2(2.1, 0.4), float2(0.20, 0.22), float2(0.72, 0.36), 0.44, float2(1.0, 1.15), -0.5, -0.017, 2.3, T, asp, soft)
             * breathe(27.0, 1.9, T);
    col = mix(col, c1, 0.85 * w1);
    // 2: the accent (alpha, lighter touch)
    float w2 = fld(q, float2(26.0, 19.0), float2(4.0, 2.6), float2(0.26, 0.14), float2(0.50, 0.82), 0.38, float2(1.3, 0.8), 0.9, 0.013, 3.7, T, asp, soft)
             * breathe(23.0, 3.3, T);
    col = mix(col, c2, 0.55 * w2);
    // 3: a bright in-between, screened in like added light
    float w3 = fld(q, float2(14.0, 11.0), float2(1.1, 5.0), float2(0.18, 0.20), float2(0.20, 0.74), 0.36, float2(0.9, 1.1), 0.2, -0.024, 5.1, T, asp, soft)
             * breathe(19.0, 0.2, T);
    col = mix(col, screenBlend(col, c5), 0.55 * w3);
    // 4: a pale veil, soft light
    float w4 = fld(q, float2(29.0, 21.0), float2(3.3, 0.9), float2(0.24, 0.18), float2(0.66, 0.58), 0.34, float2(1.1, 0.9), -1.0, 0.015, 6.9, T, asp, soft)
             * breathe(25.0, 4.4, T);
    col = mix(col, clamp(softLight(col, c7), 0.0, 1.0), 0.22 * w4);
    // 5: the quickest, smallest, screened
    float w5 = fld(q, float2(12.0, 15.0), float2(5.2, 2.2), float2(0.17, 0.15), float2(0.42, 0.20), 0.40, float2(1.2, 0.8), 1.4, 0.022, 8.3, T, asp, soft)
             * breathe(17.0, 2.5, T);
    col = mix(col, screenBlend(col, c6), 0.40 * w5);

    // the cover's own colour, very soft and warped, so the atmosphere keeps the artwork's character
    if (u.cover > 0.001) {
        // aspect-fill: the square cover covers the screen without stretching
        float2 fillScale = asp >= 1.0 ? float2(1.0, 1.0 / asp) : float2(asp, 1.0);
        float2 cuv = (uv - 0.5) * 0.85 * fillScale + 0.5 + (float2(fx, fy) - 0.44) * 0.25;
        float3 sa = texA.sample(smp, cuv, level(u.blur * 4.5)).rgb;
        float3 sb = texB.sample(smp, cuv, level(u.blur * 4.5)).rgb;
        float3 cv = pow(max(mix(sa, sb, u.mixT), 0.0), float3(2.2));
        float l = luma(cv);
        cv = l + (cv - l) * 0.8;
        col = mix(col, cv, u.cover);
    }

    // the haze: its own clock, its own noise, a large translucent wash of light
    float2 hp = float2(p.x * 0.55 + sin(T * 0.031) * 1.7 + 11.0, p.y * 0.55 + cos(T * 0.027) * 1.4 + 4.0);
    float h1 = fbm(hp);
    float h2 = fbm(float2(hp.x * 1.7 + 6.3 + cos(T * 0.021) * 1.1, hp.y * 1.7 + 6.3 + sin(T * 0.019) * 1.1));
    float mask = smoothstep(0.30, 0.72, h1) * (0.6 + 0.4 * h2);
    float3 hc = c4 * 0.55 + c0 * 0.45;
    float hl = luma(hc);
    hc = hl + (hc - hl) * 0.65;
    col = mix(col, screenBlend(col, hc), mask * u.haze * 0.16);

    // two soft pools of light that wander on their own
    float2 l1 = float2((0.30 + 0.16 * sin(TAU / 31.0 * T + 0.4)) * asp, 0.30 + 0.12 * cos(TAU / 27.0 * T + 2.0));
    float2 l2 = float2((0.72 + 0.14 * sin(TAU / 37.0 * T + 3.6)) * asp, 0.70 + 0.12 * cos(TAU / 29.0 * T + 1.1));
    float g1 = exp(-dot(p - l1, p - l1) / (2.0 * 0.34 * 0.34));
    float g2 = exp(-dot(p - l2, p - l2) / (2.0 * 0.30 * 0.30));
    col += c4 * (g1 * 0.10 * 0.6 + g2 * 0.08 * 0.6);

    // a very soft vignette, a gentle tone curve
    float vd = length(float2(uv.x - 0.5, (uv.y - 0.5) * 0.9));
    col *= 1.0 - u.vignette * smoothstep(0.30, 0.85, vd);
    col = col / (1.0 + 0.10 * col);

    // linear to sRGB, then dither
    col = max(col, 0.0);
    float3 srgb = select(col * 12.92, 1.055 * pow(col, float3(1.0 / 2.4)) - 0.055, col > 0.0031308);
    srgb += (fh(in.pos.xy) - 0.5) / 255.0;
    return float4(clamp(srgb, 0.0, 1.0), 1.0);
}
"""

// MARK: - the renderer

private struct FluidHeader {
    var res = SIMD2<Float>(1, 1)
    var time: Float = 0
    var mixT: Float = 0
    var cover: Float = 0.12
    var vignette: Float = 0.42
    var haze: Float = 0.45
    var motion: Float = 1
    var blur: Float = 0.2
    var pad: Float = 0
}

final class FluidGradientRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texA: MTLTexture?
    private var texB: MTLTexture?

    // The motion clock only advances while drawing, so a pause never makes the picture jump on resume.
    private var clock: Double = 0
    private var lastTick: CFTimeInterval = 0

    // The palette: what was showing when the last change began, what it is heading for, and how far along it is.
    private var from: FluidPalette = .quiet
    private var target: FluidPalette = .quiet
    private var blendStart: Double = -100
    private let blendDuration: Double = 2.0

    /// 0 sharp ... 1 fully blurred. Follows changes smoothly.
    var blur: Float = 0.2
    private var shownBlur: Float = -1

    var metalDevice: MTLDevice? { device }

    override init() {
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        device = dev
        queue = dev?.makeCommandQueue()
        super.init()
        guard let dev else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: fluidShaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "fluid_vertex")
            desc.fragmentFunction = lib.makeFunction(name: "fluid_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            NSLog("Spindle: the fluid gradient shader did not compile: \(error)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.mipFilter = .linear
        sd.sAddressMode = .mirrorRepeat
        sd.tAddressMode = .mirrorRepeat
        sampler = dev.makeSamplerState(descriptor: sd)
        let quiet: MTLTexture? = makeTexture(thumb: [UInt8](repeating: 24, count: FluidPaletteExtractor.side * FluidPaletteExtractor.side * 4), side: FluidPaletteExtractor.side)
        texA = quiet
        texB = quiet
    }

    /// Starts easing towards a new cover. Called on the main thread.
    func apply(_ info: FluidArtworkInfo) {
        let newTex: MTLTexture? = makeTexture(thumb: info.tex, side: info.texSide)
        let t: Double = blendProgress()
        // whatever is on screen right now becomes the starting point, so a change mid-change is still smooth
        from = FluidPalette.mix(from, target, Float(t))
        if t > 0.5 { texA = texB }
        texB = newTex ?? texB
        target = info.palette
        blendStart = clock
    }

    private func blendProgress() -> Double {
        let x: Double = (clock - blendStart) / blendDuration
        let c: Double = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }

    private func makeTexture(thumb: [UInt8], side: Int) -> MTLTexture? {
        guard let device, let queue else { return nil }
        guard thumb.count >= side * side * 4 else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: true)
        td.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: td) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: thumb, bytesPerRow: side * 4)
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
        }
        return tex
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue, let sampler,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }

        let now: CFTimeInterval = CACurrentMediaTime()
        let dt: Double = lastTick == 0 ? 0 : min(max(now - lastTick, 0), 0.1)
        lastTick = now
        clock += dt

        var header = FluidHeader()
        header.res = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        header.time = Float(clock)
        header.mixT = Float(blendProgress())
        if shownBlur < 0 {
            shownBlur = blur
        } else {
            let k: Float = Float(min(1.0, dt * 5.0))
            shownBlur += (blur - shownBlur) * k
        }
        header.blur = shownBlur
        header.cover = 0.12 + (1 - shownBlur) * 0.40
        header.motion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.35 : 1.0

        let palette: FluidPalette = FluidPalette.mix(from, target, header.mixT)
        var colours: [SIMD4<Float>] = palette.linearColours

        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&header, length: MemoryLayout<FluidHeader>.stride, index: 0)
        colours.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 1) }
        }
        enc.setFragmentTexture(texA, index: 0)
        enc.setFragmentTexture(texB, index: 1)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}

// MARK: - the view

/// An MTKView that draws at a reduced resolution (the gradient is all soft, so it looks the same) and stops drawing when
/// it cannot be seen: no window, hidden, minimised, covered by other windows, or told to pause.
final class FluidMTKView: MTKView {
    var hostPaused: Bool = false { didSet { refresh() } }
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        let nc = NotificationCenter.default
        let names: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didChangeOcclusionStateNotification, window),
            (NSWindow.didMiniaturizeNotification, window),
            (NSWindow.didDeminiaturizeNotification, window),
            (NSApplication.didHideNotification, nil),
            (NSApplication.didUnhideNotification, nil),
            (.NSProcessInfoPowerStateDidChange, nil)
        ]
        for (name, object) in names {
            observers.append(nc.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in self?.refresh() })
        }
        refresh()
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    override func layout() {
        super.layout()
        resizeDrawable()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resizeDrawable()
    }

    private func resizeDrawable() {
        let scale: CGFloat = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let px = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let factor: CGFloat = max(px.width, px.height) > 1800 ? 0.5 : 0.75
        let size = CGSize(width: max(2, (px.width * factor).rounded()), height: max(2, (px.height * factor).rounded()))
        if size != drawableSize { drawableSize = size }
    }

    func refresh() {
        guard let window else { isPaused = true; return }
        var hidden: Bool = !window.isVisible || window.isMiniaturized || NSApp.isHidden
        // A window covered by others stops drawing, except the lock screen's, which sits above the shield and whose
        // visibility flag cannot be trusted.
        if !window.occlusionState.contains(.visible) && window.level.rawValue < NSWindow.Level.screenSaver.rawValue { hidden = true }
        isPaused = hostPaused || hidden
        preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 20 : 30      // a slow colour drift: 30 fps is smooth, 60 just burned battery
    }
}

/// The reusable component. Give it any album artwork; it reads the palette, animates on its own, eases to a new palette
/// when the artwork changes, and fills whatever size and aspect ratio it is given.
struct FluidAlbumGradientView: NSViewRepresentable {
    private enum Source {
        case image(NSImage?)
        case url(URL?)

        var key: String {
            switch self {
            case .image(let i): return i.map { "img-\(ObjectIdentifier($0).hashValue)-\(Int($0.size.width))" } ?? "none"
            case .url(let u): return u?.absoluteString ?? "none"
            }
        }
    }

    private let source: Source
    private let paused: Bool
    private let blur: Double

    /// `blur`: 0 sharp ... 1 fully soft. The flow is the same at every setting; 0.2 is the default.
    init(albumArtwork: NSImage?, blur: Double = 0.2, paused: Bool = false) {
        source = .image(albumArtwork)
        self.blur = blur
        self.paused = paused
    }

    init(artworkURL: URL?, blur: Double = 0.2, paused: Bool = false) {
        source = .url(artworkURL)
        self.blur = blur
        self.paused = paused
    }

    final class Coordinator {
        let renderer = FluidGradientRenderer()
        var key: String = "unset"
        var task: Task<Void, Never>?
        deinit { task?.cancel() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> FluidMTKView {
        let view = FluidMTKView(frame: .zero, device: context.coordinator.renderer.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 20 : 30
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = context.coordinator.renderer
        view.hostPaused = paused
        context.coordinator.renderer.blur = Float(min(max(blur, 0), 1))
        load(into: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: FluidMTKView, context: Context) {
        nsView.hostPaused = paused
        context.coordinator.renderer.blur = Float(min(max(blur, 0), 1))
        load(into: context.coordinator)
    }

    private func load(into coordinator: Coordinator) {
        guard source.key != coordinator.key else { return }
        coordinator.key = source.key
        coordinator.task?.cancel()
        let renderer = coordinator.renderer
        let source = self.source
        coordinator.task = Task {
            var info: FluidArtworkInfo? = nil
            switch source {
            case .image(let image):
                if let image { info = await FluidArtworkCache.shared.info(for: image) }
            case .url(let url):
                if let url { info = await FluidArtworkCache.shared.info(for: url) }
            }
            guard let info, !Task.isCancelled else { return }
            await MainActor.run { renderer.apply(info) }
        }
    }
}

// MARK: - the lyrics background

/// The background behind every lyric style on the lock screen: the fluid gradient, with Settings' screen darkening on
/// top so the words stay easy to read.
struct LyricsFluidBackdrop: View {
    let url: URL?
    var paused: Bool = false
    @ObservedObject private var s = SettingsStore.shared

    var body: some View {
        ZStack {
            FluidAlbumGradientView(artworkURL: url, blur: s.fluidBlur, paused: paused)
            Color.black.opacity(0.14 + 0.30 * s.lockDim)
        }
    }
}

/// "Direct": the album cover as it is, filling the screen. No blur, no motion, no effect.
struct DirectLyricsBackdrop: View {
    let url: URL?
    @ObservedObject private var s = SettingsStore.shared

    var body: some View {
        ZStack {
            Color.black
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                default: Color.clear
                }
            }
            // only enough darkening for the words to read, from the same Settings slider
            Color.black.opacity(s.lockDim * 0.45)
        }
        .clipped()
    }
}

/// Picks the background for the lyrics from Settings > Lyrics > Background. `classic` is each style's own original backdrop.
struct LyricsBackdrop<Classic: View>: View {
    let url: URL?
    var paused: Bool = false
    @ViewBuilder var classic: () -> Classic
    @ObservedObject private var s = SettingsStore.shared

    var body: some View {
        switch s.lyricBgStyle {
        case 1: LyricsFluidBackdrop(url: url, paused: paused)
        case 2: DirectLyricsBackdrop(url: url)
        case 3: Color.white            // plain white; the words are drawn dark on it (see LockScreenView.light)
        case 4: Color.black            // plain black
        default: classic()
        }
    }
}
