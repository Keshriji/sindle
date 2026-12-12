import SwiftUI
import MetalKit
import AppKit

// The lyric word, drawn by a Metal pass instead of a stack of SwiftUI layers.
//
// The shader is Needle 1.6's Resources/LyricsShaders/words.metal (see WordShaderSource.swift), and this file is
// the buffer it reads and the pipeline around it. One word is one quad over one texture: red is the glyph's
// coverage, green its halo, blue its height (what the chrome effect mirrors) — the channels the shader expects.

// MARK: - uniforms

/// The shader's struct, in its order and alignment: 176 bytes, four-float aligned throughout.
struct WordUniforms {
    var center: SIMD2<Float> = .zero
    var halfSize: SIMD2<Float> = .zero
    var viewport: SIMD2<Float> = .zero
    var barPad: SIMD2<Float> = .zero
    var ink: SIMD4<Float> = SIMD4(1, 1, 1, 1)
    var barInk: SIMD4<Float> = .zero
    var textRect: SIMD4<Float> = SIMD4(0, 0, 1, 1)
    var barText: SIMD4<Float> = .zero
    var misc: SIMD4<Float> = SIMD4(0.55, 1, 0, 0)      // shadow, alpha, bar, corner
    var stroke: SIMD4<Float> = SIMD4(0, 0.10, 0, 0)    // angle, glow, shape, stroke
    var uvRect: SIMD4<Float> = SIMD4(0, 0, 1, 1)
    var effect: SIMD4<Float> = SIMD4(0, 0, 0, 0)       // effect, fxTime, pad, pad
    var fx: SIMD4<Float> = .zero
}

// MARK: - the renderer

/// One word ready to draw: its glyph texture and where the quad sits.
struct WordQuad {
    var texture: MTLTexture
    var uniforms: WordUniforms
}

/// Compiles the shader once, keeps a texture per word, and draws quads over whatever is behind them.
final class WordRenderer {
    static let shared = WordRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private var cache: [String: Entry] = [:]

