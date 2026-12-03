import SwiftUI
import MetalKit
import AppKit

// The lyric word, drawn by a Metal pass instead of a stack of SwiftUI layers.
//
// The fragment below is Needle 1.6's word shader (Resources/LyricsShaders/words.metal) for the zoom effect,
// transcribed with its maths intact: the word's pose over the last shutter becomes `grow`, `twist` and
// `shift`; the pass walks the shutter in n = clamp(ceil(travel), 1, 24) copies, each placed where the word
// was, each weighted 1 - 0.85 * back, each read from a mip and spread over the lens's disc by a golden-angle
// spiral. That is the difference from the layer stack: a fragment can afford all twenty-four copies, so
// nothing is merged or dropped here.
//
// One word is one quad over one texture: red is the glyph's coverage, green its halo, as the shader expects.

// MARK: - uniforms

/// The struct words.metal reads, in the same order and alignment. Everything is in drawable pixels, with y
/// down from the top of the screen (the vertex shader flips it into clip space).
struct WordUniforms {
    var center: SIMD2<Float> = .zero
    var halfSize: SIMD2<Float> = .zero
    var viewport: SIMD2<Float> = .zero
    var barPad: SIMD2<Float> = .zero
    var ink: SIMD4<Float> = SIMD4(1, 1, 1, 1)
    var barInk: SIMD4<Float> = .zero
    var textRect: SIMD4<Float> = SIMD4(0, 0, 1, 1)
    var barText: SIMD4<Float> = .zero
    var misc: SIMD4<Float> = SIMD4(0.55, 1, 0.10, 0)   // shadow, alpha, glow, bar
    var uvRect: SIMD4<Float> = SIMD4(0, 0, 1, 1)
    var fx: SIMD4<Float> = .zero                       // grow.x, grow.y (the twist), shift.x, shift.y
    var misc2: SIMD4<Float> = SIMD4(15, 0, 0, 0)       // effect, time, defocus (px), angle
}

/// The shader, and the pipeline around it.
enum WordShader {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct WordU {
        float2 center, halfSize, viewport, barPad;
        float4 ink, barInk, textRect, barText;
        float4 misc;      // shadow, alpha, glow, bar
        float4 uvRect;
        float4 fx;        // grow.x, grow.y (the twist), shift.x, shift.y
        float4 misc2;     // effect, time, defocus, angle
    };

    struct VOut { float4 pos [[position]]; float2 uv; };

    vertex VOut word_v(uint id [[vertex_id]], constant WordU &U [[buffer(0)]]) {
        float2 c = float2(id & 1, (id >> 1) & 1);
        float2 cornerAt = (c * 2 - 1) * U.halfSize;
        float ca = cos(U.misc2.w), sa = sin(U.misc2.w);
        float2 p = U.center + float2(ca * cornerAt.x - sa * cornerAt.y, sa * cornerAt.x + ca * cornerAt.y);
        VOut o;
        o.uv = mix(U.uvRect.xy, U.uvRect.zw, c);
        o.pos = float4(p.x / U.viewport.x * 2 - 1, 1 - p.y / U.viewport.y * 2, 0, 1);
        return o;
    }

    // white noise per pixel of the word's own frame (an integer hash, as the shader has it)
    float zoom_noise(float2 p) {
        uint2 q = (uint2)(int2)floor(p + 65536.0);
        uint h = q.x * 1664525u + q.y * 1013904223u;
        h ^= h >> 16;
        h *= 0x7feb352du;
        h ^= h >> 15;
        h *= 0x846ca68bu;
        h ^= h >> 16;
        return (h & 0xFFFFFFu) / 16777216.0;
    }

