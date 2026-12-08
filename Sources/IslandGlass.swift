import SwiftUI
import AppKit
import MetalKit

// The island's liquid glass, as a Metal shader. It does what the reference does: near-black where the island joins the notch,
// clearing downwards into frosted, slightly desaturated glass; the wallpaper bends at the rim like light through a thick
// pane; a bright rim along the lower and right edges with a soft glow just inside it, and a slow shimmer round the edge.
//
// What the glass looks through is the desktop wallpaper, read from the file (no screen-recording permission needed). Windows
// under the island are not seen through it, only the wallpaper; the glass is blurred and veiled, so that is hard to notice.
// With no usable wallpaper (a folder of dynamic images, say) it frosts a neutral dark grey instead.
//
// The same maths as the shader in glass/shader.html that was tuned against the reference screenshot.

private let glassShaderSource: String = """
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

struct GlassU {
    float2 viewSize; float2 screenSize; float2 origin; float wallAsp; float time;   // points; origin = the view's top left on the screen, y down
    float4 radii;    // corner radii: top left, top right, bottom right, bottom left
    float4 params;   // x: fade from the notch (0 or 1), y: darkness 0...1, z: frost 0...2
};

vertex VOut glass_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

// Signed distance to a rectangle whose corners have different radii (negative inside).
float sdBox(float2 p, float2 hb, float4 r) {
    float R = (p.x > 0.0) ? ((p.y > 0.0) ? r.z : r.y) : ((p.y > 0.0) ? r.w : r.x);
    float2 q = abs(p) - hb + R;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - R;
}

float2 wcover(float2 uv, float asp, float2 screen) {
    float sa = screen.x / screen.y;
    float2 s = (asp > sa) ? float2(sa / asp, 1.0) : float2(1.0, asp / sa);
    return (uv - 0.5) * s + 0.5;
}

// How much black covers the glass, from the notch (0) down to the bottom edge (1).
float fadeCurve(float y) {
    if (y < 0.5) return mix(0.98, 0.92, y / 0.5);
    if (y < 0.9) return mix(0.92, 0.16, (y - 0.5) / 0.4);
    return mix(0.16, 0.12, (y - 0.9) / 0.1);
}

fragment float4 glass_fragment(VOut in [[stage_in]], constant GlassU& u [[buffer(0)]],
                               texture2d<float> wall [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 vs = u.viewSize;
    float2 p = float2(in.uv.x, 1.0 - in.uv.y) * vs;          // points, y down
    float2 hb = vs * 0.5;
    float2 c = p - hb;
    float d = sdBox(c, hb, u.radii);
    float mask = 1.0 - smoothstep(-0.6, 0.6, d);
    if (mask <= 0.0) return float4(0.0);
    float depth = max(-d, 0.0);

    // The outward normal of the shape, for the bend and the rim.
    float2 e = float2(1.0, 0.0);
    float2 n = normalize(float2(sdBox(c + e.xy, hb, u.radii) - sdBox(c - e.xy, hb, u.radii),
                                sdBox(c + e.yx, hb, u.radii) - sdBox(c - e.yx, hb, u.radii)) + 1e-5);

    // Refraction: near the rim the wallpaper is read from further in, so it looks bent.
    float t = 1.0 - smoothstep(0.0, 20.0, depth);
    float bend = t * t;
    float2 suv = (u.origin + p - n * bend * 16.0) / u.screenSize;

    // Frost: a small blur of the wallpaper.
    float lod = 2.0 + u.params.z * 0.8;
    float3 acc = float3(0.0);
    for (int i = 0; i < 8; i++) {
        float an = float(i) * 2.39996;
        float rr = sqrt((float(i) + 0.5) / 8.0);
        float2 o = float2(cos(an), sin(an)) * rr * (6.0 + 3.0 * u.params.z) / u.screenSize;
        acc += wall.sample(smp, wcover(suv + o, u.wallAsp, u.screenSize), level(lod)).rgb;
    }
    float3 bg = acc / 8.0;
    float g = dot(bg, float3(0.299, 0.587, 0.114));
    bg = mix(float3(g), bg, 0.45);                           // take the colour down
    bg = mix(bg, float3(0.42, 0.44, 0.49), 0.30);            // a cool grey veil
    bg += float3(0.03) * (1.0 - u.params.y);

    // The black from the notch, pouring down and thinning out.
    float y01 = clamp(p.y / vs.y, 0.0, 1.0);
    float x01 = p.x / vs.x;
    float ink = (u.params.x > 0.5) ? fadeCurve(y01) : u.params.y * 0.7;
    float3 col = mix(bg, float3(0.024, 0.031, 0.05), ink);

    float sh = clamp(1.0 - (x01 + y01), 0.0, 1.0);            // a sheen across the upper left
    col += sh * sh * 0.10;

    // The rim, and the glow just inside it: faint at the top, bright along the bottom and up the right-hand edge.
    float vert = 0.06 + 0.89 * smoothstep(0.35, 1.0, y01);
    float horiz = 0.55 * smoothstep(0.5, 1.0, x01);
    float line = 1.0 - smoothstep(0.0, 1.5, depth);
    float swirl = 0.85 + 0.15 * sin(atan2(c.y, c.x) * 2.0 - u.time * 0.7);   // a slow shimmer round the edge
    float rim = line * clamp(vert + horiz, 0.0, 1.0) * swirl;
    float glow = exp(-depth / 7.0) * (0.22 * smoothstep(0.5, 1.0, y01) + 0.18 * smoothstep(0.55, 1.0, x01));
    col += float3(rim * 0.95 + glow);

    return float4(col * mask, mask);                          // premultiplied
}
"""

