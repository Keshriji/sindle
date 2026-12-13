import SwiftUI
import AppKit
import MetalKit
import simd

// Fly Through 2: the GPU side.
//
//  WordDistortionShader    turns a screen pixel into a point on the word's texture: move, scale, rotate, keystone.
//  DirectionalBlurShader   real motion blur: the word is sampled at many instants inside the shutter time and the
//                          samples are averaged, so the smear follows the word's own path (it is not a Gaussian and not
//                          an opacity fade). Each pixel picks its instants with a little jitter, which hides stepping.
//  CosmicParticleRenderer  the burst of thin radial star streaks that flashes while words change, faint dust, and the soft
//                          light behind the word in front, all drawn over the app's own backdrop.
//
// One render pass: background first, then each word as a single quad that covers the area it sweeps through.

// MARK: - the feed

/// What the renderer needs, updated from SwiftUI. The renderer reads it 60 times a second on its own timer.
final class Fly2Feed {
    var engine: Fly2TimelineEngine?
    var lines: [LyricLine] = []
    var aspect: Double = 1.6
    var track: Track?
    var trackKey: String = ""
    var blur: Double = 1
    var glow: Double = 1
    var weight: Double = 0.58
    var particles: Bool = true
    var tint: SIMD3<Float> = SIMD3<Float>(1.0, 0.99, 0.975)
    // A free-running clock that is gently steered towards the app's polled position. The polled position is only
    // updated about once a second and jitters; following it directly makes words stall or lunge mid-flight. This clock
    // always moves smoothly forward at real speed, absorbs the jitter, and only jumps for a real seek.
    private var clock: Double = 0
    private var clockAt: Double = 0
    private var clockValid = false

    func resetClock() { clockValid = false }

    func position() -> Double {
        let target: Double = lockLivePos(track, Date())
        let now: Double = CFAbsoluteTimeGetCurrent()
        guard clockValid, track?.isPlaying == true else {
            clock = target; clockAt = now; clockValid = true
            return clock
        }
        let dt: Double = min(max(now - clockAt, 0), 0.25)
        clockAt = now
        let err: Double = target - (clock + dt)
        if abs(err) > 1.2 {
            clock = target                              // a seek or a new song
        } else {
            clock += dt + err * min(1, dt * 3)          // slew: closes about 95% of any error in a second
        }
        return clock
    }
}

// MARK: - shaders

enum WordDistortionShader {
    static let source: String = """
    // Screen pixel `p` to texture coordinates of a word.
    //  a = (centre x, centre y, scale x, scale y)   b = (rotation, alpha, defocus, keystone)
    inline float2 fly2_to_uv(float2 p, float4 a, float4 b, float2 texSize) {
        float2 d = p - a.xy;
        float c = cos(b.x);
        float s = sin(b.x);
        float2 l = float2(c * d.x + s * d.y, -s * d.x + c * d.y) / a.zw;
        float hh = texSize.y * 0.5;
        l.x /= (1.0 + b.w * l.y / hh);
        return (l + texSize * 0.5) / texSize;
    }
    """
}

