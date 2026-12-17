import AppKit
import CoreText
import Metal
import QuartzCore
import simd

// WellWordRenderer: the Metal side of Well. It rasterises each word once into a mip-mapped one-channel texture
// (Core Text, exact typographic bounds), keeps the last few, and draws a frame of layers with KineticShader. The layer
// has no background: it clears to fully transparent, so whatever the app draws behind it shows through.

enum KineticTypeface {
    /// Font size the textures are rasterised at: big enough that the settled word is crisp on a Retina screen.
    static let raster: CGFloat = 320
    static let pad: Int = 56
    static let maxTexture: Int = 4096

    /// Face 0: the system's bold (SF Pro), which is what the reference's flat-ended letters are. Face 1: SF Rounded Heavy,
    /// falling back to Arial Rounded MT Bold.
    static func font(size: CGFloat, face: Int) -> NSFont {
        if face == 1 {
            let heavy: NSFont = NSFont.systemFont(ofSize: size, weight: .heavy)
            if let d = heavy.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
            return NSFont(name: "ArialRoundedMTBold", size: size) ?? heavy
        }
        return NSFont.systemFont(ofSize: size, weight: .bold)
    }

    static func line(_ text: String, size: CGFloat, face: Int) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font(size: size, face: face),
            .foregroundColor: NSColor.white,
            .kern: -0.012 * size                                      // compact spacing, as in the reference
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    /// The word's typographic width as a multiple of the font size. Layout uses this to fit long words.
    static func advanceEm(_ text: String, face: Int) -> CGFloat {
        let ln: CTLine = line(text, size: 100, face: face)
        let w: Double = CTLineGetTypographicBounds(ln, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(ln)
        return CGFloat(w) / 100
    }
}

final class KineticGlyph {
    let texture: MTLTexture
    let width: Int
    let height: Int
    let fontSize: CGFloat           // the size it was rasterised at (smaller for very long words)
    let anchorY: Float              // row (from the top) of the word's visual centre
    init(texture: MTLTexture, width: Int, height: Int, fontSize: CGFloat, anchorY: Float) {
        self.texture = texture
        self.width = width
        self.height = height
        self.fontSize = fontSize
        self.anchorY = anchorY
    }
}

final class WellWordRenderer {
    static let shared: WellWordRenderer? = WellWordRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState

    // main thread only (the stage controller's timer runs there)
    private var cache: [String: KineticGlyph] = [:]
    private var recent: [String] = []
    private let capacity: Int = 24
    private var pressure: DispatchSourceMemoryPressure?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library: MTLLibrary = try device.makeLibrary(source: KineticShader.source, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "kinetic_v")
            d.fragmentFunction = library.makeFunction(name: "kinetic_f")
            let a = d.colorAttachments[0]!
            a.pixelFormat = .bgra8Unorm
            a.isBlendingEnabled = true
            a.rgbBlendOperation = .add
            a.alphaBlendOperation = .add
            a.sourceRGBBlendFactor = .one                             // premultiplied output
            a.sourceAlphaBlendFactor = .one
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: d)