    struct Entry {
        let texture: MTLTexture
        let glyph: CGSize
        let rect: SIMD4<Float>
    }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: WordShader.source, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "word_v")
            desc.fragmentFunction = library.makeFunction(name: "word_f")
            let attachment = desc.colorAttachments[0]!
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: desc)

            let sd = MTLSamplerDescriptor()
            sd.minFilter = .linear
            sd.magFilter = .linear
            sd.mipFilter = .linear
            sd.sAddressMode = .clampToEdge
            sd.tAddressMode = .clampToEdge
            guard let sampler = device.makeSamplerState(descriptor: sd) else { return nil }
            self.sampler = sampler
        } catch {
            NSLog("Spindle: the word shader didn't compile: \(error)")
            return nil
        }
    }

    /// The word as a texture, and the box the glyph occupies inside it.
    @discardableResult
    func load(_ text: String, font: CGFloat) -> Entry? {
        let key = "\(font)|\(text)"
        if let hit = cache[key] { return hit }
        guard let made = Self.raster(text, font: font, device: device) else { return nil }
        if cache.count > 10 { cache.removeAll() }
        cache[key] = made
        return made
    }

    func texture(_ text: String, font: CGFloat) -> MTLTexture? { load(text, font: font)?.texture }
    func glyphSize(_ text: String, font: CGFloat) -> CGSize { load(text, font: font)?.glyph ?? .zero }
    func textRect(_ text: String, font: CGFloat) -> SIMD4<Float> { load(text, font: font)?.rect ?? SIMD4(0, 0, 1, 1) }

    func render(_ quads: [WordQuad], into pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable? = nil,
                wait: Bool = false) {
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        for quad in quads {
            var u = quad.uniforms
            encoder.setVertexBytes(&u, length: MemoryLayout<WordUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&u, length: MemoryLayout<WordUniforms>.stride, index: 0)
            encoder.setFragmentTexture(quad.texture, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        if let drawable { command.present(drawable) }
        command.commit()
        if wait { command.waitUntilCompleted() }
    }

    // MARK: rasterising a word

    private static func raster(_ text: String, font: CGFloat,
                               device: MTLDevice) -> Entry? {
        let scale: CGFloat = 2
        let face = NSFont.systemFont(ofSize: font, weight: .bold)
        let line = NSAttributedString(string: text, attributes: [.font: face, .foregroundColor: NSColor.white])
        let glyph = CGSize(width: ceil(line.size().width * scale), height: ceil(line.size().height * scale))
        guard glyph.width > 1, glyph.height > 1 else { return nil }
        let pad = Int(ceil(font * scale * 0.16))
        let w = Int(glyph.width) + pad * 2
        let h = Int(glyph.height) + pad * 2

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: w * 4, bitsPerPixel: 32),
              let data = rep.bitmapData,
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        data.update(repeating: 0, count: w * h * 4)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        line.draw(at: NSPoint(x: pad, y: pad))
        NSGraphicsContext.restoreGraphicsState()

        // red is the coverage, green the halo, blue the height the chrome effect mirrors
        var cover = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) { cover[i] = data[i * 4 + 3] }
        let halo = Self.soften(cover, w, h, radius: max(2, pad / 3))
        let height = Self.soften(cover, w, h, radius: max(2, pad * 2 / 3))

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                            width: w, height: h, mipmapped: true)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            pixels[i * 4] = cover[i]
            pixels[i * 4 + 1] = halo[i]
            pixels[i * 4 + 2] = height[i]
            pixels[i * 4 + 3] = 0
        }
        pixels.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                        withBytes: raw.baseAddress!, bytesPerRow: w * 4)
        }
        if let command = device.makeCommandQueue()?.makeCommandBuffer(),
           let blit = command.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            command.commit()
            command.waitUntilCompleted()
        }
        let rect = SIMD4<Float>(Float(pad) / Float(w), Float(pad) / Float(h),
                                Float(glyph.width) / Float(w), Float(glyph.height) / Float(h))
        return Entry(texture: tex, glyph: glyph, rect: rect)
    }

    /// A two-pass box blur, close enough to the halo Needle's atlas carries.
    private static func soften(_ src: [UInt8], _ w: Int, _ h: Int, radius r: Int) -> [UInt8] {
        guard r > 0 else { return src }
        var a = [Int](repeating: 0, count: w * h)
        var b = [Int](repeating: 0, count: w * h)
        for y in 0..<h {
            var sum = 0
            for x in -r...r { sum += Int(src[y * w + min(max(x, 0), w - 1)]) }
            for x in 0..<w {
                b[y * w + x] = sum / (2 * r + 1)
                sum -= Int(src[y * w + min(max(x - r, 0), w - 1)])
                sum += Int(src[y * w + min(max(x + r + 1, 0), w - 1)])
            }
        }
        for x in 0..<w {
            var sum = 0
            for y in -r...r { sum += b[min(max(y, 0), h - 1) * w + x] }
            for y in 0..<h {
                a[y * w + x] = sum / (2 * r + 1)
                sum -= b[min(max(y - r, 0), h - 1) * w + x]
                sum += b[min(max(y + r + 1, 0), h - 1) * w + x]
            }
        }
        return a.map { UInt8(min(255, $0)) }
    }
}

// MARK: - the view

/// The words on the lock screen, drawn by the shader. One quad per word: the one being sung, and the one
/// leaving while it goes.
struct MetalWords: NSViewRepresentable {
    let size: CGSize
    let colourFor: (Int) -> Color
    let words: () -> [WordOnScreen]

    func makeCoordinator() -> Surface { Surface() }

    func makeNSView(context: Context) -> NSView {
        let view = MetalContainerView(frame: CGRect(origin: .zero,
                                                    size: CGSize(width: size.width, height: size.height)))
        view.coordinator = context.coordinator
        context.coordinator.view = view
        context.coordinator.words = words
        context.coordinator.colourFor = colourFor
        context.coordinator.size = size
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.words = words
        context.coordinator.colourFor = colourFor
        context.coordinator.size = size
    }

    static func dismantleNSView(_ view: NSView, coordinator: Surface) {
        coordinator.stop()
    }

    final class Surface: NSObject {
        weak var view: MetalContainerView?
        var words: () -> [WordOnScreen] = { [] }
        var colourFor: (Int) -> Color = { _ in .white }
        var size: CGSize = .zero
        var timer: Timer?

