import SwiftUI
import AppKit
import MetalKit
import simd

// Globe: the GPU side.
//
//  Every line of lyrics is a strip mesh. The vertex shader gives each vertex a longitude and a latitude on the unit
//  sphere, turns the sphere by its tilt, and projects it through a pinhole camera. So the words really are on a
//  sphere: they get smaller and squeezed towards the sides, and the far side is seen through the glass, mirrored and
//  faint. Nothing is a flat circle with text inside.
//  The fragment shader only picks the texture and dims by depth.

// MARK: - what the renderer reads

/// Updated from SwiftUI; read by the renderer 60 times a second on its own timer.
final class GlobeFeed {
    var engine: SphericalLyricsEngine?
    var lines: [LyricLine] = []
    var track: Track?
    var trackKey: String = ""
    var radiusShare: Double = GlobeSpec.radiusShare
    var outline: Bool = true
    var palette: GlobeColorPalette = GlobeColorPalette.fallback
    var targetPalette: GlobeColorPalette = GlobeColorPalette.fallback

    // The same smooth clock as Fly Through 2: free-running, gently steered to the app's polled position, so words
    // never stall or lunge; it only jumps for a real seek or a new song.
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
            clock = target
        } else {
            clock += dt + err * min(1, dt * 3)
        }
        return clock
    }

    /// Moves the colours towards the new song's palette: about 1.5 seconds to settle.
    func stepPalette(_ dt: Double) {
        let k: Float = Float(1 - exp(-dt / 0.45))
        palette = GlobeColorPalette.mix(palette, targetPalette, k)
    }
}

// MARK: - shaders

enum GlobeShaders {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct GlbQuad { float4 pos [[position]]; };
    struct GlbV { float4 pos [[position]]; float2 uv; float z; };

    vertex GlbQuad glb_full_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        GlbQuad o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    // The glass: a thin lit edge that is brighter in some places, a faint bloom outside it, a soft fresnel just inside
    // it and a very faint sheen. Nothing fills the sphere.
    //  L[0] = (width, height, centre x, centre y)   L[1] = (radius px, time, intensity, 0)   L[2] = colour
    fragment float4 glb_light_fragment(GlbQuad in [[stage_in]], constant float4* L [[buffer(0)]]) {
        float2 d = in.pos.xy - L[0].zw;
        float R = L[1].x;
        float r = length(d) / R;
        float ang = atan2(d.y, d.x);
        float px = 1.0 / R;
        float edge = (r - 1.0) / (1.6 * px);
        float line = exp(-edge * edge);
        float vary = 0.40 + 0.35 * (0.5 + 0.5 * cos(ang - 2.3)) + 0.25 * (0.5 + 0.5 * cos(2.0 * ang + 0.8 + 0.15 * L[1].y));
        float outside = step(1.0, r);
        float outer = exp(-max(r - 1.0, 0.0) / 0.018) * outside;
        float inner = smoothstep(0.86, 1.0, r) * (1.0 - outside);
        float2 sd = d / R - float2(-0.42, -0.50);
        float sheen = exp(-dot(sd, sd) / 0.05) * (1.0 - outside);
        float a = line * 0.60 * vary + outer * 0.10 * vary + inner * 0.07 + sheen * 0.03;
        a = clamp(a * L[1].z, 0.0, 1.0);
        float3 col = mix(L[2].rgb, float3(1.0), 0.35);
        return float4(col * a, a);
    }

    // A strip of text on the sphere.
    //  g[0] = (width, height, centre x, centre y)  g[1] = (radius px, focal px, camera distance, helix slope)
    //  The helix slope is the latitude lost per radian of longitude: the text spirals down one row per turn.
    //  g[2..4] = the rows of the tilt matrix
    //  m[0] = (longitude of the strip centre, longitude span, latitude of the centre, latitude span)
    //  m[1] = (radius, columns, alpha, glow)   m[2] = (colour rgb, mode: 1 = the word being sung)
    //  m[3], m[4] = (u0, u1, strength) parts of the strip hidden because a bold word is drawn over them
    vertex GlbV glb_mesh_vertex(uint vid [[vertex_id]], constant float4* g [[buffer(0)]], constant float4* m [[buffer(1)]]) {
        uint col = vid >> 1;
        uint row = vid & 1;
        float u = float(col) / m[1].y;
        float v = float(row);
        float lon = m[0].x + (u - 0.5) * m[0].y;
        float lat = m[0].z + (0.5 - v) * m[0].w - g[1].w * lon;
        float cl = cos(lat);
        float3 p = float3(cl * sin(lon), sin(lat), cl * cos(lon)) * m[1].x;
        float3 q = float3(dot(g[2].xyz, p), dot(g[3].xyz, p), dot(g[4].xyz, p));
        float s = g[1].y / (g[1].z - q.z);
        float2 scr = g[0].zw + float2(q.x, -q.y) * s;
        GlbV o;
        o.pos = float4(scr.x / g[0].x * 2.0 - 1.0, 1.0 - scr.y / g[0].y * 2.0, 0.0, 1.0);
        o.uv = float2(u, v);
        o.z = q.z / m[1].x;
        return o;
    }

