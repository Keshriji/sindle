import AppKit
import CoreText
import simd

// ChromeGlyphField: turns one word into the texture the chrome shader reads. Built once per word on a background queue
// and cached by ChromeWordRenderer, so nothing here runs per frame.
//
// Four 16-bit channels per texel (RGBA16 unorm):
//   R  signed distance to the letter edge, positive inside, scaled to +-0.30 em, stored as 0...1 around 0.5
//   G  local inflate radius: the half-thickness of the stroke here, as a share of the biggest bevel (0.215 em).
//      The shader's bevel is a quarter circle of this radius, so thin strokes become round tubes and fat strokes
//      get a round shoulder with a flat middle. This is what makes the letters look blown up rather than cut out.
//   B  the shape blurred a little (0.05 em): a pillow that leans each stroke's upper half up and its lower half down
//   A  the shape blurred a lot (0.16 em): ambient occlusion and bloom

// MARK: - the typeface

enum ChromeTypeface {
    /// The size the field is rasterised at, in pixels per em. The shader scales it to any display size.
    static let em: CGFloat = 256
    /// Letter spacing added so the inflated letters do not fuse together, in em.
    static let tracking: CGFloat = 0.032
    /// The reference's letters are wider and lower than a normal heavy font's, so the ink is stretched sideways by this much.
    static let stretch: CGFloat = 1.12

    /// 0 = rounded heavy (SF Rounded Black, then Arial Rounded), 1 = Cooper Black if it is installed, else rounded.
    static func font(size: CGFloat, face: Int) -> NSFont {
        if face == 1 {
            for name in ["CooperBlackStd", "Cooper Black", "CooperBlack", "CooperBlackStd-Regular", "Cooper Std Black"] {
                if let f = NSFont(name: name, size: size) { return f }
            }
        }
        let base: NSFont = NSFont.systemFont(ofSize: size, weight: .black)
        if let d = base.fontDescriptor.withDesign(.rounded), let rounded = NSFont(descriptor: d, size: size) {
            return rounded
        }
        if let f = NSFont(name: "ArialRoundedMTBold", size: size) { return f }
        return base
    }

    static func line(_ text: String, size: CGFloat, face: Int) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font(size: size, face: face),
            .kern: tracking * size,
            .foregroundColor: NSColor.white
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    /// Width of a word in em, used by the layout to size it before its texture exists.
    static func advanceEm(_ text: String, face: Int) -> CGFloat {
        let l: CTLine = line(text, size: em, face: face)
        let w: Double = CTLineGetTypographicBounds(l, nil, nil, nil)
        return CGFloat(w) / em * stretch + 0.16      // the inflation adds roughly this much to the ink
    }
}

// MARK: - hashing

enum ChromeHash {
    /// A repeatable number in 0...1 for a seed and a salt. The same word always gets the same sparkle spots and phases.
    static func unit(_ seed: Int, _ salt: Int) -> Double {
        let v: Double = sin(Double(seed) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - floor(v)
    }

    static func seed(of text: String) -> Int {
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 {
            h ^= UInt64(b)
            h = h &* 1099511628211
        }
        return Int(h % 1_000_003)
    }
}

// MARK: - the field

struct ChromeGlyphField {
    static let radiusMax: Float = 0.215          // em, biggest bevel radius
    static let fatten: Float = 0.040             // em, how much heavier than the font itself
    static let rounding: Float = 0.030           // em, blur applied to the distance before inflating: rounds every corner
    static let range: Float = 0.30               // em, distance range stored in R

    let width: Int
    let height: Int
    let pixels: [UInt16]                         // RGBA interleaved, row 0 is the top
    let letterCount: Int
    let boundaries: [Float]                      // u of each pen position between letters (count = letterCount - 1)
    let pivots: [Float]                          // u of the middle of each letter's advance
    let rowTop: Float                            // v of the first row with ink
    let rowBottom: Float                         // v of the last row with ink
    let sparkles: [SIMD2<Float>]                 // uv spots on up-and-left facing bevels, where a glint looks natural
    let advanceEm: CGFloat

    // MARK: building