enum DirectionalBlurShader {
    static let source: String = """
    struct Fly2WordU {
        float2 res;
        float2 texSize;
        float4 bbox;      // x0 y0 x1 y1 in pixels
        float4 tint;      // rgb, glow strength
        float count;
        float seed;
        float2 pad;
    };

    vertex Fly2Quad fly2_word_vertex(uint vid [[vertex_id]], constant Fly2WordU& u [[buffer(0)]]) {
        float2 c = float2(float(vid & 1), float(vid >> 1));
        float2 px = mix(u.bbox.xy, u.bbox.zw, c);
        Fly2Quad o;
        o.pos = float4(px.x / u.res.x * 2.0 - 1.0, 1.0 - px.y / u.res.y * 2.0, 0.0, 1.0);
        return o;
    }

    fragment float4 fly2_word_fragment(Fly2Quad in [[stage_in]],
                                       constant Fly2WordU& u [[buffer(0)]],
                                       constant float4* smp [[buffer(1)]],
                                       texture2d<float> sharpT [[texture(0)]],
                                       texture2d<float> haloT [[texture(1)]],
                                       sampler sm [[sampler(0)]]) {
        int n = int(u.count);
        float2 p = in.pos.xy;
        float jit = fly2_hash(p + u.seed);
        float acc = 0.0;
        for (int i = 0; i < n; i++) {
            // Instants inside the shutter time, each pixel offset by its own small random amount.
            float f = min(float(i) + jit, float(n - 1));
            int lo = int(f);
            int hi = min(lo + 1, n - 1);
            float fr = f - float(lo);
            float4 a = mix(smp[2 * lo], smp[2 * hi], fr);
            float4 b = mix(smp[2 * lo + 1], smp[2 * hi + 1], fr);
            float2 uv = fly2_to_uv(p, a, b, u.texSize);
            float inside = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
            float lod = max(0.0, log2(1.0 / max(min(a.z, a.w), 0.01)));
            float sh = sharpT.sample(sm, uv, level(lod)).r;
            float ha = haloT.sample(sm, uv, level(0.0)).r;
            // A word going out of focus swaps its sharp shape for the soft one.
            float cov = mix(sh, min(1.0, ha * 1.6), b.z);
            // The restrained glow: only outside the letters, and gone when out of focus.
            float glow = ha * u.tint.a * (1.0 - sh) * (1.0 - b.z);
            acc += (cov + glow) * b.y * inside;
        }
        acc = clamp(acc / float(n), 0.0, 1.0);
        return float4(u.tint.rgb * acc, acc);
    }
    """
}

enum Fly2Shaders {
    static let common: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct Fly2Quad { float4 pos [[position]]; };

    float fly2_hash(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }
    """

    static let background: String = """
    struct Fly2BgU {
        float2 res;
        float2 vp;
        float time;
        float particles;
        float scale;
        float energy;
        float4 bloom;        // centre x, y and radii of the soft light behind the word in front, in pixels
        float bloomStrength;
        float pad0;
        float pad1;
        float pad2;
    };

