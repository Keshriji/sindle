import AppKit
import Metal

// Globe: text as textures. A whole lyric line is drawn once (Core Text, white on black) into a one-channel texture and
// the GPU bends it round the sphere; a word that is being sung gets its own bold texture, drawn the same way.
// Nothing is rebuilt per frame: textures are made when a line comes near the front and dropped when it is far behind.

struct GlobeTexture {
    let tex: MTLTexture
    let width: Float            // pixels, including the padding
    let height: Float
    let pad: Float              // padding on each side, pixels
    let anchorY: Float          // from the texture's centre down to the text's optical centre, pixels
}

final class GlobeTextCache {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var cache: [Int: GlobeTexture] = [:]
    private var key: String = ""
    private var builds: Int = 0
    private let budget: Int = 8                 // textures made per frame: a burst cannot stall a frame

    init(device: MTLDevice, queue: MTLCommandQueue) {
        self.device = device
        self.queue = queue
    }

    /// Start of every frame. If the size changed, the textures are drawn again at the new size.
    func beginFrame(emPixels: CGFloat) {
        let k: String = "\(Int(emPixels.rounded()))"
        if k != key { cache.removeAll(); key = k }
        builds = 0
    }

    /// Forgets lines far from the current one.
    func trim(keepingLines range: ClosedRange<Int>) {
        if cache.count < 40 { return }
        cache = cache.filter { entry in
            let line: Int = entry.key >= 1_000_000 ? (entry.key - 1_000_000) / 1000 : entry.key
            return range.contains(line)
        }
    }

    func line(_ l: GlobeLine, emPixels: CGFloat) -> GlobeTexture? {
        if let t = cache[l.index] { return t }
        if builds >= budget { return nil }
        builds += 1
        guard let t = build(l.text, em: emPixels, weight: GlobeSpec.regularWeight, padEm: 0.18) else { return nil }
        cache[l.index] = t
        return t
    }

    /// The bold texture of one word. Its padding is wide enough for the glow.
    func word(line: Int, index: Int, text: String, emPixels: CGFloat) -> GlobeTexture? {
        let k: Int = 1_000_000 + line * 1000 + index
        if let t = cache[k] { return t }
        if builds >= budget { return nil }
        builds += 1
        guard let t = build(text, em: emPixels, weight: GlobeSpec.activeWeight, padEm: 0.55) else { return nil }
        cache[k] = t
        return t
    }

    // MARK: drawing

    private func build(_ text: String, em fs: CGFloat, weight: Double, padEm: CGFloat) -> GlobeTexture? {
        let attrs: [NSAttributedString.Key: Any] = GlobeFont.attrs(fs, weight: weight)
        let font: NSFont = GlobeFont.ns(fs, weight: weight)
        let tw: CGFloat = ceil((text as NSString).size(withAttributes: attrs).width)
        let asc: CGFloat = font.ascender
        let desc: CGFloat = -font.descender
        let pad: Int = Int(ceil(fs * padEm))
        let W: Int = Int(tw) + 2 * pad
        let H: Int = Int(ceil(asc + desc)) + 2 * pad
        guard W > 8, H > 8, W <= 8192, H <= 8192 else { return nil }

        var bytes = [UInt8](repeating: 0, count: W * H)
        let drew: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            (text as NSString).draw(at: NSPoint(x: CGFloat(pad), y: CGFloat(pad)), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard drew else { return nil }

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: W, height: H, mipmapped: true)
        d.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: bytes, bytesPerRow: W)
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
        }
        // The optical centre of the text (half a cap height above the baseline) is the point that sits on the ring.
        let opticalFromBottom: CGFloat = CGFloat(pad) + desc + font.capHeight * 0.5
        let anchor: Float = Float((CGFloat(H) - opticalFromBottom) - CGFloat(H) / 2)
        return GlobeTexture(tex: tex, width: Float(W), height: Float(H), pad: Float(pad), anchorY: anchor)
    }
}