    static func build(text: String, face: Int) -> ChromeGlyphField? {
        let em: CGFloat = ChromeTypeface.em
        let line: CTLine = ChromeTypeface.line(text, size: em, face: face)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let advance: CGFloat = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        if advance < 1 { return nil }

        let pad: Int = Int(ceil(em * 0.32))
        let w: Int = Int(ceil(advance * ChromeTypeface.stretch)) + pad * 2
        let h: Int = Int(ceil(ascent + descent)) + pad * 2
        if w < 8 || h < 8 || w > 6000 || h > 2000 { return nil }

        // 1. rasterise the text into an 8-bit mask
        var mask: [UInt8] = [UInt8](repeating: 0, count: w * h)
        let drew: Bool = mask.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSmoothing(false)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.translateBy(x: CGFloat(pad), y: 0)
            ctx.scaleBy(x: ChromeTypeface.stretch, y: 1)
            ctx.textPosition = CGPoint(x: 0, y: CGFloat(pad) + descent)
            CTLineDraw(line, ctx)
            return true
        }
        if !drew { return nil }

        let n: Int = w * h
        var inside: [Bool] = [Bool](repeating: false, count: n)
        for i in 0..<n { inside[i] = mask[i] > 127 }

        // 2. signed distance, rounded and inflated
        let dIn: [Float] = distance(toSet: inside.map { !$0 }, w, h)       // for inside pixels: distance to the outside
        let dOut: [Float] = distance(toSet: inside, w, h)                  // for outside pixels: distance to the ink
        var sd: [Float] = [Float](repeating: 0, count: n)
        for i in 0..<n { sd[i] = inside[i] ? dIn[i] - 0.5 : -(dOut[i] - 0.5) }
        blur(&sd, w, h, sigma: Float(em) * rounding)
        let grow: Float = Float(em) * fatten
        for i in 0..<n { sd[i] += grow }

        // 3. local inflate radius: dilate the inside distance, smooth it (computed at quarter size, it is very smooth)
        let rMax: Float = Float(em) * radiusMax
        let radius: [Float] = inflateRadius(sd, w, h, maxRadius: rMax)

        // 4. the two blurred copies of the shape
        var cover: [Float] = [Float](repeating: 0, count: n)
        for i in 0..<n { cover[i] = sd[i] > 0 ? 1 : 0 }
        var pillow: [Float] = cover
        blur(&pillow, w, h, sigma: Float(em) * 0.05)
        var halo: [Float] = cover
        blur(&halo, w, h, sigma: Float(em) * 0.16)

        // 5. pack
        let span: Float = Float(em) * range
        var out: [UInt16] = [UInt16](repeating: 0, count: n * 4)
        var top: Int = h
        var bottom: Int = 0
        for y in 0..<h {
            for x in 0..<w {
                let i: Int = y * w + x
                let s: Float = sd[i]
                if s > 0 {
                    if y < top { top = y }
                    if y > bottom { bottom = y }
                }
                let r: Float = min(max(s / span * 0.5 + 0.5, 0), 1)
                let g: Float = min(max(radius[i] / rMax, 0), 1)
                out[i * 4] = UInt16(r * 65535 + 0.5)
                out[i * 4 + 1] = UInt16(g * 65535 + 0.5)
                out[i * 4 + 2] = UInt16(min(max(pillow[i], 0), 1) * 65535 + 0.5)
                out[i * 4 + 3] = UInt16(min(max(halo[i], 0), 1) * 65535 + 0.5)
            }
        }
        if bottom <= top { return nil }

        // 6. letters: where each one's advance starts, so the renderer can move them independently
        var starts: [CGFloat] = []
        var idx: String.Index = text.startIndex
        while idx < text.endIndex {
            let u16: Int = text.utf16.distance(from: text.utf16.startIndex, to: idx)
            starts.append(CTLineGetOffsetForStringIndex(line, u16, nil))
            idx = text.index(after: idx)
        }
        var bounds: [Float] = []
        var pivots: [Float] = []
        let fw: Float = Float(w)
        for k in 0..<starts.count {
            let a: CGFloat = starts[k]
            let b: CGFloat = k + 1 < starts.count ? starts[k + 1] : advance
            pivots.append(Float(CGFloat(pad) + (a + b) / 2 * ChromeTypeface.stretch) / fw)
            if k > 0 { bounds.append(Float(CGFloat(pad) + a * ChromeTypeface.stretch) / fw) }
        }

        // 7. sparkle spots: rim pixels whose edge faces up and to the left
        let spots: [SIMD2<Float>] = sparkleSpots(sd, radius, w, h, seed: ChromeHash.seed(of: text), rMax: rMax)