/// The desktop wallpaper as a texture, shared by every glass view. It is read on a background queue (a 2048 px copy, so a
/// 5K wallpaper is not decoded in full) and checked again every few seconds in case it changed.
final class GlassWallpaper {
    static let shared = GlassWallpaper()

    private(set) var texture: MTLTexture?
    private(set) var aspect: Float = 1.6
    private var url: URL?
    private var lastCheck: Double = 0
    private var loading: Bool = false

    func refresh(device: MTLDevice, screen: NSScreen?) {
        let now: Double = Date().timeIntervalSinceReferenceDate
        if loading || now - lastCheck < 3 { return }
        lastCheck = now
        guard let screen, let file = NSWorkspace.shared.desktopImageURL(for: screen), file != url else { return }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), isFolder.boolValue { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var made: MTLTexture?
            var asp: Float = 1.6
            if let src = CGImageSourceCreateWithURL(file as CFURL, nil) {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                    let loader = MTKTextureLoader(device: device)
                    let options: [MTKTextureLoader.Option: Any] = [
                        .generateMipmaps: true,
                        .SRGB: false,
                        .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
                    ]
                    made = try? loader.newTexture(cgImage: cg, options: options)
                    asp = Float(cg.width) / Float(max(cg.height, 1))
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let made {
                    self.texture = made
                    self.aspect = asp
                    self.url = file
                }
                self.loading = false
            }
        }
    }
}

final class GlassRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var placeholder: MTLTexture?
    private let start: Double = Date().timeIntervalSinceReferenceDate

    // set from SwiftUI
    var topRadius: Float = 0
    var bottomRadius: Float = 28
    var fade: Bool = true
    var darkness: Float = 0.3
    var frost: Float = 0

    var metalDevice: MTLDevice? { device }

    override init() {
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.queue = dev?.makeCommandQueue()
        super.init()
        guard let dev else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: glassShaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "glass_vertex")
            desc.fragmentFunction = lib.makeFunction(name: "glass_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = true            // the shader writes premultiplied colour
            desc.colorAttachments[0].sourceRGBBlendFactor = .one
            desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            desc.colorAttachments[0].sourceAlphaBlendFactor = .one
            desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            print("Island glass: the shader did not compile: \(error)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sampler = dev.makeSamplerState(descriptor: sd)
        // a neutral dark grey to frost when there is no wallpaper to read
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        if let t = dev.makeTexture(descriptor: td) {
            let px: [UInt8] = [64, 60, 56, 255]
            t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: px, bytesPerRow: 4)
            placeholder = t
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue, let device,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let screen: NSScreen? = view.window?.screen ?? NSScreen.main
        GlassWallpaper.shared.refresh(device: device, screen: screen)

        // Where this view sits on the screen, so the glass looks through to the right part of the wallpaper.
        var ox: Float = 0
        var oy: Float = 0
        var sw: Float = 1920
        var sh: Float = 1080
        if let screen {
            sw = Float(screen.frame.width)
            sh = Float(screen.frame.height)
            if let win = view.window {
                let r: NSRect = win.convertToScreen(view.convert(view.bounds, to: nil))
                ox = Float(r.minX - screen.frame.minX)
                oy = Float(screen.frame.maxY - r.maxY)
            }
        }
        let t: Double = Date().timeIntervalSinceReferenceDate - start
        let tex: MTLTexture? = GlassWallpaper.shared.texture ?? placeholder
        let asp: Float = GlassWallpaper.shared.texture == nil ? sw / sh : GlassWallpaper.shared.aspect
        let u: [Float] = [
            Float(view.bounds.width), Float(view.bounds.height), sw, sh,
            ox, oy, asp, Float(t),
            topRadius, topRadius, bottomRadius, bottomRadius,
            fade ? 1 : 0, darkness, frost, 0
        ]
        enc.setRenderPipelineState(pipeline)
        u.withUnsafeBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 0) }
        }
        enc.setFragmentTexture(tex, index: 0)
        if let sampler { enc.setFragmentSamplerState(sampler, index: 0) }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}

struct LiquidGlassMetal: NSViewRepresentable {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var fade: Bool
    var darkness: Double
    var frost: Int

    func makeCoordinator() -> GlassRenderer { GlassRenderer() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 60
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.wantsLayer = true
        view.layer?.isOpaque = false                   // transparent outside the pane's rounded shape
        view.delegate = context.coordinator
        apply(context.coordinator)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        apply(context.coordinator)
    }

    private func apply(_ r: GlassRenderer) {
        r.topRadius = Float(topRadius)
        r.bottomRadius = Float(bottomRadius)
        r.fade = fade
        r.darkness = Float(darkness)
        r.frost = Float(min(max(frost, 0), 2))
    }
}

/// What the island draws behind its content when Glass is on: the Metal liquid glass, or the layered version
/// (`LiquidGlassBackground`) when "Liquid refraction" is off or the Solid frost is chosen.
struct IslandGlass<S: InsettableShape>: View {
    let shape: S
    var frost: Int
    var darkness: Double
    var notchFade: Bool
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        if settings.glassLiquid && frost < 3 {
            LiquidGlassMetal(topRadius: topRadius, bottomRadius: bottomRadius, fade: notchFade, darkness: darkness, frost: frost)
        } else {
            LiquidGlassBackground(shape: shape, frost: frost, darkness: darkness, notchFade: notchFade)
        }
    }
}
