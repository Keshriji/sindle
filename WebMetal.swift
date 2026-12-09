import SwiftUI
import AppKit
import MetalKit

// The Web style's backdrop, drawn by a Metal shader: the album cover, softly blurred and drifting slowly, with six translucent
// washes of the cover's own colours flowing over it, a slow silky sheen, a dark top and bottom, a vignette and a fine grain.
// It follows the same pattern as the Lens backdrop (LensRenderer): a full-screen triangle, the cover as a texture with a mip
// chain so the blur is just a read of a small mip, and about 30 frames a second.

private let webShaderSource: String = """
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

struct WebU {
    float2 res; float asp; float time;
    float level; float p0; float p1; float p2;
    float4 col[6];   // the cover's colours
};

vertex VOut web_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

float whash(float2 p) {
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

// Screen position (y down) to cover position, the cover filling the screen.
float2 wcover(float2 uv, float asp, float2 res) {
    float sa = res.x / res.y;
    float2 s = (asp > sa) ? float2(sa / asp, 1.0) : float2(1.0, asp / sa);
    return (uv - 0.5) * s + 0.5;
}

// Soft-light blend of a colour s over b.
float3 wsoft(float3 b, float3 s) {
    float3 d = select(sqrt(b), ((16.0 * b - 12.0) * b + 4.0) * b, b <= 0.25);
    float3 lo = b - (1.0 - 2.0 * s) * b * (1.0 - b);
    float3 hi = b + (2.0 * s - 1.0) * (d - b);
    return select(hi, lo, s <= 0.5);
}

fragment float4 web_fragment(VOut in [[stage_in]], constant WebU& u [[buffer(0)]],
                             texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 uv = float2(in.uv.x, 1.0 - in.uv.y);
    float t = u.time;
    float a = max(u.res.x / u.res.y, 0.0001);
    float lvl = clamp(u.level, 0.0, 1.0);

    // the cover drifts: a slow turn, a slow slide, a slow breath, and a gentle liquid warp
    float2 q = (uv - 0.5) * float2(a, 1.0);
    float rot = 0.1 * sin(t * 0.05);
    float cs = cos(rot);
    float sn = sin(rot);
    q = float2(cs * q.x - sn * q.y, sn * q.x + cs * q.y);
    q += 0.035 * float2(sin(q.y * 3.1 + t * 0.11) + 0.5 * sin(q.y * 6.3 - t * 0.07),
                        cos(q.x * 2.7 - t * 0.09) + 0.5 * cos(q.x * 5.9 + t * 0.06));
    float zoom = 1.0 / (1.3 + 0.1 * sin(t * 0.037));
    float2 off = float2(-0.06 * sin(t * 0.04), 0.05 * cos(t * 0.031));
    float2 suv = q / float2(a, 1.0) * zoom + 0.5 + off;
    float2 cuv = wcover(suv, u.asp, u.res);

    // soft, wide blur: a few reads of a small mip around the point
    float3 base = tex.sample(smp, cuv, level(5.0)).rgb;
    for (int i = 0; i < 5; i++) {
        float ang = float(i) * 1.2566;
        base += tex.sample(smp, cuv + 0.03 * float2(cos(ang), sin(ang)), level(4.5)).rgb;
    }
    base /= 6.0;
    float3 col = base * 0.9;

    // six translucent washes of the cover's colours, drifting slowly (soft light, so they tint without washing out)
    float2 sq = float2(uv.x * a, uv.y);
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float ang = t * (0.03 + fi * 0.007) + fi * 1.9;
        float2 c = float2((0.5 + 0.42 * sin(ang)) * a, 0.5 + 0.38 * cos(ang * 0.83 + fi));
        float r = max(a, 1.0) * (0.36 + 0.08 * sin(ang * 1.3));
        float f = clamp(1.0 - length(sq - c) / r, 0.0, 1.0);
        float al = f * min(1.0, 0.55 + 0.15 * lvl);
        col = mix(col, wsoft(col, u.col[i].rgb), al);
    }

    // a slow silky sheen of two of the colours drifting across
    float flowv = sin((sq.x * 0.9 + sq.y * 1.4) * 2.2 + t * 0.08 + sin(sq.y * 3.0 + t * 0.05) * 1.2);
    float sheen = smoothstep(0.55, 1.0, flowv * 0.5 + 0.5);
    float3 sc = mix(u.col[1].rgb, u.col[4].rgb, 0.5 + 0.5 * sin(t * 0.05));
    col = 1.0 - (1.0 - col) * (1.0 - sc * sheen * (0.16 + 0.06 * lvl));

    // dark top and bottom so the words read, and a vignette
    float y = uv.y;
    float sh = (y < 0.45) ? mix(0.78, 0.18, y / 0.45)
             : ((y < 0.8) ? mix(0.18, 0.30, (y - 0.45) / 0.35) : mix(0.30, 0.92, (y - 0.8) / 0.2));
    col = mix(col, float3(0.04, 0.02, 0.01), sh);
    float rr = length((uv - 0.5) * float2(a, 1.0));
    col *= 1.0 - 0.45 * smoothstep(0.3 * min(a, 1.0), 0.75 * max(a, 1.0), rr);

    // fine film grain
    float g = whash(floor(in.pos.xy) + floor(t * 24.0) * 17.0) - 0.5;
    col += g * 0.06;
    return float4(clamp(col, 0.0, 1.0), 1.0);
}
"""

