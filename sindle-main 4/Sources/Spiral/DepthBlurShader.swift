import Foundation
import simd

// DepthBlurShader: the Metal source for the orbit.
//
//   spiral_v / spiral_f   one word. The vertex shader bends a flat strip of text around the orbit: every point of the
//                         strip goes to the angle  beta = wordAngle + x / radius  and the distance  radius - height,
//                         so the baseline follows the circle with the tops of the letters toward the centre. A little
//                         perspective makes the part of the word nearest the viewer a touch taller.
//                         The fragment shader does the blurs and the 3D look:
//                           - motion blur: taps spread along the word's own direction of travel, by how far it moved
//                             during the exposure (zero for a settled word, so the active word is sharp)
//                           - depth blur: a mip level, so words far round the orbit are slightly soft
//                           - thickness: the silhouette stacked toward the lower left, in grey, for the active word
//                           - a restrained glow from a very blurry mip, and a faint bright edge on the upper rims
//   ring_v / ring_f      the two thin rings the words travel on, and the soft light behind the orbit.

/// One word. Every member is a float4 so the Swift and Metal layouts are identical (112 bytes).
struct SpiralWordUniforms {
    /// orbit centre x, y (pixels), radius under the word's middle (pixels), word angle (radians)
    var geom: SIMD4<Float> = .zero
    /// viewport width, height, pixels per texel, perspective strength
    var view: SIMD4<Float> = .zero
    /// texture width, height (texels), baseline position (v), height of the ring line above the baseline (pixels)
    var tex: SIMD4<Float> = .zero
    /// strip extension in u and v beyond the texture, motion smear in texels (x right, y down in the texture)
    var pad: SIMD4<Float> = .zero
    /// rgb, overall alpha
    var color: SIMD4<Float> = SIMD4(1, 0.98, 0.93, 1)
    /// mip level for depth blur, thickness (0...1), glow, rim light
    var look: SIMD4<Float> = .zero
    /// thickness direction in texels (x, y), soft shadow offset in texels (x, y)
    var ext: SIMD4<Float> = .zero
}

struct SpiralRingUniforms {
    /// orbit centre x, y, viewport width, height (pixels)
    var geom: SIMD4<Float> = .zero
    /// outer radius, inner radius, line width (pixels), light strength
    var radii: SIMD4<Float> = .zero
    /// outer ring strength, inner ring strength, unused, unused
    var strength: SIMD4<Float> = .zero
}

enum DepthBlurShader {
    static let columns: Int = 64

    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct SpiralWordUniforms {
        float4 geom;
        float4 view;
        float4 tex;
        float4 pad;
        float4 color;
        float4 look;
        float4 ext;
    };

    struct SpiralRingUniforms {
        float4 geom;
        float4 radii;
        float4 strength;
    };

    struct SpiralVOut {
        float4 position [[position]];
        float2 uv;
    };

    // MARK: a word, bent around the orbit

    vertex SpiralVOut spiral_v(uint vid [[vertex_id]], constant SpiralWordUniforms &U [[buffer(0)]]) {
        uint col = vid >> 1u;
        uint row = vid & 1u;
        float s = float(col) / 64.0;
        float uvx = mix(-U.pad.x, 1.0 + U.pad.x, s);
        float uvy = row == 0u ? -U.pad.y : 1.0 + U.pad.y;

        float lx = (uvx - 0.5) * U.tex.x * U.view.z;              // along the baseline, pixels
        float ly = (U.tex.z - uvy) * U.tex.y * U.view.z - U.tex.w; // above the ring line, pixels (up is positive)

        float beta = U.geom.w + lx / max(U.geom.z, 1.0);
        float persp = 1.0 + U.view.w * cos(beta);                 // nearer the bottom reads a little taller
        float r = U.geom.z - ly * persp;
        float2 pos = U.geom.xy + float2(sin(beta), cos(beta)) * r;

        SpiralVOut o;
        o.position = float4(pos.x / U.view.x * 2.0 - 1.0, 1.0 - pos.y / U.view.y * 2.0, 0.0, 1.0);
        o.uv = float2(uvx, uvy);
        return o;
    }

