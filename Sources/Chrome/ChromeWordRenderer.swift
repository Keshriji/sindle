import AppKit
import Metal
import QuartzCore
import simd

// ChromeWordRenderer: the Metal side. Owns the pipelines, builds and caches one texture per word (on a background
// queue, so a frame never waits for one), and draws a list of words with the chrome shader.
//
// A word is drawn as one quad per letter. All the quads of a word read the same texture; each one is weighted by a
// smooth window over its own stretch of the word, and the windows add up to exactly one everywhere, so the letters can
// be shifted and tilted independently (the shake) without seams or double-bright overlaps.

/// One word to draw this frame.
struct ChromeDrawWord {
    var text: String
    var key: Int                        // stable per word, for cache bookkeeping
    var centerX: CGFloat                // points
    var centerY: CGFloat
    var em: CGFloat                     // font size in points
    var alpha: Float
    var dim: Float
    var tint: SIMD4<Float>              // rgb + amount
    var depth: Float                    // extrusion in em
    var bloom: Float
    var curvature: Float
    var reflection: ChromeReflection
    var letters: (Int) -> ChromeLetterMotion
    var sparkleSize: Float = 1
}

struct ChromeFrame {
    var words: [ChromeDrawWord]
    var size: CGSize                    // points
    var scale: CGFloat                  // backing scale
}

final class ChromeGlyphEntry {
    let texture: MTLTexture
    let field: ChromeGlyphField
    init(texture: MTLTexture, field: ChromeGlyphField) {
        self.texture = texture
        self.field = field
    }
}

final class ChromeWordRenderer {
    static let shared: ChromeWordRenderer? = ChromeWordRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let facePipeline: MTLRenderPipelineState
    private let starPipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState

    private let buildQueue: DispatchQueue = DispatchQueue(label: "spindle.chrome.fields", qos: .userInitiated)
    private let lock: NSLock = NSLock()
    private var cache: [String: ChromeGlyphEntry] = [:]
    private var recent: [String] = []
    private var pending: Set<String> = []
    private let capacity: Int = 12
    private var pressure: DispatchSourceMemoryPressure?

    /// Called on the main queue when a texture finishes building, so the view can redraw if it was waiting.
    var onReady: (() -> Void)?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library: MTLLibrary = try device.makeLibrary(source: ChromeMaterialShader.source, options: nil)

            let face = MTLRenderPipelineDescriptor()
            face.vertexFunction = library.makeFunction(name: "chrome_v")
            face.fragmentFunction = library.makeFunction(name: "chrome_f")
            let fa = face.colorAttachments[0]!
            fa.pixelFormat = .bgra8Unorm
            fa.isBlendingEnabled = true
            fa.rgbBlendOperation = .add
            fa.alphaBlendOperation = .add
            fa.sourceRGBBlendFactor = .one                         // the shader outputs premultiplied colour
            fa.sourceAlphaBlendFactor = .one
            fa.destinationRGBBlendFactor = .oneMinusSourceAlpha
            fa.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            facePipeline = try device.makeRenderPipelineState(descriptor: face)

            let star = MTLRenderPipelineDescriptor()
            star.vertexFunction = library.makeFunction(name: "chrome_star_v")
            star.fragmentFunction = library.makeFunction(name: "chrome_star_f")
            let sa = star.colorAttachments[0]!
            sa.pixelFormat = .bgra8Unorm
            sa.isBlendingEnabled = true
            sa.rgbBlendOperation = .add
            sa.alphaBlendOperation = .add
            sa.sourceRGBBlendFactor = .one                         // additive: glints only ever add light
            sa.sourceAlphaBlendFactor = .one
            sa.destinationRGBBlendFactor = .one
            sa.destinationAlphaBlendFactor = .one
            starPipeline = try device.makeRenderPipelineState(descriptor: star)

