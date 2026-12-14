import Foundation

// ZoomBlurEffect: the radial blur of a camera punching in or pulling back, and the Metal shader that draws a word with
// both the zoom blur and the directional blur. A word is one textured quad; for every pixel the shader takes eight
// samples along the path the word travelled during the exposure (sliding by `smear`, and growing or shrinking about
// the word's centre), so the streaks are real motion, not a filter laid on top. Eight (not sixteen) samples is deliberate: a fast word then
// shows a few distinct overlapping copies, as the reference does, instead of a perfectly smooth smear. A word that is not moving takes one
// sample and is perfectly sharp.

enum ZoomBlurEffect {
    /// Zoom trail: the log of how much bigger the word is now than an exposure ago (positive = growing), limited so a
    /// word never smears past a recognisable size. The shader walks back along this to the earlier size.
    static func trail(emNow: Double, emBefore: Double, gain: Double) -> Float {
        if gain <= 0.001 || emNow <= 0 || emBefore <= 0 { return 0 }
        let z: Double = log(emNow / emBefore) * gain * 1.4
        // soft threshold: a word that has only just started to move shows two crisp copies, one flying hard is streaked
        let soft: Double = (z < 0 ? -1 : 1) * pow(abs(z), 1.5) / 0.59
        return Float(min(max(soft, -0.9), 0.9))
    }
}

/// One layer. Every member is a float4 so the Swift and Metal layouts are identical (96 bytes).
struct KineticUniforms {
    /// viewport width, height (pixels)
    var view: SIMD4<Float> = .zero
    /// word centre x, y (pixels), rotation (radians), opacity
    var place: SIMD4<Float> = .zero
    /// texture width, height (texels), row of the word's visual centre (texels from the top), pixels per texel
    var tex: SIMD4<Float> = .zero
    /// smear x, y (pixels), zoom trail (log), mip bias
    var blur: SIMD4<Float> = .zero
    /// rgb, glow strength
    var color: SIMD4<Float> = SIMD4(1, 1, 1, 0.06)
    /// quad half width, half height (pixels)
    var quad: SIMD4<Float> = .zero
}

enum KineticShader {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct KineticUniforms {
        float4 view;
        float4 place;
        float4 tex;
        float4 blur;
        float4 color;
        float4 quad;
    };

    struct KVOut {
        float4 position [[position]];
    };

    vertex KVOut kinetic_v(uint vid [[vertex_id]], constant KineticUniforms &U [[buffer(0)]]) {
        float2 c = float2((vid & 1u) != 0u ? 1.0 : -1.0, (vid & 2u) != 0u ? 1.0 : -1.0);
        float2 local = c * U.quad.xy;
        float cr = cos(U.place.z);
        float sr = sin(U.place.z);
        float2 rotated = float2(cr * local.x - sr * local.y, sr * local.x + cr * local.y);
        float2 pos = U.place.xy + rotated;
        KVOut o;
        o.position = float4(pos.x / U.view.x * 2.0 - 1.0, 1.0 - pos.y / U.view.y * 2.0, 0.0, 1.0);
        return o;
    }

    fragment float4 kinetic_f(KVOut in [[stage_in]],
                              constant KineticUniforms &U [[buffer(0)]],
                              texture2d<float> tex [[texture(0)]],
                              sampler smp [[sampler(0)]]) {
        float2 rel = in.position.xy - U.place.xy;
        float cr = cos(U.place.z);
        float sr = sin(U.place.z);
        rel = float2(cr * rel.x + sr * rel.y, -sr * rel.x + cr * rel.y);   // back into the word's own axes

        float2 texSize = U.tex.xy;
        float2 centreTexel = float2(texSize.x * 0.5, U.tex.z);
        float ppt = U.tex.w;
        float2 dirv = U.blur.xy;
        float zoom = U.blur.z;
        float lb = U.blur.w;

        float cov = 0.0;
        if (length(dirv) < 0.5 && fabs(zoom) < 0.004) {
            float2 uv = (rel / ppt + centreTexel) / texSize;
            cov = tex.sample(smp, uv, bias(lb)).r;
        } else {
            float acc = 0.0;
            float wsum = 0.0;
            for (int k = 0; k < 8; k++) {
                float t = float(k) / 7.0;
                float f = exp(-zoom * t);                               // the size it was t of an exposure ago
                float2 q = (rel - dirv * t) / (ppt * f);
                float2 uv = (q + centreTexel) / texSize;
                float w = 1.0 - 0.6 * t;
                acc += w * tex.sample(smp, uv, bias(lb)).r;
                wsum += w;
            }
            cov = acc / wsum;
        }

        // a very restrained bloom from a blurry mip
        float2 uv0 = (rel / ppt + centreTexel) / texSize;
        float halo = tex.sample(smp, uv0, level(4.5)).r;
        float a = clamp(cov + halo * U.color.w * (1.0 - cov), 0.0, 1.0) * U.place.w;
        return float4(U.color.rgb * a, a);                              // premultiplied
    }
    """
}