/// Draws the Web backdrop shader full screen, about 30 times a second. If Metal or the shader is not available, it draws black.
final class WebRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var placeholder: MTLTexture?
    private var aspect: Float = 1
    private var colours: [Float] = WebRenderer.fallbackColours
    private var currentImage: NSImage?
    private let audio: AudioLevel
    private var flowTime: Double = 0
    private var lastTick: Double = Date().timeIntervalSinceReferenceDate

    var metalDevice: MTLDevice? { device }

    static let fallbackColours: [Float] = [
        0.94, 0.50, 0.16, 0, 0.62, 0.22, 0.08, 0, 0.98, 0.72, 0.40, 0,
        0.40, 0.14, 0.06, 0, 0.88, 0.38, 0.14, 0, 0.70, 0.30, 0.10, 0
    ]

    init(audio: AudioLevel) {
        self.audio = audio
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.queue = dev?.makeCommandQueue()
        super.init()
        guard let dev else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: webShaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "web_vertex")
            desc.fragmentFunction = lib.makeFunction(name: "web_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            print("Web: the shader did not compile: \(error)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sampler = dev.makeSamplerState(descriptor: sd)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        if let t = dev.makeTexture(descriptor: td) {
            let px: [UInt8] = [12, 8, 6, 255]
            t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: px, bytesPerRow: 4)
            placeholder = t
        }
    }

    /// Hands the renderer a new cover: a texture with a mip chain, and six of the cover's colours, worked out once here.
    func setImage(_ img: NSImage?) {
        guard let device, let img else { return }
        if let cur = currentImage, cur === img { return }
        currentImage = img
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .generateMipmaps: true,
            .SRGB: false,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
        ]
        if let tex = try? loader.newTexture(cgImage: cg, options: options) {
            texture = tex
            aspect = Float(tex.width) / Float(max(tex.height, 1))
        }
        colours = WebRenderer.palette(cg)
    }

    /// Six colours: the average of each cell of a 3 x 2 grid over the cover, made more vivid. 24 numbers (r, g, b, 0 each).
    private static func palette(_ cg: CGImage) -> [Float] {
        let w = 48
        let h = 32
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        let ok: Bool = data.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !ok { return fallbackColours }
        var out: [Float] = []
        for gy in 0..<2 {
            for gx in 0..<3 {
                var r: Double = 0
                var g: Double = 0
                var b: Double = 0
                for y in (gy * 16)..<(gy * 16 + 16) {
                    for x in (gx * 16)..<(gx * 16 + 16) {
                        let o: Int = (y * w + x) * 4
                        r += Double(data[o]); g += Double(data[o + 1]); b += Double(data[o + 2])
                    }
                }
                r /= 256 * 255; g /= 256 * 255; b /= 256 * 255
                let mean: Double = (r + g + b) / 3
                out.append(Float(min(1, max(0, mean + (r - mean) * 1.5))))
                out.append(Float(min(1, max(0, mean + (g - mean) * 1.5))))
                out.append(Float(min(1, max(0, mean + (b - mean) * 1.5))))
                out.append(0)
            }
        }
        return out
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let now: Double = Date().timeIntervalSinceReferenceDate
        let dt: Double = min(0.25, max(0, now - lastTick))
        lastTick = now
        // the drift speed is the Flow setting; adding up the steps means moving the slider never makes the colours jump
        flowTime += dt * SettingsStore.shared.webFlow
        let level: Double = min(1, max(0, audio.level))
        let size: CGSize = view.drawableSize
        var u: [Float] = [
            Float(size.width), Float(size.height), aspect, Float(flowTime),
            Float(level), 0, 0, 0
        ]
        u.append(contentsOf: colours)
        enc.setRenderPipelineState(pipeline)
        u.withUnsafeBytes { raw in
            if let base = raw.baseAddress { enc.setFragmentBytes(base, length: raw.count, index: 0) }
        }
        enc.setFragmentTexture(texture ?? placeholder, index: 0)
        if let sampler { enc.setFragmentSamplerState(sampler, index: 0) }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}

struct WebMetalView: NSViewRepresentable {
    let image: NSImage?
    let audio: AudioLevel

    static var isAvailable: Bool { MTLCreateSystemDefaultDevice() != nil }

    func makeCoordinator() -> WebRenderer {
        WebRenderer(audio: audio)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 30
        view.clearColor = MTLClearColor(red: 0.047, green: 0.024, blue: 0.016, alpha: 1)
        view.delegate = context.coordinator
        context.coordinator.setImage(image)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.setImage(image)
    }
}
