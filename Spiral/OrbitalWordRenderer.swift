import AppKit
import CoreText
import Metal
import QuartzCore
import simd

// OrbitalWordRenderer: the Metal side of Spiral. It rasterises each word once into a mip-mapped one-channel texture
// (so the depth blur is just a lower mip level), keeps the last few, and draws a frame: the faint rings first, then the
// words far to near, each one a strip that DepthBlurShader bends around the orbit.

/// The typeface. Spec: heavy rounded sans (SF Pro Rounded Heavy), falling back to Arial Rounded MT Bold.
enum OrbitalTypeface {
    /// Font size the textures are rasterised at.
    static let raster: CGFloat = 128
    /// Empty texels kept around the word for the blur, the thickness and the glow.
    static let pad: Int = 40
    static let maxTexture: Int = 4096

    static func font(size: CGFloat) -> NSFont {
        let base: NSFont = NSFont.systemFont(ofSize: size, weight: .heavy)
        if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
        return NSFont(name: "ArialRoundedMTBold", size: size) ?? base
    }

    static func line(_ text: String, size: CGFloat) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size: size), .foregroundColor: NSColor.white]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    /// Width of the word as a multiple of the font size. This is what layout uses to space and size words.
    static func advanceEm(_ text: String) -> CGFloat {
        let ln: CTLine = line(text, size: 100)
        return CGFloat(CTLineGetTypographicBounds(ln, nil, nil, nil)) / 100
    }
}

final class OrbitalGlyph {
    let texture: MTLTexture
    let width: Int
    let height: Int
    let fontSize: CGFloat           // the size this one was rasterised at (smaller than the usual for very long words)
    let baselineV: Float            // where the baseline sits in the texture, 0 at the top, 1 at the bottom
    init(texture: MTLTexture, width: Int, height: Int, fontSize: CGFloat, baselineV: Float) {
        self.texture = texture
        self.width = width
        self.height = height
        self.fontSize = fontSize
        self.baselineV = baselineV
    }
}

/// One word to draw.
struct SpiralDrawWord {
    var text: String
    var pose: OrbitalPose
}

struct SpiralFrame {
    var words: [SpiralDrawWord]
    var geometry: SpiralGeometry
    var scale: CGFloat
    var ring: Float                 // how visible the rings are, 0...1
}

final class OrbitalWordRenderer {
    static let shared: OrbitalWordRenderer? = OrbitalWordRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let wordPipeline: MTLRenderPipelineState
    private let ringPipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState

    // Everything below is touched from the main thread only (the stage controller's timer runs there).
    private var cache: [String: OrbitalGlyph] = [:]
    private var recent: [String] = []
    private let capacity: Int = 28
    private var pressure: DispatchSourceMemoryPressure?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library: MTLLibrary = try device.makeLibrary(source: DepthBlurShader.source, options: nil)