    fragment float4 spiral_f(SpiralVOut in [[stage_in]],
                             constant SpiralWordUniforms &U [[buffer(0)]],
                             texture2d<float> tex [[texture(0)]],
                             sampler smp [[sampler(0)]]) {
        float2 uv = in.uv;
        float2 tsz = float2(float(tex.get_width()), float(tex.get_height()));
        float lod = U.look.x;
        float2 smear = U.pad.zw;
        float smearLen = length(smear);

        // the word itself, smeared along its direction of travel when it is moving
        float cov = 0.0;
        if (smearLen > 1.0) {
            float2 stp = smear / tsz;
            float acc = 0.0;
            float wsum = 0.0;
            for (int i = 0; i < 13; i++) {
                float t = float(i) / 12.0;
                float w = 1.0 - 0.45 * t;
                acc += w * tex.sample(smp, uv + stp * t, level(lod)).r;
                wsum += w;
            }
            cov = acc / wsum;
        } else {
            cov = tex.sample(smp, uv, level(lod)).r;
        }

        // faint bright edge where a letter's top rim catches the light
        float below = tex.sample(smp, uv + float2(0.0, 2.0 / tsz.y), level(lod)).r;
        float rim = clamp((cov - below) * 2.0, 0.0, 1.0) * U.look.w;

        // thickness: the silhouette stacked toward the lower left, darker the deeper it goes
        float3 extCol = float3(0.0);
        float extA = 0.0;
        if (U.look.y > 0.01) {
            float2 dir = U.ext.xy / tsz;
            for (int k = 6; k >= 1; k--) {
                float kk = float(k) / 6.0;
                float c = tex.sample(smp, uv - dir * kk, level(0)).r;
                float3 tone = mix(float3(0.66, 0.66, 0.72), float3(0.30, 0.31, 0.38), kk);
                extCol = mix(extCol, tone, c);
                extA = max(extA, c);
            }
            extA *= U.look.y * (1.0 - clamp(smearLen / 24.0, 0.0, 1.0)); // a smeared word has no crisp thickness
        }

        // very soft shadow and a restrained glow from blurry mips
        float2 so = U.ext.zw / tsz;
        float shadow = tex.sample(smp, uv - so, level(2.5)).r * 0.30 * U.look.y;
        float halo = tex.sample(smp, uv, level(4.0)).r;

        float3 ivory = U.color.rgb;
        float3 face = mix(ivory, float3(1.0), rim * 0.35);
        float glowA = clamp(halo * U.look.z, 0.0, 1.0);
        float3 rgb = ivory * glowA;                               // premultiplied
        float a = glowA;
        rgb = rgb * (1.0 - extA) + extCol * extA;
        a = a * (1.0 - extA) + extA;
        rgb = rgb * (1.0 - cov) + face * cov;
        a = a * (1.0 - cov) + cov;
        a = min(a + shadow * (1.0 - a), 1.0);                     // the shadow only darkens what is behind
        return float4(rgb, a) * U.color.a;
    }

    // MARK: the rings

    struct RingVOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex RingVOut ring_v(uint vid [[vertex_id]]) {
        float2 p = float2(vid == 1u ? 3.0 : -1.0, vid == 2u ? 3.0 : -1.0);
        RingVOut o;
        o.position = float4(p, 0.0, 1.0);
        o.uv = p * 0.5 + 0.5;
        return o;
    }

    fragment float4 ring_f(RingVOut in [[stage_in]], constant SpiralRingUniforms &U [[buffer(0)]]) {
        float2 p = float2(in.uv.x * U.geom.z, (1.0 - in.uv.y) * U.geom.w);
        float2 d = p - U.geom.xy;
        float r = length(d);
        float ang = atan2(d.x, d.y);                         // 0 at the bottom
        float bias = 0.35 + 0.65 * (0.5 + 0.5 * cos(ang));   // the rings are brightest near the viewer
        float w = max(U.radii.z, 0.5);

        float lineOut = (1.0 - smoothstep(0.0, w, fabs(r - U.radii.x))) * U.strength.x;
        float lineIn = (1.0 - smoothstep(0.0, w, fabs(r - U.radii.y))) * U.strength.y;
        float gl = (r - U.radii.x) / (w * 7.0);
        float glow = exp(-gl * gl) * 0.22 * U.strength.x;

        float lines = (lineOut + lineIn) * bias + glow * bias * 0.5;

        // gentle ambient light around the orbit
        float k = r / (U.radii.x * 1.7);
        float light = exp(-k * k) * U.radii.w;

        float3 col = float3(0.78, 0.83, 0.96) * lines + float3(0.16, 0.24, 0.50) * light;
        return float4(col, max(col.r, max(col.g, col.b)));
    }
    """
}
