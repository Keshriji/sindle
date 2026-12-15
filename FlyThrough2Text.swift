import AppKit
import Metal
import CoreGraphics

// Fly Through 2: words as textures.
//
// Each word is drawn once with Core Text into a grey bitmap (white on black) and uploaded as two Metal textures:
//   sharp  the word itself, full resolution, with a mip chain so small queued words do not shimmer
//   halo   the same shape blurred, at a quarter of the resolution: the restrained glow, and the soft look of a word
//          that is going out of focus as it passes the camera
// The geometry is never rebuilt per frame; the shader only moves, stretches and blurs these textures.

enum Fly2Font {
    /// Apple's system font. The reference is SF Pro Heavy with tight tracking: `weight` is on AppKit's scale
    /// (0.56 heavy, 0.62 black; the reference sits at about 0.58).
    static func ns(_ size: CGFloat, weight: Double) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: NSFont.Weight(rawValue: CGFloat(weight)))
    }
}

struct Fly2Glyph {
    let sharp: MTLTexture
    let halo: MTLTexture
    let width: Float            // texture size in pixels
    let height: Float
    let anchorY: Float          // from the texture's centre down to the word's optical centre, in pixels
}

final class KineticWordRenderer {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var cache: [Int: Fly2Glyph] = [:]
    private var key: String = ""
    private var builds: Int = 0
    private let buildBudget: Int = 3        // words built per frame, so a burst of short words cannot stall a frame

    init(device: MTLDevice, queue: MTLCommandQueue) {
        self.device = device
        self.queue = queue
    }

    /// Call at the start of every frame. If the size or weight changed, the textures are drawn again.
    func beginFrame(emPixels: CGFloat, weight: Double) {
        let k: String = "\(Int(emPixels.rounded()))|\(weight)"
        if k != key { cache.removeAll(); key = k }
        builds = 0
    }

    /// Forgets words far from the ones being drawn.
    func trim(keeping range: Range<Int>) {
        let lo: Int = range.lowerBound - 6
        let hi: Int = range.upperBound + 10
        if cache.count > 24 { cache = cache.filter { $0.key >= lo && $0.key <= hi } }
    }

    func glyph(for word: Fly2Word, emPixels: CGFloat, weight: Double) -> Fly2Glyph? {
        if let g = cache[word.id] { return g }
        if builds >= buildBudget { return nil }
        builds += 1
        guard let g = build(word, em: emPixels * CGFloat(word.fit), weight: weight) else { return nil }
        cache[word.id] = g
        return g
    }

    // MARK: drawing the word

    private func build(_ word: Fly2Word, em fs: CGFloat, weight: Double) -> Fly2Glyph? {
        let font: NSFont = Fly2Font.ns(fs, weight: weight)
        let main: String = word.hasBadge ? String(word.text.dropLast()) : word.text
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: Double(Fly2Spec.tracking * fs)
        ]
        let tw: CGFloat = ceil((main as NSString).size(withAttributes: attrs).width)
        let asc: CGFloat = font.ascender
        let desc: CGFloat = -font.descender
        let gap: CGFloat = fs * 0.12
        let bd: CGFloat = fs * 0.46                  // the "?" badge: a white circle with a dark question mark
        let extra: CGFloat = word.hasBadge ? gap + bd : 0
        let pad: Int = 4 * Int(ceil(fs * 0.08))      // room for the glow; a multiple of 4 for the quarter-size halo
        var W: Int = Int(ceil(tw + extra)) + 2 * pad
        var H: Int = Int(ceil(asc + desc)) + 2 * pad
        W = (W + 3) / 4 * 4
        H = (H + 3) / 4 * 4
        guard W > 8, H > 8, W <= 8192, H <= 8192 else { return nil }