    vertex Fly2Quad fly2_full_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        Fly2Quad o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    fragment float4 fly2_bg_fragment(Fly2Quad in [[stage_in]], constant Fly2BgU& u [[buffer(0)]]) {
        float2 p = in.pos.xy;
        float epochLen = 0.12;
        float ep = floor(u.time / epochLen);
        float fr = fract(u.time / epochLen);
        float life = sin(3.14159265 * fr);

        float star = 0.0;
        if (u.particles > 0.0) {
            float2 d = p - u.vp;
            float rr = length(d);
            float ang01 = (atan2(d.y, d.x) + 3.14159265) / 6.2831853;
            float R = length(u.res) * 0.62;
            // The burst: while words change, thin short streaks flash all round the screen, every one pointing
            // at the vanishing point. A new random set every 0.12 s; none at all while everything is still.
            if (u.energy > 0.01) {
                for (int L = 0; L < 4; L++) {
                    float nAng = 64.0 + 40.0 * float(L);
                    float c0 = floor(ang01 * nAng);
                    for (int k = -1; k <= 1; k++) {
                        float cid = c0 + float(k);
                        float seed = fmod(cid + nAng, nAng) * 1.37 + float(L) * 17.0 + ep * 3.71;
                        float h5 = fly2_hash(float2(seed, 7.3));
                        if (h5 > 0.09 * u.energy) { continue; }
                        float h1 = fly2_hash(float2(seed, 1.3));
                        float h2 = fly2_hash(float2(seed, 2.7));
                        float h3 = fly2_hash(float2(seed, 4.1));
                        float h4 = fly2_hash(float2(seed, 5.9));
                        float center01 = (cid + 0.5 + (h1 - 0.5) * 0.5) / nAng;
                        float across = abs(ang01 - center01) * 6.2831853 * rr;
                        float rh = R * (0.10 + 0.80 * h2) + fr * epochLen * R * 0.5 * (0.3 + h3);
                        float len = mix(8.0, 30.0, h4) * u.scale * (0.5 + rh / R) * (0.6 + 0.7 * u.energy);
                        float along = rr - (rh - len);
                        float w = (0.6 + 0.5 * h4) * u.scale;
                        float a = (1.0 - smoothstep(0.0, w, across))
                                * smoothstep(0.0, max(len * 0.3, 0.001), along)
                                * (1.0 - smoothstep(len * 0.7, max(len, 0.002), along));
                        star += a * life * (0.35 + 0.65 * h3) * (0.55 + 0.45 * u.energy);
                    }
                }
            }
            // Faint dust that is always there: a few tiny dim points.
            float cell = 46.0 * u.scale;
            float2 g = p / cell + float2(u.time * 0.004, u.time * 0.002);
            float2 gi = floor(g);
            float2 gf = fract(g);
            float hh = fly2_hash(gi);
            if (hh > 0.93) {
                float2 pos = float2(fly2_hash(gi + 3.1), fly2_hash(gi + 7.7));
                float dd = length(gf - pos) * cell;
                float tw = 0.5 + 0.5 * sin(u.time * (0.6 + hh * 2.0) + hh * 40.0);
                star += (1.0 - smoothstep(0.0, 0.9 * u.scale, dd)) * 0.18 * tw;
            }
        }

        // The wide soft blue-white light behind the word in front (much broader than the tight halo of the letters).
        float2 bq = (p - u.bloom.xy) / max(u.bloom.zw, float2(1.0));
        float bl = exp(-dot(bq, bq) * 1.6) * u.bloomStrength;

        float3 rgb = float3(0.40, 0.55, 1.0) * bl * 0.20 + float3(0.88, 0.92, 1.0) * star;
        float a = clamp(bl * 0.12 + star, 0.0, 1.0);
        return float4(rgb, a);
    }
    """

    static var source: String {
        common + "\n" + WordDistortionShader.source + "\n" + DirectionalBlurShader.source + "\n" + background
    }
}

// MARK: - the background

final class CosmicParticleRenderer {
    private let pipeline: MTLRenderPipelineState

    init?(device: MTLDevice, library: MTLLibrary) {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "fly2_full_vertex")
        d.fragmentFunction = library.makeFunction(name: "fly2_bg_fragment")
        let ca: MTLRenderPipelineColorAttachmentDescriptor = d.colorAttachments[0]
        ca.pixelFormat = .bgra8Unorm
        ca.isBlendingEnabled = true
        ca.rgbBlendOperation = .add
        ca.alphaBlendOperation = .add
        ca.sourceRGBBlendFactor = .one
        ca.sourceAlphaBlendFactor = .one
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let p = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        pipeline = p
    }

    func encode(_ enc: MTLRenderCommandEncoder, size: CGSize, time: Double, particles: Bool,
                energy: Double, bloom: SIMD4<Float>, bloomStrength: Float) {
        var u: [Float] = [
            Float(size.width), Float(size.height),
            Float(Fly2Spec.vpX * size.width), Float(Fly2Spec.vpY * size.height),
            Float(time), particles ? 1 : 0, Float(size.height / 1080), Float(energy),
            bloom.x, bloom.y, bloom.z, bloom.w,
            bloomStrength, 0, 0, 0
        ]
        enc.setRenderPipelineState(pipeline)
        u.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 0) }
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

// MARK: - the renderer

final class Fly2Renderer: NSObject, MTKViewDelegate {
    private let feed: Fly2Feed
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var wordPipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var background: CosmicParticleRenderer?
    private var words: KineticWordRenderer?
    private var timer: Timer?
    private let t0: Double = CFAbsoluteTimeGetCurrent()

    var metalDevice: MTLDevice? { device }

    init(feed: Fly2Feed) {
        self.feed = feed
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.queue = dev?.makeCommandQueue()
        super.init()
        guard let dev, let q = queue else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: Fly2Shaders.source, options: nil)
            background = CosmicParticleRenderer(device: dev, library: lib)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "fly2_word_vertex")
            d.fragmentFunction = lib.makeFunction(name: "fly2_word_fragment")
            let ca: MTLRenderPipelineColorAttachmentDescriptor = d.colorAttachments[0]
            ca.pixelFormat = .bgra8Unorm
            ca.isBlendingEnabled = true
            ca.rgbBlendOperation = .add
            ca.alphaBlendOperation = .add
            ca.sourceRGBBlendFactor = .one                 // the shader returns premultiplied colour
            ca.sourceAlphaBlendFactor = .one
            ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
            ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            wordPipeline = try dev.makeRenderPipelineState(descriptor: d)
        } catch {
            print("Fly Through 2: the shader did not compile: \(error)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sampler = dev.makeSamplerState(descriptor: sd)
        words = KineticWordRenderer(device: dev, queue: q)
    }

    /// Draws about 60 times a second from a plain timer in the common run-loop mode (the same reason the other lock
    /// styles use LockTimeline: a window moved into the lock-screen layer can stop a display link). It stops while the
    /// panel is invisible, so nothing runs in the background.
    func start(view: MTKView) {
        stop()
        let tm = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak view] _ in
            guard let view, let w = view.window, !view.isHidden, w.alphaValue > 0.01 else { return }
            view.draw()
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let queue, let background, let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size: CGSize = view.drawableSize
        if size.width > 8 && size.height > 8 {
            let t: Double = feed.position()
            var energy: Double = 0
            var bloom = SIMD4<Float>(0, 0, 1, 1)
            var bloomStrength: Float = 0
            if let engine = feed.engine, !engine.isEmpty {
                energy = engine.energy(t)
                let em: Double = Double(Fly2Spec.bigFont) * Double(size.height)
                var best: Double = 0
                for i in engine.visible(t) {
                    guard let p = engine.pose(i, t), p.phase == .hold || p.phase == .enter else { continue }
                    let score: Double = p.alpha * (p.phase == .hold ? 1 : 1 - p.d)
                    if score > best {
                        best = score
                        let wd: Double = Double(max(engine.words[i].text.count, 1)) * 0.57 * em * engine.words[i].fit * p.s
                        bloom = SIMD4<Float>(Float(p.x * Double(size.width)), Float(p.y * Double(size.height)),
                                             Float(wd * 0.6 + em * p.s * 0.5), Float(em * p.s * 1.1))
                    }
                }
                bloomStrength = Float(best * feed.glow)
            }
            background.encode(enc, size: size, time: CFAbsoluteTimeGetCurrent() - t0, particles: feed.particles,
                              energy: energy, bloom: bloom, bloomStrength: bloomStrength)
            drawWords(enc, size, t)
        }
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    // MARK: the words

    private func drawWords(_ enc: MTLRenderCommandEncoder, _ size: CGSize, _ t: Double) {
        guard let engine = feed.engine, !engine.isEmpty, let words, let pipe = wordPipeline, let sampler else { return }
        let W: Double = Double(size.width)
        let H: Double = Double(size.height)
        let em: CGFloat = CGFloat(Double(Fly2Spec.bigFont) * H)
        words.beginFrame(emPixels: em, weight: feed.weight)

        let range: Range<Int> = engine.visible(t)
        var items: [(Int, Fly2Pose)] = []
        for i in range {
            if let p = engine.pose(i, t), p.alpha > 0.01 { items.append((i, p)) }
        }
        // Farthest first; words leaving are in front of everything.
        items.sort { a, b in
            let ea: Int = a.1.phase == .exit ? 1 : 0
            let eb: Int = b.1.phase == .exit ? 1 : 0
            if ea != eb { return ea < eb }
            return a.1.d > b.1.d
        }

        enc.setRenderPipelineState(pipe)
        enc.setFragmentSamplerState(sampler, index: 0)

        for (i, p0) in items {
            guard let g = words.glyph(for: engine.words[i], emPixels: em, weight: feed.weight) else { continue }
            let sh = LyricsTransitionAnimator.shutter(p0.phase)
            var n: Int = sh.samples
            let shutter: Double = sh.time * feed.blur
            if shutter < 0.0005 { n = 1 }

            var smp: [SIMD4<Float>] = []
            smp.reserveCapacity(2 * n)
            var minX: Double = .infinity, minY: Double = .infinity
            var maxX: Double = -.infinity, maxY: Double = -.infinity
            var last: Fly2Pose = p0
            let hw: Double = Double(g.width) / 2
            let hh: Double = Double(g.height) / 2
            for j in 0..<n {
                let tj: Double = n > 1 ? t - shutter * Double(j) / Double(n - 1) : t
                let q: Fly2Pose = (n > 1 ? engine.pose(i, tj) : p0) ?? last
                last = q
                let spx: Double = q.s * q.sx
                let spy: Double = q.s * q.sy
                let c: Double = cos(q.rot)
                let s: Double = sin(q.rot)
                // The word's optical centre goes to the pose; the texture centre is offset from it.
                let a: Double = Double(g.anchorY) * spy
                let cx: Double = q.x * W + s * a
                let cy: Double = q.y * H - c * a
                smp.append(SIMD4<Float>(Float(cx), Float(cy), Float(spx), Float(spy)))
                smp.append(SIMD4<Float>(Float(q.rot), Float(q.alpha), Float(q.defocus), Float(q.persp)))
                for (lx, ly) in [(-hw, -hh), (hw, -hh), (-hw, hh), (hw, hh)] {
                    let vx: Double = lx * spx
                    let vy: Double = ly * spy
                    let sxp: Double = cx + c * vx - s * vy
                    let syp: Double = cy + s * vx + c * vy
                    minX = min(minX, sxp); maxX = max(maxX, sxp)
                    minY = min(minY, syp); maxY = max(maxY, syp)
                }
            }
            let margin: Double = 8 + 0.12 * (maxX - minX)
            let x0: Double = max(0, minX - margin)
            let y0: Double = max(0, minY - margin * 0.4)
            let x1: Double = min(W, maxX + margin)
            let y1: Double = min(H, maxY + margin * 0.4)
            if x1 <= x0 || y1 <= y0 { continue }

            var u: [Float] = [
                Float(W), Float(H), g.width, g.height,
                Float(x0), Float(y0), Float(x1), Float(y1),
                feed.tint.x, feed.tint.y, feed.tint.z, Float(0.55 * feed.glow),
                Float(n), Float(i % 97), 0, 0
            ]
            u.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    enc.setVertexBytes(base, length: raw.count, index: 0)
                    enc.setFragmentBytes(base, length: raw.count, index: 0)
                }
            }
            smp.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 1) }
            }
            enc.setFragmentTexture(g.sharp, index: 0)
            enc.setFragmentTexture(g.halo, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        // Prepare the words about to appear, while there is time, so they are ready when they fly in.
        for i in range { _ = words.glyph(for: engine.words[i], emPixels: em, weight: feed.weight) }
        words.trim(keeping: range)
    }
}

// MARK: - the SwiftUI wrapper

struct Fly2MetalView: NSViewRepresentable {
    let feed: Fly2Feed

    func makeCoordinator() -> Fly2Renderer {
        Fly2Renderer(feed: feed)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = true                         // drawn by the coordinator's timer
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)      // transparent: the app's own backdrop shows through
        (view.layer as? CAMetalLayer)?.isOpaque = false
        view.delegate = context.coordinator
        context.coordinator.start(view: view)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {}

    static func dismantleNSView(_ nsView: MTKView, coordinator: Fly2Renderer) {
        coordinator.stop()
    }
}