    fragment float4 glb_mesh_fragment(GlbV in [[stage_in]], constant float4* m [[buffer(1)]],
                                      texture2d<float> tex [[texture(0)]], sampler sm [[sampler(0)]]) {
        float cov = tex.sample(sm, in.uv).r;
        float a = m[1].z;
        if (m[2].w > 0.5) {
            // The word being sung gets a soft glow from the blurred levels of its own texture.
            float gl = tex.sample(sm, in.uv, level(2.6)).r;
            cov = clamp(cov + gl * m[1].w * (1.0 - cov), 0.0, 1.0);
        }
        if (m[3].z > 0.0 && in.uv.x >= m[3].x && in.uv.x <= m[3].y) { a *= (1.0 - m[3].z); }
        if (m[4].z > 0.0 && in.uv.x >= m[4].x && in.uv.x <= m[4].y) { a *= (1.0 - m[4].z); }
        float z = in.z;
        // The back of the sphere is seen through the glass: faint. Towards the edge the words fade; the centre is brightest.
        float face = mix(0.03, 1.0, smoothstep(0.0, 0.30, z));
        float shade = mix(0.50, 1.0, smoothstep(0.0, 0.85, z));
        float alpha = cov * a * face * shade;
        return float4(m[2].rgb * alpha, alpha);
    }
    """
}

// MARK: - the glass edge

final class GlobeLightingRenderer {
    private let pipeline: MTLRenderPipelineState

    init?(device: MTLDevice, library: MTLLibrary) {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "glb_full_vertex")
        d.fragmentFunction = library.makeFunction(name: "glb_light_fragment")
        GlobePipelines.premultiplied(d)
        guard let p = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        pipeline = p
    }

    func encode(_ enc: MTLRenderCommandEncoder, size: CGSize, proj: GlobeProjectionEngine, time: Double, colour: SIMD3<Float>) {
        var u: [Float] = [
            Float(size.width), Float(size.height), Float(proj.cx), Float(proj.cy),
            Float(proj.radiusPx), Float(time), 1, 0,
            colour.x, colour.y, colour.z, 0
        ]
        enc.setRenderPipelineState(pipeline)
        u.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 0) }
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

enum GlobePipelines {
    /// Premultiplied-alpha blending: what the shaders return is already colour times alpha.
    static func premultiplied(_ d: MTLRenderPipelineDescriptor) {
        let ca: MTLRenderPipelineColorAttachmentDescriptor = d.colorAttachments[0]
        ca.pixelFormat = .bgra8Unorm
        ca.isBlendingEnabled = true
        ca.rgbBlendOperation = .add
        ca.alphaBlendOperation = .add
        ca.sourceRGBBlendFactor = .one
        ca.sourceAlphaBlendFactor = .one
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    }
}

// MARK: - drawing one strip

enum GlobeMesh {
    static func uniform(lonC: Double, lonSpan: Double, latC: Double, latSpan: Double, radius: Double, cols: Int,
                        alpha: Double, glow: Double, tint: SIMD3<Float>, mode: Float,
                        mask0: SIMD3<Float>, mask1: SIMD3<Float>) -> [Float] {
        [Float(lonC), Float(lonSpan), Float(latC), Float(latSpan),
         Float(radius), Float(cols), Float(alpha), Float(glow),
         tint.x, tint.y, tint.z, mode,
         mask0.x, mask0.y, mask0.z, 0,
         mask1.x, mask1.y, mask1.z, 0]
    }

    /// A strip of this many columns: a triangle strip with a top and a bottom vertex per column.
    static func columns(forSpan span: Double) -> Int {
        min(max(Int((span / 0.04).rounded(.up)), 6), 150)
    }

    static func draw(_ enc: MTLRenderCommandEncoder, _ u: [Float], _ tex: MTLTexture, cols: Int) {
        var uu: [Float] = u
        uu.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                enc.setVertexBytes(base, length: raw.count, index: 1)
                enc.setFragmentBytes(base, length: raw.count, index: 1)
            }
        }
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * (cols + 1))
    }
}

// MARK: - the word being sung

/// The bold, bright, slightly larger word that rises off the surface as it is sung and settles back as the next one
/// comes. It is drawn on the same sphere, so it stays attached to the curvature.
final class ActiveGlobeLyricRenderer {
    func encode(_ enc: MTLRenderCommandEncoder, cache: GlobeTextCache, engine: SphericalLyricsEngine,
                activations: [(line: Int, word: Int, a: Double)], theta: Double, yaw: Double,
                pxPerRad: Double, emPx: CGFloat, palette: GlobeColorPalette) {
        for act in activations where act.a > 0.01 {
            let line: GlobeLine = engine.lines[act.line]
            let w: GlobeLyricWord = line.words[act.word]
            guard let tx = cache.word(line: act.line, index: act.word, text: w.text, emPixels: emPx) else { continue }
            let sc: Double = 1 + (GlobeSpec.activeScale - 1) * act.a
            let centreStrip: Double = line.stripStart + (w.x0 + w.x1) / 2 * GlobeSpec.emAngle
            let lonC: Double = centreStrip - theta + yaw
            if abs(lonC) > Double.pi * 1.2 { continue }
            let lonSpan: Double = Double(tx.width) / pxPerRad * sc
            let latSpan: Double = Double(tx.height) / pxPerRad * sc
            let latC: Double = Double(tx.anchorY) * sc / pxPerRad
            let u: [Float] = GlobeMesh.uniform(lonC: lonC, lonSpan: lonSpan, latC: latC, latSpan: latSpan,
                                               radius: 1 + GlobeSpec.activeLift * act.a,
                                               cols: GlobeMesh.columns(forSpan: lonSpan), alpha: act.a, glow: 0.9 * act.a,
                                               tint: palette.active, mode: 1,
                                               mask0: SIMD3<Float>(0, 0, 0), mask1: SIMD3<Float>(0, 0, 0))
            GlobeMesh.draw(enc, u, tx.tex, cols: GlobeMesh.columns(forSpan: lonSpan))
        }
    }
}

// MARK: - the renderer

final class Globe3DRenderer: NSObject, MTKViewDelegate {
    private let feed: GlobeFeed
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var meshPipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var lighting: GlobeLightingRenderer?
    private var cache: GlobeTextCache?
    private let activeRenderer = ActiveGlobeLyricRenderer()
    private var timer: Timer?
    private let t0: Double = CFAbsoluteTimeGetCurrent()
    private var lastFrame: Double = CFAbsoluteTimeGetCurrent()

    var metalDevice: MTLDevice? { device }

    init(feed: GlobeFeed) {
        self.feed = feed
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.queue = dev?.makeCommandQueue()
        super.init()
        guard let dev, let q = queue else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: GlobeShaders.source, options: nil)
            lighting = GlobeLightingRenderer(device: dev, library: lib)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "glb_mesh_vertex")
            d.fragmentFunction = lib.makeFunction(name: "glb_mesh_fragment")
            GlobePipelines.premultiplied(d)
            meshPipeline = try dev.makeRenderPipelineState(descriptor: d)
        } catch {
            print("Globe: the shader did not compile: \(error)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.mipFilter = .linear
        sd.maxAnisotropy = 8                          // text squeezed by the curve stays readable
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sampler = dev.makeSamplerState(descriptor: sd)
        cache = GlobeTextCache(device: dev, queue: q)
    }

    /// About 60 drawings a second from a plain timer in the common run-loop mode (a window moved into the lock-screen
    /// layer can stop a display link). It does nothing while the panel is invisible.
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
        guard let queue, let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size: CGSize = view.drawableSize
        if size.width > 8 && size.height > 8 { drawGlobe(enc, size) }
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    private func drawGlobe(_ enc: MTLRenderCommandEncoder, _ size: CGSize) {
        let now: Double = CFAbsoluteTimeGetCurrent()
        let dt: Double = min(max(now - lastFrame, 0), 0.1)
        lastFrame = now
        feed.stepPalette(dt)

        let t: Double = feed.position()
        let att = GlobeRotationAnimator.attitude(t)
        let proj = GlobeProjectionEngine(size: size, radiusShare: feed.radiusShare, roll: att.roll, pitch: att.pitch)

        if feed.outline, let lighting {
            lighting.encode(enc, size: size, proj: proj, time: now - t0, colour: feed.palette.outline)
        }
        guard let eng = feed.engine, !eng.isEmpty, let cache, let pipe = meshPipeline, let sampler else { return }

        let ppr: Double = proj.pxPerRad
        let emPx: CGFloat = CGFloat(GlobeSpec.emAngle * ppr)
        cache.beginFrame(emPixels: emPx)

        enc.setRenderPipelineState(pipe)
        enc.setFragmentSamplerState(sampler, index: 0)
        var g: [Float] = [
            Float(size.width), Float(size.height), Float(proj.cx), Float(proj.cy),
            Float(proj.radiusPx), Float(proj.focal), Float(GlobeSpec.camD), Float(GlobeSpec.rowSpacing / (2 * Double.pi)),
            Float(proj.rows[0].x), Float(proj.rows[0].y), Float(proj.rows[0].z), 0,
            Float(proj.rows[1].x), Float(proj.rows[1].y), Float(proj.rows[1].z), 0,
            Float(proj.rows[2].x), Float(proj.rows[2].y), Float(proj.rows[2].z), 0
        ]
        g.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { enc.setVertexBytes(base, length: raw.count, index: 0) }
        }

        let acts = eng.activations(t)
        let theta: Double = eng.theta(t)

        // The lines of text, along the spiral. Each exists once; the ones more than a turn and a half away are not drawn.
        let active: Int = eng.activeLine(t) ?? 0
        let from: Int = max(0, active - 14)
        let to: Int = min(eng.lines.count - 1, active + 14)
        if from <= to {
            for id in from...to {
                let line: GlobeLine = eng.lines[id]
                let half: Double = line.widthRad / 2
                let lonC: Double = line.stripStart + half - theta + att.yaw
                if abs(lonC) - half > GlobeSpec.visibleSpan { continue }
                guard let tx = cache.line(line, emPixels: emPx) else { continue }
                let lonSpan: Double = Double(tx.width) / ppr
                let latSpan: Double = Double(tx.height) / ppr
                let latC: Double = Double(tx.anchorY) / ppr
                // The one or two words of this line that are lit are hidden here: the bold word is drawn over them.
                var masks: [SIMD3<Float>] = []
                let mine = acts.filter { $0.line == id }.sorted { $0.a > $1.a }
                for m in mine.prefix(2) {
                    let w: GlobeLyricWord = line.words[m.word]
                    let u0: Float = (tx.pad + Float(w.x0 * Double(emPx))) / tx.width
                    let u1: Float = (tx.pad + Float(w.x1 * Double(emPx))) / tx.width
                    masks.append(SIMD3<Float>(u0, u1, Float(m.a * 0.95)))
                }
                while masks.count < 2 { masks.append(SIMD3<Float>(0, 0, 0)) }
                let cols: Int = GlobeMesh.columns(forSpan: lonSpan)
                let u: [Float] = GlobeMesh.uniform(lonC: lonC, lonSpan: lonSpan, latC: latC, latSpan: latSpan, radius: 1,
                                                   cols: cols, alpha: 0.82, glow: 0, tint: feed.palette.secondary, mode: 0,
                                                   mask0: masks[0], mask1: masks[1])
                GlobeMesh.draw(enc, u, tx.tex, cols: cols)
            }
        }

        // The word being sung, over them.
        activeRenderer.encode(enc, cache: cache, engine: eng, activations: acts, theta: theta, yaw: att.yaw,
                      pxPerRad: ppr, emPx: emPx, palette: feed.palette)

        // Make the lines about to come round ready, while the budget allows, and forget far ones.
        if let L = eng.activeLine(t) {
            let lo: Int = max(0, L - 2)
            let hi: Int = min(eng.lines.count - 1, L + 8)
            if lo <= hi { for i in lo...hi { _ = cache.line(eng.lines[i], emPixels: emPx) } }
            cache.trim(keepingLines: max(0, L - 12)...(L + 16))
        }
    }
}

// MARK: - the SwiftUI wrapper

struct GlobeMetalView: NSViewRepresentable {
    let feed: GlobeFeed

    func makeCoordinator() -> Globe3DRenderer {
        Globe3DRenderer(feed: feed)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = true                                          // drawn by the coordinator's timer
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)      // fully transparent
        (view.layer as? CAMetalLayer)?.isOpaque = false
        view.delegate = context.coordinator
        context.coordinator.start(view: view)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {}

    static func dismantleNSView(_ nsView: MTKView, coordinator: Globe3DRenderer) {
        coordinator.stop()
    }
}