        return ChromeGlyphField(width: w, height: h, pixels: out, letterCount: max(starts.count, 1), boundaries: bounds,
                                pivots: pivots.isEmpty ? [0.5] : pivots,
                                rowTop: Float(top) / Float(h), rowBottom: Float(bottom) / Float(h),
                                sparkles: spots, advanceEm: advance * ChromeTypeface.stretch / em)
    }

    // MARK: sparkle spots

    private static func sparkleSpots(_ sd: [Float], _ radius: [Float], _ w: Int, _ h: Int, seed: Int, rMax: Float) -> [SIMD2<Float>] {
        var found: [SIMD2<Float>] = []
        let step: Int = 5
        var y: Int = 2
        while y < h - 2 {
            var x: Int = 2
            while x < w - 2 {
                let i: Int = y * w + x
                let s: Float = sd[i]
                let r: Float = radius[i]
                if s > r * 0.15 && s < r * 0.65 && r > 6 {
                    let gx: Float = (sd[i + 1] - sd[i - 1]) * 0.5
                    let gy: Float = (sd[i + w] - sd[i - w]) * 0.5
                    // the inside lies down and to the right of the edge, so the bevel faces up and to the left
                    if gx > 0.35 && gy > 0.35 {
                        found.append(SIMD2<Float>(Float(x) / Float(w), Float(y) / Float(h)))
                    }
                }
                x += step
            }
            y += step
        }
        if found.isEmpty { return [] }
        var picked: [SIMD2<Float>] = []
        let want: Int = min(9, found.count)
        for k in 0..<want {
            let j: Int = Int(ChromeHash.unit(seed, k * 31 + 7) * Double(found.count)) % found.count
            picked.append(found[j])
        }
        return picked
    }

    // MARK: distance transform (Felzenszwalb and Huttenlocher, exact Euclidean)

    /// For every pixel, the distance to the nearest pixel where `set` is true.
    private static func distance(toSet set: [Bool], _ w: Int, _ h: Int) -> [Float] {
        let inf: Double = 1e20
        var grid: [Double] = [Double](repeating: inf, count: w * h)
        for i in 0..<(w * h) where set[i] { grid[i] = 0 }

        let m: Int = max(w, h)
        var f: [Double] = [Double](repeating: 0, count: m)
        var d: [Double] = [Double](repeating: 0, count: m)
        var v: [Int] = [Int](repeating: 0, count: m)
        var z: [Double] = [Double](repeating: 0, count: m + 1)

        // columns
        for x in 0..<w {
            for y in 0..<h { f[y] = grid[y * w + x] }
            edt1D(&f, &d, &v, &z, h)
            for y in 0..<h { grid[y * w + x] = d[y] }
        }
        // rows
        for y in 0..<h {
            for x in 0..<w { f[x] = grid[y * w + x] }
            edt1D(&f, &d, &v, &z, w)
            for x in 0..<w { grid[y * w + x] = d[x] }
        }
        var out: [Float] = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { out[i] = Float(grid[i].squareRoot()) }
        return out
    }

    private static func edt1D(_ f: inout [Double], _ d: inout [Double], _ v: inout [Int], _ z: inout [Double], _ n: Int) {
        var k: Int = 0
        v[0] = 0
        z[0] = -1e30
        z[1] = 1e30
        if n > 1 {
            for q in 1..<n {
                var s: Double = ((f[q] + Double(q * q)) - (f[v[k]] + Double(v[k] * v[k]))) / Double(2 * q - 2 * v[k])
                while s <= z[k] {
                    k -= 1
                    s = ((f[q] + Double(q * q)) - (f[v[k]] + Double(v[k] * v[k]))) / Double(2 * q - 2 * v[k])
                }
                k += 1
                v[k] = q
                z[k] = s
                z[k + 1] = 1e30
            }
        }
        k = 0
        for q in 0..<n {
            while z[k + 1] < Double(q) { k += 1 }
            let dq: Double = Double(q - v[k])
            d[q] = dq * dq + f[v[k]]
        }
    }

    // MARK: blur (three box passes approximate a Gaussian)