        func start() {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0/30.0, repeats: true) { [weak self] _ in
                self?.render()
            }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        func render() {
            guard let view = view, let layer = view.metalLayer,
                  let drawable = layer.nextDrawable() else { return }
            guard let renderer = WordRenderer.shared else { return }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store

            let scale = Float(layer.drawableSize.width / max(size.width, 1))
            let px = SIMD2<Float>(Float(size.width) * scale, Float(size.height) * scale)
            var quads: [WordQuad] = []

            for word in words() {
                guard let art = renderer.load(word.text, font: word.font) else { continue }
                quads += word.quads(art: art, viewport: px, scale: scale,
                                    colour: Self.rgba(colourFor(word.id)))
            }

            renderer.render(quads, into: pass, drawable: drawable)
        }

        static func rgba(_ colour: Color) -> SIMD4<Float> {
            let ns = NSColor(colour).usingColorSpace(.sRGB) ?? .white
            return SIMD4<Float>(Float(ns.redComponent), Float(ns.greenComponent),
                                Float(ns.blueComponent), Float(ns.alphaComponent))
        }
    }
}

class MetalContainerView: NSView {
    var metalLayer: CAMetalLayer?
    var coordinator: MetalWords.Surface?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let layer = CAMetalLayer()
        layer.device = WordRenderer.shared?.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        self.layer = layer
        self.metalLayer = layer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            coordinator?.start()
        }
    }

    override func layout() {
        super.layout()
        if let layer = metalLayer {
            layer.frame = bounds
            let scale = window?.backingScaleFactor ?? 2.0
            layer.contentsScale = scale
            layer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        }
    }
}

// MARK: - the word in the frame

/// One word on screen this frame: where it is, what it did over the shutter, and how its effect wants it drawn.
struct WordOnScreen {
    let id: Int
    let text: String
    let font: CGFloat
    let pose: BloomPose
    let grow: SIMD2<Float>
    let shift: SIMD2<Float>
    let effect: WordEffect

    /// `grow` and `shift` are the zoom's uniforms, read straight off the pose now and one shutter ago.
    init(_ w: BloomWord, font: CGFloat, now: BloomPose, past: BloomPose, effect: WordEffect = .zoom) {
        self.id = w.id
        self.text = w.text
        self.font = font
        self.pose = now
        self.grow = SIMD2<Float>(Float(past.scale / max(now.scale, 0.02) - 1),
                                 Float(past.turn - now.turn))
        self.shift = SIMD2<Float>(Float(past.dx - now.dx), Float(past.dy - now.dy))
        self.effect = effect
    }

    /// The quads this word draws: its own, plus whatever the effect wants behind it.
    func quads(art: WordRenderer.Entry, viewport: SIMD2<Float>, scale: Float,
               colour: SIMD4<Float>) -> [WordQuad] {
        var base = WordUniforms()
        base.viewport = viewport
        let glyph = SIMD2<Float>(Float(art.glyph.width) / 2, Float(art.glyph.height) / 2) * Float(pose.scale)
        base.halfSize = glyph
        // the words hang off the left edge and run off the right, as the clip does
        let centerX: Float = (effect == .zoom)
            ? (glyph.x + Float(pose.dx) * scale)
            : (viewport.x * 0.5 + Float(pose.dx) * scale)
        base.center = SIMD2<Float>(centerX,
                                   viewport.y * 0.505 + Float(pose.dy) * scale)
        base.ink = colour
        base.textRect = art.rect
        base.uvRect = SIMD4<Float>(0, 0, 1, 1)
        base.misc = SIMD4<Float>(0.55, Float(pose.alpha), 0, 0)
        base.stroke = SIMD4<Float>(Float(SettingsStore.shared.lensBend), 0.10, 0, 0)
        base.barPad = SIMD2<Float>(Float(SettingsStore.shared.lensLean), 0)
        base.effect = SIMD4<Float>(Float(effect.rawValue), 0, 0, 0)
        base.barInk = SIMD4<Float>(Float(pose.defocus) * scale, 0, 0, 0)   // the zoom's defocus
        base.fx = SIMD4<Float>(grow.x, grow.y, shift.x * scale, shift.y * scale)

        return effect.quads(base: base, art: art, scale: scale)
    }
}

private extension NSView {
    var isHiddenInHierarchy: Bool {
        var view: NSView? = self
        while let now = view {
            if now.isHidden { return true }
            view = now.superview
        }
        return false
    }
}