            let sd = MTLSamplerDescriptor()
            sd.minFilter = .linear
            sd.magFilter = .linear
            sd.mipFilter = .linear
            sd.sAddressMode = .clampToZero
            sd.tAddressMode = .clampToZero
            guard let smp = device.makeSamplerState(descriptor: sd) else { return nil }
            sampler = smp
        } catch {
            NSLog("Spindle Well: the shader did not compile: \(error)")
            return nil
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in self?.dropAll() }
        source.resume()
        pressure = source
    }

    deinit { pressure?.cancel() }

    func dropAll() {
        cache.removeAll()
        recent.removeAll()
    }

    // MARK: word textures

    func glyph(_ text: String, face: Int) -> KineticGlyph? {
        let k: String = "\(face)|\(text)"
        if let hit = cache[k] {
            if recent.last != k {
                if let i = recent.firstIndex(of: k) { recent.remove(at: i) }
                recent.append(k)
            }
            return hit
        }
        guard let made = build(text, face: face) else { return nil }
        cache[k] = made
        recent.append(k)
        while recent.count > capacity {
            let old: String = recent.removeFirst()
            cache.removeValue(forKey: old)
        }
        return made
    }

    private func build(_ text: String, face: Int) -> KineticGlyph? {
        let pad: Int = KineticTypeface.pad
        var size: CGFloat = KineticTypeface.raster
        var ln: CTLine = KineticTypeface.line(text, size: size, face: face)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        var adv: CGFloat = CGFloat(CTLineGetTypographicBounds(ln, &ascent, &descent, &leading) - CTLineGetTrailingWhitespaceWidth(ln))
        let limit: CGFloat = CGFloat(KineticTypeface.maxTexture - 2 * pad)
        if adv > limit {                                              // a very long word is rasterised smaller
            size = size * limit / adv
            ln = KineticTypeface.line(text, size: size, face: face)
            adv = CGFloat(CTLineGetTypographicBounds(ln, &ascent, &descent, &leading) - CTLineGetTrailingWhitespaceWidth(ln))
        }
        let width: Int = max(Int(ceil(adv)) + 2 * pad, 16)
        let height: Int = max(Int(ceil(ascent + descent)) + 2 * pad, 16)

        var bytes: [UInt8] = [UInt8](repeating: 0, count: width * height)
        let ok: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setShouldAntialias(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.textPosition = CGPoint(x: CGFloat(pad), y: CGFloat(pad) + descent)
            CTLineDraw(ln, ctx)
            return true
        }
        if !ok { return nil }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: true)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: width)
        }
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()                                               // later frames queue behind it
        }
        // memory row 0 is the top. The baseline is (pad + descent) above the bottom; the visual centre of a word sits
        // 0.31 em above the baseline, between the middle of the x-height and the middle of the capitals.
        let baselineRow: CGFloat = CGFloat(height) - (CGFloat(pad) + descent)
        let anchor: Float = Float(baselineRow - 0.31 * size)
        return KineticGlyph(texture: tex, width: width, height: height, fontSize: size, anchorY: anchor)
    }

    // MARK: drawing

    /// Draws one frame into the layer's next drawable. The drawable is cleared to transparent first.
    /// `color` is the lyric text colour, taken from the album artwork (defaults to white).
    @discardableResult
    func render(_ layers: [KineticLayer], scale: CGFloat, face: Int, color: OrbitRGB = .white, into layer: CAMetalLayer) -> Bool {
        guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { return false }

        let s: Float = Float(scale)
        let vw: Float = Float(drawable.texture.width)
        let vh: Float = Float(drawable.texture.height)
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentSamplerState(sampler, index: 0)

        for item in layers {
            guard let glyph = self.glyph(item.text, face: face) else { continue }
            let ppt: Float = Float(item.em) * s / Float(glyph.fontSize)             // pixels per texel
            if ppt <= 0.0005 { continue }
            let w: Float = Float(glyph.width)
            let h: Float = Float(glyph.height)
            let smx: Float = item.smear.x * s
            let smy: Float = item.smear.y * s
            let smearLen: Float = (smx * smx + smy * smy).squareRoot()

            // the quad covers the word at its biggest during the exposure, plus the slide
            let grow: Float = max(1, exp(-item.zoom))
            let hw: Float = w * 0.5 * ppt * grow + abs(smx) + 8
            let hh: Float = h * 0.5 * ppt * grow + abs(smy) + 8

            // a blurrier mip wherever the eight samples are far apart, so a long smear is smooth, not stepped
            let spread: Float = smearLen / ppt + (1 - exp(-abs(item.zoom))) * w * 0.5
            let bias: Float = max(0, log2(max(spread / 7, 1))) * 0.5

            var u = KineticUniforms()
            u.view = SIMD4<Float>(vw, vh, 0, 0)
            u.place = SIMD4<Float>(Float(item.center.x) * s, Float(item.center.y) * s, Float(item.rotation), item.alpha)
            u.tex = SIMD4<Float>(w, h, glyph.anchorY, ppt)
            u.blur = SIMD4<Float>(smx, smy, item.zoom, bias)
            u.color = SIMD4<Float>(Float(color.r), Float(color.g), Float(color.b), 0.06)
            u.quad = SIMD4<Float>(hw, hh, 0, 0)

            enc.setVertexBytes(&u, length: MemoryLayout<KineticUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<KineticUniforms>.stride, index: 0)
            enc.setFragmentTexture(glyph.texture, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        enc.endEncoding()
        command.present(drawable)
        command.commit()
        return true
    }
}
