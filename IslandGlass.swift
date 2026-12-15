import SwiftUI
import AppKit
import MetalKit

// The island's liquid glass, as a Metal shader. It is genuinely see-through: the pane is near-black where the island joins
// the notch, and clears downwards until the bottom is crystal clear, so whatever is behind the island (wallpaper, windows)
// shows through. What it adds is the light: a bright rim along the lower and right edges, a second softer edge just inside it
// (the other side of a thick pane), a glow gathering inside the rim, a slow shimmer round the edge, and a faint highlight
// that drifts along the bottom.
//
// Settings > Island > Look > Frost decides how much the glass itself shows:
//   Light  - crystal clear
//   Medium - a pale frost and a light blur of what is behind (the system's thin material)
//   Heavy  - a stronger frost and blur
//   Solid  - an opaque pane (drawn by `LiquidGlassBackground`)
// Darkness is how much black is left at the bottom, so 0 is crystal clear.

private let glassShaderSource: String = """
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

struct GlassU {
    float2 viewSize; float time; float pad;
    float4 radii;    // corner radii: top left, top right, bottom right, bottom left (points)
    float4 params;   // x: fade from the notch (0 or 1), y: darkness 0...0.8, z: frost 0...2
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

// How much black covers the glass, from the notch (top) to the bottom edge, which is left clear.
float fadeCurve(float y, float bottom) {
    if (y < 0.45) return mix(0.98, 0.92, y / 0.45);
    if (y < 0.78) return mix(0.92, bottom, (y - 0.45) / 0.33);
    return bottom;
}

fragment float4 glass_fragment(VOut in [[stage_in]], constant GlassU& u [[buffer(0)]]) {
    float2 vs = u.viewSize;
    float2 p = float2(in.uv.x, 1.0 - in.uv.y) * vs;           // points, y down
    float2 hb = vs * 0.5;
    float2 c = p - hb;
    float d = sdBox(c, hb, u.radii);
    float mask = 1.0 - smoothstep(-0.6, 0.6, d);
    if (mask <= 0.0) return float4(0.0);
    float depth = max(-d, 0.0);
    float y01 = clamp(p.y / vs.y, 0.0, 1.0);
    float x01 = p.x / vs.x;

    // How much the glass itself shows: crystal clear, pale, or frosted.
    float lvl = clamp(u.params.z, 0.0, 2.0);
    float frostA = (lvl < 1.0) ? mix(0.025, 0.10, lvl) : mix(0.10, 0.24, lvl - 1.0);
    float bottomInk = u.params.y * u.params.y * 0.5;          // darkness 0...0.8 -> 0...0.32
    float ink = (u.params.x > 0.5) ? fadeCurve(y01, bottomInk) : u.params.y * 0.7;

    // Premultiplied colour and alpha: black from the notch, a cool white frost, and the rest left clear.
    float a = ink + (1.0 - ink) * frostA;
    float3 inkc = float3(0.024, 0.031, 0.05);
    float3 frostc = float3(0.84, 0.88, 0.96);
    float3 col = inkc * ink + frostc * (1.0 - ink) * frostA;

    float sh = clamp(1.0 - (x01 + y01), 0.0, 1.0);             // a sheen across the upper left
    col += sh * sh * 0.08;

    // The light. Faint at the top, bright along the bottom and up the right-hand edge.
    float vert = 0.06 + 0.89 * smoothstep(0.35, 1.0, y01);
    float horiz = 0.55 * smoothstep(0.5, 1.0, x01);
    float line = 1.0 - smoothstep(0.0, 1.5, depth);
    float swirl = 0.85 + 0.15 * sin(atan2(c.y, c.x) * 2.0 - u.time * 0.7);   // a slow shimmer round the edge
    float rim = line * clamp(vert + horiz, 0.0, 1.0) * swirl;
    float glow = exp(-depth / 7.0) * (0.22 * smoothstep(0.5, 1.0, y01) + 0.18 * smoothstep(0.55, 1.0, x01));
    float inner = exp(-pow(depth - 5.5, 2.0) / 3.0) * (0.06 + 0.26 * smoothstep(0.55, 1.0, y01));   // the second edge of a thick pane
    float sweepX = fract(u.time * 0.07);                        // a highlight drifting along the bottom
    float sweep = exp(-pow((x01 - sweepX) * 5.0, 2.0)) * smoothstep(0.82, 1.0, y01) * (1.0 - smoothstep(0.0, 9.0, depth)) * 0.35;
    float light = rim * 0.95 + glow + inner + sweep;

    col = min(col + float3(light), float3(1.0));
    a = min(1.0, a + light * 0.4);                              // the rim has a little body, the clear glass stays clear
    return float4(col * mask, a * mask);                        // premultiplied
}
"""

final class GlassRenderer: NSObject, MTKViewDelegate {
    /// False when there is no Metal or the shader does not compile; the island then uses the layered glass.
    static let available: Bool = {
        guard let dev = MTLCreateSystemDefaultDevice() else { return false }
        do {
            let lib = try dev.makeLibrary(source: glassShaderSource, options: nil)
            return lib.makeFunction(name: "glass_fragment") != nil
        } catch {
            print("Island glass: the shader did not compile: \(error)")
            return false
        }
    }()

    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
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
            print("Island glass: the pipeline did not build: \(error)")
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let t: Double = Date().timeIntervalSinceReferenceDate - start
        let u: [Float] = [
            Float(view.bounds.width), Float(view.bounds.height), Float(t.truncatingRemainder(dividingBy: 600)), 0,
            topRadius, topRadius, bottomRadius, bottomRadius,
            fade ? 1 : 0, darkness, frost, 0
        ]
        enc.setRenderPipelineState(pipeline)
        u.withUnsafeBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 0) }
        }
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
        // The only motion is a slow shimmer (about one turn every 9 s) and a highlight drifting along the bottom. This view is
        // on screen all day, so 60 fps here was a constant GPU load for nothing the eye could see: 15 fps looks identical.
        view.preferredFramesPerSecond = 15
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.wantsLayer = true
        view.layer?.isOpaque = false                   // transparent outside the pane, and clear glass inside it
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
/// (`LiquidGlassBackground`) when "Liquid refraction" is off, the Solid frost is chosen, or Metal is not available.
struct IslandGlass<S: InsettableShape>: View {
    let shape: S
    var frost: Int
    var darkness: Double
    var notchFade: Bool
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        if settings.glassLiquid && frost < 3 && GlassRenderer.available {
            ZStack {
                // Medium and Heavy blur what is behind the island, a little more each step, and only in its lower part
                // (the top is black anyway). Light does not blur at all, so it stays crystal clear.
                if frost >= 1 {
                    Rectangle()
                        .fill(frost == 1 ? Material.ultraThinMaterial : Material.thinMaterial)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black, location: 0.6)],
                                             startPoint: .top, endPoint: .bottom))
                        .environment(\.colorScheme, .dark)
                }
                LiquidGlassMetal(topRadius: topRadius, bottomRadius: bottomRadius, fade: notchFade, darkness: darkness, frost: frost)
            }
        } else {
            LiquidGlassBackground(shape: shape, frost: frost, darkness: darkness, notchFade: notchFade)
        }
    }
}