    fragment float4 word_f(VOut i [[stage_in]],
                           constant WordU &U [[buffer(0)]],
                           texture2d<float> t [[texture(0)]],
                           sampler s [[sampler(0)]]) {
        float4 x = t.sample(s, i.uv);
        float shapeA = x.r, halo = x.g;

        float3 rgb = U.ink.rgb * shapeA;
        float a = shapeA;
        // the halo's soft shadow, as the shader's base pass adds it (its `bar` is 0 for a bare word)
        a += (1.0 - a) * halo * U.misc.x;
        float shine = (1.0 - shapeA) * halo * U.misc.z;
        rgb += U.ink.rgb * shine;
        a = saturate(a + shine);

        // MARK: fx_zoom
        if (U.misc2.x > 14.5 && U.misc2.x < 15.5) {
            float defocus = U.misc2.z;
            float2 span = U.uvRect.zw - U.uvRect.xy;
            float2 p = ((i.uv - U.uvRect.xy) / span * 2 - 1) * U.halfSize;
            float2 grow = U.fx.xy;
            float2 shift = U.fx.zw;
            float2 was = p + float2(grow.x * p.x - grow.y * p.y, grow.x * p.y + grow.y * p.x) + shift;
            float travel = length(was - p);
            if (travel >= 0.75 || defocus >= 0.75) {
                float tw = t.get_width(), th = t.get_height();
                float2 perPixel = span / max(2 * U.halfSize, float2(1, 1));
                float texels = max(perPixel.x * tw, perPixel.y * th);
                bool lens = defocus >= 0.75;
                // nothing of the word anywhere the smear and the blur reach from here
                float reach = (travel * 1.5 + defocus + 2) * texels;
                float2 around = t.sample(s, i.uv, level(log2(max(reach * 3, 1.0)))).rg;
                if (max(around.x, around.y) >= 0.002) {
                    float mipLevel = log2(max(texels * max(defocus * 0.3, 1.0), 1.0));
                    int n = (int)clamp(ceil(travel), lens ? 12.0 : 1.0, 24.0);
                    float noise = zoom_noise(p);
                    float jitter = travel / n > 1.25 || lens ? noise : 0.5;
                    float2 sum = float2(0, 0);
                    float weight = 0;
                    for (int k = 0; k < n; k++) {
                        float back = (k + jitter) / n;
                        // the point of the word that lay here `back` of the shutter ago
                        float2 num = p - back * shift;
                        float2 den = float2(1 + back * grow.x, back * grow.y);
                        float2 q = float2(num.x * den.x + num.y * den.y, num.y * den.x - num.x * den.y)
                                 / max(dot(den, den), 1e-6);
                        if (lens) {
                            float turn = k * 2.39996323 + noise * 6.2831853;
                            q += float2(cos(turn), sin(turn)) * defocus * sqrt((k + 0.5) / n);
                        }
                        float2 at = U.uvRect.xy + (q / max(U.halfSize, float2(1e-3, 1e-3)) * 0.5 + 0.5) * span;
                        // the shutter opens at once and closes slowly
                        float w = 1 - 0.85 * back;
                        sum += t.sample(s, at, level(mipLevel)).rg * w;
                        weight += w;
                    }
                    sum /= weight;
                    float c2 = sum.x, g2 = sum.y;
                    float cover = c2 + (1 - c2) * g2 * U.misc.x;
                    rgb = U.ink.rgb * c2;
                    float shine2 = (1 - c2) * g2 * U.misc.z;
                    rgb += U.ink.rgb * shine2;
                    a = saturate(cover + shine2);
                }
            }
        }
        return float4(rgb, a) * U.misc.y;
    }
    """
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
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private var cache: [String: MTLTexture] = [:]
    private var metrics: [String: CGSize] = [:]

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

    /// The word as a texture: red is its coverage, green its halo (the shader's `.rg`).
    func texture(_ text: String, font: CGFloat) -> MTLTexture? {
        let key = "\(font)|\(text)"
        if let hit = cache[key] { return hit }
        guard let made = Self.raster(text, font: font, device: device) else { return nil }
        cache[key] = made.texture
        metrics[key] = made.glyph
        if cache.count > 24 { cache.removeAll(); cache[key] = made.texture; metrics[key] = made.glyph }
        return made.texture
    }

    /// The glyph's size in pixels, without the bleeding room around it.
    func glyphSize(_ text: String, font: CGFloat) -> CGSize {
        metrics["\(font)|\(text)"] ?? .zero
    }

    func render(_ quads: [WordQuad], into pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable? = nil,
                wait: Bool = false) {
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        for quad in quads {
            var u = quad.uniforms
            encoder.setRenderPipelineState(pipeline)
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
                               device: MTLDevice) -> (texture: MTLTexture, glyph: CGSize)? {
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

        // the alpha plane is the coverage; the halo is that plane softened
        var cover = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) { cover[i] = data[i * 4 + 3] }
        let halo = Self.soften(cover, w, h, radius: max(2, pad / 3))

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                            width: w, height: h, mipmapped: true)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            pixels[i * 4] = cover[i]
            pixels[i * 4 + 1] = halo[i]
            pixels[i * 4 + 2] = 0
            pixels[i * 4 + 3] = 255
        }
        pixels.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                        withBytes: raw.baseAddress!, bytesPerRow: w * 4)
        }
        if let command = (MTLCreateSystemDefaultDevice()?.makeCommandQueue())?.makeCommandBuffer(),
           let blit = command.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            command.commit()
            command.waitUntilCompleted()
        }
        return (tex, glyph)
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
    let size: CGSize                 // in points
    let colourFor: (Int) -> Color
    let words: () -> [WordOnScreen]

    func makeCoordinator() -> Surface { Surface() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: CGRect(origin: .zero,
                                         size: CGSize(width: size.width, height: size.height)))
        view.device = WordRenderer.shared?.device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.preferredFramesPerSecond = 30
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.delegate = context.coordinator
        context.coordinator.view = view
        context.coordinator.words = words
        context.coordinator.colourFor = colourFor
        context.coordinator.size = size
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.words = words
        context.coordinator.colourFor = colourFor
        context.coordinator.size = size
    }

    static func dismantleNSView(_ view: MTKView, coordinator: Surface) {
        view.delegate = nil
        view.isPaused = true
    }

    final class Surface: NSObject, MTKViewDelegate {
        weak var view: MTKView?
        var words: () -> [WordOnScreen] = { [] }
        var colourFor: (Int) -> Color = { _ in .white }
        var size: CGSize = .zero

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            // a view that has not been put in a window yet has no size to draw into
            guard view.window != nil, !view.isHiddenInHierarchy else { return }
            guard let renderer = WordRenderer.shared,
                  let drawable = view.currentDrawable,
                  let pass = view.currentRenderPassDescriptor else { return }
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store

            let scale = Float(view.drawableSize.width / max(size.width, 1))
            let px = SIMD2<Float>(Float(size.width) * scale, Float(size.height) * scale)
            var quads: [WordQuad] = []

            for word in words() {
                guard let tex = renderer.texture(word.text, font: word.font) else { continue }
                let glyph = renderer.glyphSize(word.text, font: word.font)
                let tint = Self.rgba(colourFor(word.id))
                let half = SIMD2<Float>(Float(glyph.width) / 2, Float(glyph.height) / 2) * Float(word.pose.scale)
                var u = WordUniforms()
                u.viewport = px
                u.halfSize = half
                // the words hang off the left edge and run off the right, as the clip does
                u.center = SIMD2<Float>(half.x + Float(word.pose.dx) * scale,
                                        px.y * 0.505 + Float(word.pose.dy) * scale)
                u.ink = tint
                u.misc = SIMD4<Float>(0.55, Float(word.pose.alpha), 0.10, 0)
                // grow is a fraction of the word; the shift is a distance, so it goes into drawable pixels
                u.fx = SIMD4<Float>(word.grow.x, word.grow.y, word.shift.x * scale, word.shift.y * scale)
                u.misc2 = SIMD4<Float>(15, 0, Float(word.pose.defocus) * scale, 0)
                quads.append(WordQuad(texture: tex, uniforms: u))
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

// MARK: - the word in the frame

/// One word on screen this frame: where it is, and what it did over the shutter.
struct WordOnScreen {
    let id: Int
    let text: String
    let font: CGFloat
    let pose: BloomPose
    let grow: SIMD2<Float>
    let shift: SIMD2<Float>

    /// `grow` and `shift` are the shader's uniforms, read straight off the pose now and one shutter ago.
    init(_ w: BloomWord, font: CGFloat, now: BloomPose, past: BloomPose) {
        self.id = w.id
        self.text = w.text
        self.font = font
        self.pose = now
        self.grow = SIMD2<Float>(Float(past.scale / max(now.scale, 0.02) - 1),
                                 Float(past.turn - now.turn))
        self.shift = SIMD2<Float>(Float(past.dx - now.dx), Float(past.dy - now.dy))
    }
}