    private static func boxSizes(_ sigma: Float, passes n: Int) -> [Int] {
        let ideal: Float = (12 * sigma * sigma / Float(n) + 1).squareRoot()
        var wl: Int = Int(floor(ideal))
        if wl % 2 == 0 { wl -= 1 }
        let wu: Int = wl + 2
        let mIdeal: Float = (12 * sigma * sigma - Float(n * wl * wl) - 4 * Float(n * wl) - 3 * Float(n)) / (-4 * Float(wl) - 4)
        let m: Int = Int(mIdeal.rounded())
        var out: [Int] = []
        for i in 0..<n { out.append(i < m ? wl : wu) }
        return out
    }

    private static func blur(_ a: inout [Float], _ w: Int, _ h: Int, sigma: Float) {
        if sigma < 0.5 { return }
        var tmp: [Float] = a
        for size in boxSizes(sigma, passes: 3) {
            let r: Int = max((size - 1) / 2, 0)
            boxH(a, &tmp, w, h, r)
            boxV(tmp, &a, w, h, r)
        }
    }

    private static func boxH(_ src: [Float], _ dst: inout [Float], _ w: Int, _ h: Int, _ r: Int) {
        if r == 0 { dst = src; return }
        let inv: Float = 1 / Float(2 * r + 1)
        for y in 0..<h {
            let row: Int = y * w
            var sum: Float = 0
            for k in -r...r { sum += src[row + min(max(k, 0), w - 1)] }
            for x in 0..<w {
                dst[row + x] = sum * inv
                sum += src[row + min(x + r + 1, w - 1)] - src[row + max(x - r, 0)]
            }
        }
    }

    private static func boxV(_ src: [Float], _ dst: inout [Float], _ w: Int, _ h: Int, _ r: Int) {
        if r == 0 { dst = src; return }
        let inv: Float = 1 / Float(2 * r + 1)
        for x in 0..<w {
            var sum: Float = 0
            for k in -r...r { sum += src[min(max(k, 0), h - 1) * w + x] }
            for y in 0..<h {
                dst[y * w + x] = sum * inv
                sum += src[min(y + r + 1, h - 1) * w + x] - src[max(y - r, 0) * w + x]
            }
        }
    }

    // MARK: inflate radius

    /// The half-thickness of the stroke at each pixel: the biggest inside-distance nearby, smoothed, clamped.
    private static func inflateRadius(_ sd: [Float], _ w: Int, _ h: Int, maxRadius: Float) -> [Float] {
        let q: Int = 4
        let sw: Int = (w + q - 1) / q
        let sh: Int = (h + q - 1) / q
        var small: [Float] = [Float](repeating: 0, count: sw * sh)
        for y in 0..<sh {
            for x in 0..<sw {
                small[y * sw + x] = max(sd[min(y * q, h - 1) * w + min(x * q, w - 1)], 0)
            }
        }
        let rk: Int = Int(maxRadius / Float(q)) + 1
        // separable max filter
        var tmp: [Float] = small
        for y in 0..<sh {
            for x in 0..<sw {
                var m: Float = 0
                let a: Int = max(x - rk, 0)
                let b: Int = min(x + rk, sw - 1)
                for k in a...b { m = max(m, small[y * sw + k]) }
                tmp[y * sw + x] = m
            }
        }
        var dil: [Float] = tmp
        for y in 0..<sh {
            for x in 0..<sw {
                var m: Float = 0
                let a: Int = max(y - rk, 0)
                let b: Int = min(y + rk, sh - 1)
                for k in a...b { m = max(m, tmp[k * sw + x]) }
                dil[y * sw + x] = m
            }
        }
        blur(&dil, sw, sh, sigma: Float(rk) * 0.45)
        // bilinear upsample
        var out: [Float] = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let fy: Float = Float(y) / Float(q)
            let y0: Int = min(Int(fy), sh - 1)
            let y1: Int = min(y0 + 1, sh - 1)
            let ty: Float = fy - Float(y0)
            for x in 0..<w {
                let fx: Float = Float(x) / Float(q)
                let x0: Int = min(Int(fx), sw - 1)
                let x1: Int = min(x0 + 1, sw - 1)
                let tx: Float = fx - Float(x0)
                let top: Float = dil[y0 * sw + x0] * (1 - tx) + dil[y0 * sw + x1] * tx
                let bot: Float = dil[y1 * sw + x0] * (1 - tx) + dil[y1 * sw + x1] * tx
                out[y * w + x] = min(max(top * (1 - ty) + bot * ty, 2), maxRadius)
            }
        }
        return out
    }
}
