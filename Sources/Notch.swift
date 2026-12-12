import SwiftUI
import AppKit
import QuartzCore
import Metal

// The dynamic glass the notch wears when it opens.
//
// Two layers make it, and both are needed:
//   1. an `NSVisualEffectView` with `.behindWindow` blending, the only way to blur what is really
//      behind a transparent panel — the desktop, the window under the notch, the wallpaper;
//   2. a Metal pass over it that draws the pane itself: light crawling through the sheet, the
//      hairline rim, the chromatic split where the edge bends the light, and the glow that gathers
//      along the bottom edge — the parts a SwiftUI material cannot do, and what makes it read as
//      glass instead of a grey card.
//
// The shader is compiled at runtime from the source below, so there is no .metal resource to ship
// and the package stays a single Swift target.

// MARK: - the shader

enum NotchGlassShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct GlassUniforms {
        float2 size;      // drawable, px
        float2 origin;    // rect origin in the drawable, px, y up
        float2 rect;      // rect size, px
        float2 pad0;
        float4 radii;     // top-left, top-right, bottom-right, bottom-left, px
        float4 tint;      // rgb, body alpha
        float4 params;    // x time, y edge width, z pulse, w pixels per point
        float4 extra;     // x darkness, y rim, z sheen, w grain
    };

    struct VSOut {
        float4 position [[position]];
    };

    vertex VSOut notch_glass_v(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VSOut o;
        o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    float hash21(float2 p) {
        p = fract(p * float2(123.34, 345.45));
        p += dot(p, p + 34.345);
        return fract(p.x * p.y);
    }

    float vnoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * (3.0 - 2.0 * f);
        float a = hash21(i);
        float b = hash21(i + float2(1.0, 0.0));
        float c = hash21(i + float2(0.0, 1.0));
        float d = hash21(i + float2(1.0, 1.0));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    float fbm(float2 p) {
        float v = 0.0;
        float a = 0.55;
        for (int i = 0; i < 3; i++) {
            v += a * vnoise(p);
            p *= 2.07;
            a *= 0.5;
        }
        return v;
    }

    // A rounded box with a different radius in each corner: the notch has square shoulders and
    // round double-corners, and one radius for all four never lines up with the clip.
    float sdRoundRect(float2 p, float2 b, float4 r) {
        float rad = (p.y > 0.0) ? ((p.x > 0.0) ? r.y : r.x) : ((p.x > 0.0) ? r.z : r.w);
        float2 q = abs(p) - b + rad;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;
    }

    fragment float4 notch_glass_f(VSOut in [[stage_in]],
                                  constant GlassUniforms &u [[buffer(0)]]) {
        float scalePx = max(u.params.w, 1.0);
        float2 px = float2(in.position.x, u.size.y - in.position.y);
        float2 local = px - (u.origin + u.rect * 0.5);
        float2 hs = u.rect * 0.5;
        float d = sdRoundRect(local, hs, u.radii);
        float inside = smoothstep(1.0, -1.0, d);
        if (inside < 0.004) discard_fragment();

        float t = u.params.x;
        float pulse = u.params.z;
        float edge = saturate(1.0 + d / max(u.params.y, 1.0));     // 1 at the rim, 0 further in
        float rim = saturate(1.0 + d / (1.7 * scalePx));          // the hairline itself

        // Light creeping through the sheet, slowly, and split a hair per channel at the edge.
        float2 q = px * 0.009;
        float2 drift = float2(t * 0.045, -t * 0.032);
        float n0 = fbm(q + drift);
        float nR = fbm(q + float2(0.014, 0.0) + drift);
        float nB = fbm(q - float2(0.014, 0.0) + drift);
        float caustic = smoothstep(0.40, 0.90, n0) * 0.13 * u.extra.z;
        float3 split = float3(nR, n0, nB) * edge * edge * 0.10 * u.extra.z;

        // Light gathering along the lower edge, the way a thick pane bends it into a glow.
        float band = max(u.params.y * 1.15, 26.0 * scalePx);
        float lower = saturate((-local.y - (hs.y - band)) / band);
        float lowerLight = pow(lower, 2.4) * (0.55 + 0.35 * pulse);

        // A sheen skimming across the pane, never at the same place twice.
        float2 dir = normalize(float2(0.8, 1.0));
        float slide = fract(t * 0.055) * 1.7 - 0.35;
        float sweep = exp(-pow((dot(px / max(u.size.x, 1.0), dir) - slide) * 4.5, 2.0)) * 0.075 * u.extra.z;

        // Cool where the light comes from above, warm where it leaves below.
        float up = saturate((local.y + hs.y * 0.05) / (hs.y * 0.95));
        float low = saturate((hs.y * 0.05 - local.y) / (hs.y * 0.95));
        float3 cool = float3(0.52, 0.80, 1.00);
        float3 warm = float3(1.00, 0.87, 0.72);

        // The pane itself is a thin haze, not a white slab: the backdrop has to stay readable
        // through it, and only the shade choice decides how dark the glass sits.
        float hazeA = u.tint.a * (0.5 + 0.6 * edge) * inside;
        float darkA = u.extra.x * 0.62 * (0.45 + 0.55 * (1.0 - edge)) * inside;
        float3 acc = u.tint.rgb * hazeA;
        float a = hazeA + darkA;

        float hi = (rim * (0.50 + 0.30 * pulse) + lowerLight * 0.70 + sweep + caustic) * inside;
        acc += float3(hi) * u.extra.y;
        a += hi * 0.85;

        float fringe = rim * inside * u.extra.y;
        acc += cool * fringe * 0.42 * up + warm * fringe * 0.30 * low;
        a += fringe * 0.30;

        acc += split * inside;

        // A trace of grain, or the gradient bands show on a dark wallpaper.
        float grain = (hash21(px * 1.31 + float2(t * 3.0, t * 1.7)) - 0.5) * u.extra.w * inside;
        acc += grain;
        a += abs(grain) * 0.6;

        a = saturate(a);
        if (a < 0.002) discard_fragment();
        return float4(saturate(acc / max(a, 0.0001)), a);
    }
    """
}

// MARK: - uniforms

/// The shader's struct, in its order and alignment: 96 bytes, 16-byte aligned throughout.
struct NotchGlassUniforms {
    var size: SIMD2<Float> = .zero
    var origin: SIMD2<Float> = .zero
    var rect: SIMD2<Float> = .zero
    var pad0: SIMD2<Float> = .zero
    var radii: SIMD4<Float> = SIMD4(0, 0, 28, 28)
    var tint: SIMD4<Float> = SIMD4(1, 1, 1, 0.2)
    var params: SIMD4<Float> = SIMD4(0, 26, 0, 2)
    var extra: SIMD4<Float> = SIMD4(0.5, 1, 1, 0.012)
}

// MARK: - the renderer

/// Compiles the glass shader once and draws one pane per frame over the blurred backdrop.
final class NotchGlassRenderer {
    static let shared: NotchGlassRenderer? = NotchGlassRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: NotchGlassShader.source, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "notch_glass_v")
            desc.fragmentFunction = library.makeFunction(name: "notch_glass_f")
            let a = desc.colorAttachments[0]!
            a.pixelFormat = .bgra8Unorm
            a.isBlendingEnabled = true
            a.rgbBlendOperation = .add
            a.alphaBlendOperation = .add
            a.sourceRGBBlendFactor = .sourceAlpha
            a.sourceAlphaBlendFactor = .one
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            NSLog("Spindle: the notch glass shader didn't compile: \\(error)")
            return nil
        }
    }

    func draw(_ uniforms: NotchGlassUniforms, into pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable) {
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&u, length: MemoryLayout<NotchGlassUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&u, length: MemoryLayout<NotchGlassUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }
}

// MARK: - the Metal surface

/// The Metal layer the pane is drawn into. It fills its parent and never intercepts the pointer.
final class NotchCrystalView: NSView {
    let metalLayer = CAMetalLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        metalLayer.device = NotchGlassRenderer.shared?.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        layer = metalLayer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        metalLayer.frame = bounds
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale),
                                         height: max(1, bounds.height * scale))
    }
}

// MARK: - the glass

/// Backdrop blur plus the Metal pane. Both are masked to the notch's own outline, so the blurred
/// desktop cannot spill past a corner before SwiftUI's clip gets a chance to apply.
final class NotchGlassView: NSView {
    private let blur = NSVisualEffectView()
    private let crystal = NotchCrystalView()
    private var timer: Timer?
    private var began = CACurrentMediaTime()
    private var moving = true

    var topRadius: CGFloat = 0
    var bottomRadius: CGFloat = 28
    var bodyTint = SIMD4<Float>(1, 1, 1, 0.05)
    var darkness: Float = 0.3
    var material: NSVisualEffectView.Material = .underWindowBackground
    var pulse: () -> Double = { 0 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        blur.blendingMode = .behindWindow
        blur.state = .active
        // The island is a dark card whatever the system appearance is; without this it turns
        // milky in Light mode and the rim reads as a border on a grey box.
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.autoresizingMask = [.width, .height]
        addSubview(blur)
        crystal.autoresizingMask = [.width, .height]
        addSubview(crystal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        blur.frame = bounds
        crystal.frame = bounds
        let path = CGMutablePath()
        let w = bounds.width, h = bounds.height
        let tr = max(0, min(topRadius, min(w, h) / 2))
        let br = max(0, min(bottomRadius, min(w, h) / 2))
        path.move(to: CGPoint(x: 0, y: tr))
        path.addLine(to: CGPoint(x: 0, y: h - br))
        if br > 0.5 {
            path.addArc(tangent1End: CGPoint(x: 0, y: h), tangent2End: CGPoint(x: br, y: h), radius: br)
        } else {
            path.addLine(to: CGPoint(x: 0, y: h))
        }
        path.addLine(to: CGPoint(x: w - br, y: h))
        if br > 0.5 {
            path.addArc(tangent1End: CGPoint(x: w, y: h), tangent2End: CGPoint(x: w, y: h - br), radius: br)
        } else {
            path.addLine(to: CGPoint(x: w, y: h))
        }
        path.addLine(to: CGPoint(x: w, y: tr))
        if tr > 0.5 {
            path.addArc(tangent1End: CGPoint(x: w, y: 0), tangent2End: CGPoint(x: w - tr, y: 0), radius: tr)
        } else {
            path.addLine(to: CGPoint(x: w, y: 0))
        }
        path.addLine(to: CGPoint(x: tr, y: 0))
        if tr > 0.5 {
            path.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: 0, y: tr), radius: tr)
        } else {
            path.addLine(to: CGPoint(x: 0, y: 0))
        }
        path.closeSubpath()
        let mask = CAShapeLayer()
        mask.path = path
        layer?.mask = mask
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { start() }
    }

    func configure(top: CGFloat, bottom: CGFloat, tint: SIMD4<Float>, dark: Float,
                   material: NSVisualEffectView.Material, moving on: Bool, pulse p: @escaping () -> Double) {
        topRadius = top
        bottomRadius = bottom
        bodyTint = tint
        darkness = dark
        pulse = p
        if blur.material != material { blur.material = material }
        needsLayout = true
        if moving != on {
            moving = on
            stop()
            if window != nil { start() }
        }
    }

    func start() {
        guard timer == nil else { return }
        draw()
        guard moving else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.draw() }
        RunLoop.main.add(t, forMode: .common)      // keeps moving while a menu or a drag is tracking
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func draw() {
        guard let renderer = NotchGlassRenderer.shared,
              bounds.width > 1, bounds.height > 1,
              let drawable = crystal.metalLayer.nextDrawable() else { return }
        let layer = crystal.metalLayer
        let scale = Float(layer.contentsScale)

        var u = NotchGlassUniforms()
        u.size = SIMD2<Float>(Float(layer.drawableSize.width), Float(layer.drawableSize.height))
        u.rect = u.size
        u.radii = SIMD4<Float>(Float(topRadius) * scale, Float(topRadius) * scale,
                               Float(bottomRadius) * scale, Float(bottomRadius) * scale)
        u.tint = bodyTint
        u.params = SIMD4<Float>(Float(CACurrentMediaTime() - began), 26 * scale,
                                Float(min(max(pulse(), 0), 1)), scale)
        u.extra = SIMD4<Float>(darkness, 1, 1, 0.012)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        renderer.draw(u, into: pass, drawable: drawable)
    }
}

// MARK: - the SwiftUI view

/// The glass the island wears in Settings > Island > Look > Glass. The two radii and the frost and
/// darkness settings are the same ones the old SwiftUI material took, so switching the background
/// does not change the shape of the island itself.
struct NotchGlass: View {
    var topRadius: CGFloat = 0
    var bottomRadius: CGFloat = 28
    /// 0 Light, 1 Medium, 2 Heavy, 3 Solid.
    var frost: Int = 0
    var darkness: Double = 0.3
    var tint: Color = .white
    var animated: Bool = true
    /// Read every frame by the shader, so the rim can breathe with the music without re-rendering the island.
    var pulse: () -> Double = { 0 }

    private var level: Int { min(max(frost, 0), 3) }

    /// Measured against a vivid backdrop in the running panel: `.underWindowBackground` keeps the
    /// colour but lifts blacks into a grey haze (the card goes milky over a dark wallpaper), and
    /// `.underPageBackground` goes the other way and all but swallows the backdrop. `.hudWindow`
    /// keeps both — dark stays dark, and the desktop's colour still comes through the blur — so
    /// frost is carried by the haze in the Metal pass rather than by swapping materials.
    private var material: NSVisualEffectView.Material { .hudWindow }

    /// A thin haze over the blurred backdrop: enough to frost it, never enough to hide it.
    private var haze: Double { 0.03 + Double(level) * 0.015 }

    /// How much the pane dims what is behind it. This is the old "darkness" slider, which used to
    /// add a black sheet over the material — now the Metal pass carries it.
    private var shade: Double { min(1, max(0, darkness)) * (level == 3 ? 0.55 : 1) }

    private var colour: SIMD4<Float> {
        let ns = NSColor(tint).usingColorSpace(.sRGB) ?? .white
        return SIMD4<Float>(Float(ns.redComponent), Float(ns.greenComponent),
                            Float(ns.blueComponent), Float(haze))
    }

    var body: some View {
        ZStack {
            // Solid is the one frost that still wants a nearly opaque card behind the glass.
            if level == 3 { Color(white: 0.07) }
            NotchGlassSurface(topRadius: topRadius, bottomRadius: bottomRadius, material: material,
                              tint: colour, dark: Float(shade), animated: animated, pulse: pulse)
        }
        .allowsHitTesting(false)
    }
}

struct NotchGlassSurface: NSViewRepresentable {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var material: NSVisualEffectView.Material
    var tint: SIMD4<Float>
    var dark: Float
    var animated: Bool
    var pulse: () -> Double

    func makeNSView(context: Context) -> NotchGlassView {
        let view = NotchGlassView(frame: .zero)
        apply(to: view)
        return view
    }

    func updateNSView(_ view: NotchGlassView, context: Context) {
        apply(to: view)
    }

    static func dismantleNSView(_ view: NotchGlassView, coordinator: ()) {
        view.stop()
    }

    private func apply(to view: NotchGlassView) {
        view.configure(top: topRadius, bottom: bottomRadius, tint: tint, dark: dark,
                       material: material, moving: animated, pulse: pulse)
    }
}