            let sd = MTLSamplerDescriptor()
            sd.minFilter = .linear
            sd.magFilter = .linear
            sd.sAddressMode = .clampToEdge
            sd.tAddressMode = .clampToEdge
            guard let smp = device.makeSamplerState(descriptor: sd) else { return nil }
            sampler = smp
        } catch {
            NSLog("Spindle Chrome: the shader did not compile: \(error)")
            return nil
        }
        // Give the glyph textures back if the Mac runs short of memory; they rebuild on demand.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in self?.dropAll() }
        source.resume()
        pressure = source
    }

    deinit {
        pressure?.cancel()
    }

    // MARK: glyph cache

    private func key(_ text: String, _ face: Int) -> String { "\(face)|\(text)" }

    /// The word's texture if it is ready. Otherwise nil, and a background build is started.
    func entry(_ text: String, face: Int) -> ChromeGlyphEntry? {
        let k: String = key(text, face)
        lock.lock()
        if let hit = cache[k] {
            if let i = recent.firstIndex(of: k) { recent.remove(at: i) }
            recent.append(k)
            lock.unlock()
            return hit
        }
        let already: Bool = pending.contains(k)
        if !already { pending.insert(k) }
        lock.unlock()
        if !already { build(text, face: face, key: k) }
        return nil
    }

    /// Start building these words ahead of time.
    func prefetch(_ texts: [String], face: Int) {
        for t in texts { _ = entry(t, face: face) }
    }

    func isReady(_ text: String, face: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cache[key(text, face)] != nil
    }

    func dropAll() {
        lock.lock()
        cache.removeAll()
        recent.removeAll()
        lock.unlock()
    }

    private func build(_ text: String, face: Int, key k: String) {
        buildQueue.async { [weak self] in
            guard let self = self else { return }
            var made: ChromeGlyphEntry? = nil
            if let field = ChromeGlyphField.build(text: text, face: face) {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm, width: field.width,
                                                                    height: field.height, mipmapped: false)
                desc.usage = .shaderRead
                if let tex = self.device.makeTexture(descriptor: desc) {
                    field.pixels.withUnsafeBytes { raw in
                        tex.replace(region: MTLRegionMake2D(0, 0, field.width, field.height), mipmapLevel: 0,
                                    withBytes: raw.baseAddress!, bytesPerRow: field.width * 8)
                    }
                    made = ChromeGlyphEntry(texture: tex, field: field)
                }
            }
            self.lock.lock()
            self.pending.remove(k)
            if let made = made {
                self.cache[k] = made
                self.recent.append(k)
                while self.recent.count > self.capacity {
                    let old: String = self.recent.removeFirst()
                    self.cache.removeValue(forKey: old)
                }
            }
            self.lock.unlock()
            DispatchQueue.main.async { self.onReady?() }
        }
    }

    // MARK: drawing

    /// Draws one frame into the layer's next drawable. Returns false when nothing could be drawn.
    @discardableResult
    func render(_ frame: ChromeFrame, face: Int, into layer: CAMetalLayer) -> Bool {
        guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { return false }

        let vw: Float = Float(drawable.texture.width)
        let vh: Float = Float(drawable.texture.height)
        let scale: Float = Float(frame.scale)
        var stars: [ChromeStarUniforms] = []

        enc.setRenderPipelineState(facePipeline)
        enc.setFragmentSamplerState(sampler, index: 0)
        for word in frame.words {
            guard let glyph = self.entry(word.text, face: face) else { continue }
            let f: ChromeGlyphField = glyph.field
            enc.setFragmentTexture(glyph.texture, index: 0)

            let ppt: Float = Float(word.em) * scale / Float(ChromeTypeface.em)       // pixels per texel
            let halfW: Float = Float(f.width) * ppt / 2
            let halfH: Float = Float(f.height) * ppt / 2
            let cx: Float = Float(word.centerX) * scale
            let cy: Float = Float(word.centerY) * scale

            var base = ChromeUniforms()
            base.rect = SIMD4<Float>(cx, cy, halfW, halfH)
            base.view = SIMD4<Float>(vw, vh, ppt, Float(ChromeTypeface.em))
            base.tint = word.tint
            base.look = SIMD4<Float>(word.reflection.shine, word.dim, word.depth, word.bloom)
            base.env = SIMD4<Float>(word.reflection.phase, word.reflection.lift, word.curvature, word.reflection.tiltBias)
            base.rows = SIMD4<Float>(f.rowTop, f.rowBottom, 0, 0)

            // feather: 0.07 em either side of each letter boundary, as a share of the texture width
            let feather: Float = 0.07 * Float(ChromeTypeface.em) / Float(f.width)
            let count: Int = f.letterCount
            for i in 0..<count {
                var u = base
                let u0: Float = i == 0 ? -10 : f.boundaries[i - 1]
                let u1: Float = i == count - 1 ? 10 : f.boundaries[i]
                let pivot: Float = i < f.pivots.count ? f.pivots[i] : 0.5
                u.seg = SIMD4<Float>(u0, u1, feather, pivot)
                let m: ChromeLetterMotion = word.letters(i)
                u.move = SIMD4<Float>(m.dx * scale, m.dy * scale, m.rot, word.alpha)
                enc.setVertexBytes(&u, length: MemoryLayout<ChromeUniforms>.stride, index: 0)
                enc.setFragmentBytes(&u, length: MemoryLayout<ChromeUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            for s in word.reflection.sparkles where s.intensity > 0.01 {
                let size: Float = s.size * Float(word.em) * scale * word.sparkleSize
                let sx: Float = cx + (s.uv.x - 0.5) * 2 * halfW
                let sy: Float = cy + (s.uv.y - 0.5) * 2 * halfH
                var st = ChromeStarUniforms()
                st.rect = SIMD4<Float>(sx, sy, size * 2.4, s.rotation)
                st.view = SIMD4<Float>(vw, vh, s.intensity * word.alpha, size)
                stars.append(st)
            }
        }

        if !stars.isEmpty {
            enc.setRenderPipelineState(starPipeline)
            for var st in stars {
                enc.setVertexBytes(&st, length: MemoryLayout<ChromeStarUniforms>.stride, index: 0)
                enc.setFragmentBytes(&st, length: MemoryLayout<ChromeStarUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        enc.endEncoding()
        command.present(drawable)
        command.commit()
        return true
    }
}