        var bytes = [UInt8](repeating: 0, count: W * H)
        let drew: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            (main as NSString).draw(at: NSPoint(x: CGFloat(pad), y: CGFloat(pad)), withAttributes: attrs)
            if word.hasBadge {
                let cx: CGFloat = CGFloat(pad) + tw + gap + bd / 2
                let cy: CGFloat = CGFloat(pad) + desc + font.xHeight * 0.5 + fs * 0.02
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: cx - bd / 2, y: cy - bd / 2, width: bd, height: bd))
                let qf: NSFont = NSFont.systemFont(ofSize: bd * 0.78, weight: .heavy)
                let qa: [NSAttributedString.Key: Any] = [.font: qf, .foregroundColor: NSColor.black]
                let qs: NSSize = ("?" as NSString).size(withAttributes: qa)
                ("?" as NSString).draw(at: NSPoint(x: cx - qs.width / 2, y: cy - qs.height / 2), withAttributes: qa)
            }
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard drew else { return nil }

        // The halo: the shape averaged down to a quarter, then blurred three times (a close match for a Gaussian).
        let hw: Int = W / 4
        let hh: Int = H / 4
        var hf = [Float](repeating: 0, count: hw * hh)
        for y in 0..<hh {
            for x in 0..<hw {
                var sum: Int = 0
                for dy in 0..<4 {
                    let row: Int = (y * 4 + dy) * W + x * 4
                    for dx in 0..<4 { sum += Int(bytes[row + dx]) }
                }
                hf[y * hw + x] = Float(sum) / (16 * 255)
            }
        }
        let radius: Int = max(1, Int((0.055 * fs / 4).rounded()))
        for _ in 0..<3 { KineticWordRenderer.boxBlur(&hf, hw, hh, radius) }
        var hb = [UInt8](repeating: 0, count: hw * hh)
        for k in 0..<hb.count { hb[k] = UInt8(min(255, max(0, hf[k] * 255 * 1.8))) }

        // Textures.
        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: W, height: H, mipmapped: true)
        sd.usage = [.shaderRead]
        let hd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: hw, height: hh, mipmapped: false)
        hd.usage = [.shaderRead]
        guard let st = device.makeTexture(descriptor: sd), let ht = device.makeTexture(descriptor: hd) else { return nil }
        st.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: bytes, bytesPerRow: W)
        ht.replace(region: MTLRegionMake2D(0, 0, hw, hh), mipmapLevel: 0, withBytes: hb, bytesPerRow: hw)
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: st)
            blit.endEncoding()
            cb.commit()
        }

        // The optical centre of the word (half a cap height above the baseline) is the point that sits at the pose.
        let opticalFromBottom: CGFloat = CGFloat(pad) + desc + font.capHeight * 0.5
        let anchor: Float = Float((CGFloat(H) - opticalFromBottom) - CGFloat(H) / 2)
        return Fly2Glyph(sharp: st, halo: ht, width: Float(W), height: Float(H), anchorY: anchor)
    }

    /// One pass of a box blur in both directions; the edges count as empty.
    private static func boxBlur(_ a: inout [Float], _ w: Int, _ h: Int, _ r: Int) {
        var tmp = [Float](repeating: 0, count: a.count)
        let inv: Float = 1 / Float(2 * r + 1)
        for y in 0..<h {
            let row: Int = y * w
            var sum: Float = 0
            for x in 0...r where x < w { sum += a[row + x] }
            for x in 0..<w {
                tmp[row + x] = sum * inv
                let add: Int = x + r + 1
                let rem: Int = x - r
                if add < w { sum += a[row + add] }
                if rem >= 0 { sum -= a[row + rem] }
            }
        }
        for x in 0..<w {
            var sum: Float = 0
            for y in 0...r where y < h { sum += tmp[y * w + x] }
            for y in 0..<h {
                a[y * w + x] = sum * inv
                let add: Int = y + r + 1
                let rem: Int = y - r
                if add < h { sum += tmp[add * w + x] }
                if rem >= 0 { sum -= tmp[rem * w + x] }
            }
        }
    }
}