            func descriptor(_ v: String, _ f: String) -> MTLRenderPipelineDescriptor {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: v)
                d.fragmentFunction = library.makeFunction(name: f)
                let a = d.colorAttachments[0]!
                a.pixelFormat = .bgra8Unorm
                a.isBlendingEnabled = true
                a.rgbBlendOperation = .add
                a.alphaBlendOperation = .add
                a.sourceRGBBlendFactor = .one                       // the shaders output premultiplied colour
                a.sourceAlphaBlendFactor = .one
                a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return d
            }
            wordPipeline = try device.makeRenderPipelineState(descriptor: descriptor("spiral_v", "spiral_f"))
            ringPipeline = try device.makeRenderPipelineState(descriptor: descriptor("ring_v", "ring_f"))

            let sd = MTLSamplerDescriptor()
            sd.minFilter = .linear
            sd.magFilter = .linear
            sd.mipFilter = .linear
            sd.sAddressMode = .clampToZero                          // outside the texture is empty, so smears fade out
            sd.tAddressMode = .clampToZero
            guard let smp = device.makeSamplerState(descriptor: sd) else { return nil }
            sampler = smp
        } catch {
            NSLog("Spindle Spiral: the shader did not compile: \(error)")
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

    /// The word's texture, built now if it is not cached. A word at this size takes well under a millisecond.
    func glyph(_ text: String) -> OrbitalGlyph? {
        if let hit = cache[text] {
            if recent.last != text {
                if let i = recent.firstIndex(of: text) { recent.remove(at: i) }
                recent.append(text)
            }
            return hit
        }
        guard let made = build(text) else { return nil }
        cache[text] = made
        recent.append(text)
        while recent.count > capacity {
            let old: String = recent.removeFirst()
            cache.removeValue(forKey: old)
        }
        return made
    }

    private func build(_ text: String) -> OrbitalGlyph? {
        let pad: Int = OrbitalTypeface.pad
        var size: CGFloat = OrbitalTypeface.raster
        var ln: CTLine = OrbitalTypeface.line(text, size: size)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        var adv: CGFloat = CGFloat(CTLineGetTypographicBounds(ln, &ascent, &descent, &leading))
        let limit: CGFloat = CGFloat(OrbitalTypeface.maxTexture - 2 * pad)
        if adv > limit {                                            // a very long word: rasterise it smaller, it is scaled back up
            size = size * limit / adv
            ln = OrbitalTypeface.line(text, size: size)
            adv = CGFloat(CTLineGetTypographicBounds(ln, &ascent, &descent, &leading))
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
            cb.commit()                                             // later frames queue behind this on the same queue
        }
        // memory row 0 is the top of the image, so the baseline is (pad + descent) up from the bottom
        let baselineV: Float = Float(CGFloat(height) - (CGFloat(pad) + descent)) / Float(height)
        return OrbitalGlyph(texture: tex, width: width, height: height, fontSize: size, baselineV: baselineV)
    }

    // MARK: drawing

    /// Draws one frame into the layer's next drawable.
    @discardableResult
    func render(_ frame: SpiralFrame, into layer: CAMetalLayer) -> Bool {
        guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { return false }

        let s: Float = Float(frame.scale)
        let vw: Float = Float(drawable.texture.width)
        let vh: Float = Float(drawable.texture.height)
        let g: SpiralGeometry = frame.geometry
        let cx: Float = Float(g.center.x) * s
        let cy: Float = Float(g.center.y) * s

        // the rings and the soft light behind the orbit
        var ring = SpiralRingUniforms()
        ring.geom = SIMD4<Float>(cx, cy, vw, vh)
        ring.radii = SIMD4<Float>(Float(g.rhoOut) * s, Float(g.rhoIn) * s, max(1.1 * s, 1), 0)
        ring.strength = SIMD4<Float>(0.30 * frame.ring, 0.22 * frame.ring, 0, 0)
        enc.setRenderPipelineState(ringPipeline)
        enc.setVertexBytes(&ring, length: MemoryLayout<SpiralRingUniforms>.stride, index: 0)
        enc.setFragmentBytes(&ring, length: MemoryLayout<SpiralRingUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        enc.setRenderPipelineState(wordPipeline)
        enc.setFragmentSamplerState(sampler, index: 0)
        for word in frame.words {
            guard let glyph = self.glyph(word.text) else { continue }
            let p: OrbitalPose = word.pose
            let em: Float = Float(p.em)
            let toTexels: Float = Float(glyph.fontSize) / max(em, 1)          // points to texels
            let ppt: Float = em * s / Float(glyph.fontSize)                   // pixels per texel
            let w: Float = Float(glyph.width)
            let h: Float = Float(glyph.height)

            let bx: Float = p.blur.x * toTexels
            let by: Float = -p.blur.y * toTexels                              // texture y points down
            let smearLen: Float = (bx * bx + by * by).squareRoot()
            let padU: Float = 0.02 + abs(bx) / w
            let padV: Float = 0.02 + abs(by) / h
            let lod: Float = max(p.lod, smearLen > 1 ? 0.6 * log2(max(smearLen / 12, 1)) : 0)
            let dep: Float = 0.05 * Float(glyph.fontSize)

            var u = SpiralWordUniforms()
            u.geom = SIMD4<Float>(cx, cy, Float(p.rho) * s, Float(p.beta))
            u.view = SIMD4<Float>(vw, vh, ppt, 0.08)
            u.tex = SIMD4<Float>(w, h, glyph.baselineV, 0.30 * em * s)
            u.pad = SIMD4<Float>(padU, padV, bx, by)
            u.color = SIMD4<Float>(1.0, 0.985, 0.94, p.alpha)
            u.look = SIMD4<Float>(lod, p.depth, 0.22 * (1 - 0.5 * p.depth), 0.55)
            u.ext = SIMD4<Float>(-dep, dep, -3, 9)

            enc.setVertexBytes(&u, length: MemoryLayout<SpiralWordUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<SpiralWordUniforms>.stride, index: 0)
            enc.setFragmentTexture(glyph.texture, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: (DepthBlurShader.columns + 1) * 2)
        }
        enc.endEncoding()
        command.present(drawable)
        command.commit()
        return true
    }
}
