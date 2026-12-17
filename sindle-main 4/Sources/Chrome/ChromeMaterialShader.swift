import Foundation
import simd

// ChromeMaterialShader: the liquid-chrome material, as a Metal shader compiled from source at launch.
//
// How a word becomes a chrome object (no 3D mesh needed, so it stays one cheap quad per letter):
//   1. ChromeGlyphField turns the word into a texture holding a signed distance field, a local "inflate radius", and two
//      blurred copies of the shape (see that file).
//   2. This shader reads the distance field, builds a surface normal as if every stroke were a round tube (a quarter-circle
//      bevel whose radius follows the stroke's own thickness), tilts it a little more with the shape's overall curvature,
//      then reflects the view ray off that normal into a procedural studio environment: a dark navy sky, a graphite
//      horizon line, a bright ground, two soft-boxes and a thin strip light. That mapping is what makes it read as mirror
//      metal instead of a gradient.
//   3. A slim stack of down-shifted copies of the silhouette gives the 3D extrusion; the blurred copy gives ambient
//      occlusion and a faint bloom.
//
// The same maths is written in numpy in Tools/chrome_look_prototype.py, which is how the numbers were tuned against the
// reference video. If you change a constant here, change it there too and re-render to compare.

/// Per-letter draw uniforms. Every member is a float4 so the Swift and Metal layouts are identical (128 bytes).
struct ChromeUniforms {
    /// centre x, centre y, half width, half height of the whole word's rectangle, in drawable pixels
    var rect: SIMD4<Float> = .zero
    /// viewport width, viewport height, pixels per texel, texels per em
    var view: SIMD4<Float> = .zero
    /// segment start u, segment end u, feather width (u), pivot u. The segments of one word add up to exactly one.
    var seg: SIMD4<Float> = .zero
    /// letter shift x, y in pixels, rotation in radians, overall alpha
    var move: SIMD4<Float> = SIMD4(0, 0, 0, 1)
    /// tint rgb, tint amount (0 = pure silver)
    var tint: SIMD4<Float> = SIMD4(1, 1, 1, 0)
    /// shine, dim (0 = active, 1 = most subdued), extrusion depth in em, bloom
    var look: SIMD4<Float> = SIMD4(1, 0, 0.012, 1)
    /// environment phase (radians), strip-light lift, overall curvature, tilt bias
    var env: SIMD4<Float> = SIMD4(0, 0, 1, 0)
    /// top row (v) of the ink, bottom row (v) of the ink, spare, spare
    var rows: SIMD4<Float> = SIMD4(0, 1, 0, 0)
}

/// A four-point star glint.
struct ChromeStarUniforms {
    /// centre x, centre y, quad half size in pixels, rotation
    var rect: SIMD4<Float> = .zero
    /// viewport width, viewport height, intensity, star size in pixels
    var view: SIMD4<Float> = .zero
    var color: SIMD4<Float> = SIMD4(1, 0.98, 0.95, 1)
}

enum ChromeMaterialShader {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct ChromeUniforms {
        float4 rect;
        float4 view;
        float4 seg;
        float4 move;
        float4 tint;
        float4 look;
        float4 env;
        float4 rows;
    };

    struct StarUniforms {
        float4 rect;
        float4 view;
        float4 color;
    };

    struct ChromeVOut {
        float4 position [[position]];
        float2 uv;
    };

    constant float3 kLum = float3(0.30, 0.59, 0.11);

    // MARK: helpers

    static float sstep(float a, float b, float x) {
        float t = clamp((x - a) / (b - a), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    static float blob(float az, float e, float a0, float e0, float sa, float se, float k) {
        float da = atan2(sin(az - a0), cos(az - a0));
        float x = da * 0.921 / sa;
        float y = (e - e0) / se;
        return k * exp(-(x * x + y * y));
    }

    // The studio the metal reflects. r is the reflected ray: y up, z toward the viewer.
    static float3 chrome_env(float3 r, float phase, float lift) {
        float az = atan2(r.x, r.z) + phase;
        float e = r.y;
        float3 gLo = float3(0.42, 0.43, 0.48);
        float3 gHi = float3(1.55, 1.46, 1.30);
        float3 sHor = float3(0.72, 0.80, 0.96);
        float3 sTop = float3(0.05, 0.08, 0.22);
        float3 ground = mix(gLo, gHi, pow(sstep(-1.0, -0.05, e), 1.4));
        float3 sky = mix(sHor, sTop, pow(sstep(0.04, 0.78, e), 0.8));
        float3 col = mix(ground, sky, sstep(-0.05, 0.10, e));
        float q = (e - 0.01) / 0.10;
        float band = exp(-q * q);
        col = mix(col, float3(0.05, 0.055, 0.085), band * 0.93);
        float key = blob(az, e, -0.50, 0.52, 0.30, 0.22, 3.0) + blob(az, e, 0.85, 0.34, 0.14, 0.12, 1.4);
        float strip = blob(az, e, 0.0, 0.30 + 0.02 * lift, 2.6, 0.030, 0.9) * (0.65 + 0.35 * cos(az * 2.0 + 0.8));
        float flr = blob(az, e, 0.3, -0.50, 0.9, 0.18, 0.35);
        col += float3(key + strip + flr);
        float behind = sstep(-0.35, 0.35, r.z);
        return col * (0.55 + 0.45 * behind);
    }

    // MARK: the word

    vertex ChromeVOut chrome_v(uint vid [[vertex_id]], constant ChromeUniforms &U [[buffer(0)]]) {
        float2 c = float2(float(vid & 1u), float((vid >> 1u) & 1u));
        float ua = clamp(U.seg.x - 1.5 * U.seg.z, 0.0, 1.0);
        float ub = clamp(U.seg.y + 1.5 * U.seg.z, 0.0, 1.0);
        float2 uv = float2(mix(ua, ub, c.x), c.y);
        float2 local = (uv - 0.5) * 2.0 * U.rect.zw;
        float pivotX = (U.seg.w - 0.5) * 2.0 * U.rect.z;
        float2 rel = local - float2(pivotX, 0.0);
        float cs = cos(U.move.z);
        float sn = sin(U.move.z);
        float2 rot = float2(rel.x * cs - rel.y * sn, rel.x * sn + rel.y * cs);
        float2 p = U.rect.xy + float2(pivotX, 0.0) + rot + U.move.xy;
        ChromeVOut o;
        o.position = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0.0, 1.0);
        o.uv = uv;
        return o;
    }

    fragment float4 chrome_f(ChromeVOut in [[stage_in]],
                             constant ChromeUniforms &U [[buffer(0)]],
                             texture2d<float> tex [[texture(0)]],
                             sampler smp [[sampler(0)]]) {
        float2 uv = in.uv;
        float f = max(U.seg.z, 0.00001);
        float wgt = sstep(U.seg.x - f, U.seg.x + f, uv.x) * (1.0 - sstep(U.seg.y - f, U.seg.y + f, uv.x));
        if (wgt <= 0.002) { return float4(0.0); }

        float2 tsz = float2(float(tex.get_width()), float(tex.get_height()));
        float2 px = 1.0 / tsz;
        float em = U.view.w;
        float S = 0.30 * em;
        float aa = 0.75 / max(U.view.z, 0.05);

        float4 c0 = tex.sample(smp, uv, level(0));
        float sd = (c0.r * 2.0 - 1.0) * S;

        // gradient of the distance field and of the pillow (blurred shape), by central differences
        float2 hx = float2(px.x * 1.5, 0.0);
        float2 hy = float2(0.0, px.y * 1.5);
        float4 xp = tex.sample(smp, uv + hx, level(0));
        float4 xm = tex.sample(smp, uv - hx, level(0));
        float4 yp = tex.sample(smp, uv + hy, level(0));
        float4 ym = tex.sample(smp, uv - hy, level(0));
        float2 g = float2(xp.r - xm.r, yp.r - ym.r);
        g = g / max(length(g), 0.00001);
        float pgx = (xp.b - xm.b) / 3.0;
        float pgy = (yp.b - ym.b) / 3.0;

        // quarter-circle bevel: the surface leans (1 - t) toward the nearest edge, t = depth / local radius
        float R = max(c0.g * 0.215 * em, 2.0);
        float t = clamp(sd / R, 0.0, 1.0);
        float tilt = 1.0 - t;
        float nx = -g.x * tilt;
        float nyUp = g.y * tilt;

        // the whole word acts like one gently curved mirror: it leans back at the top and forward at the bottom
        float span = max(U.rows.y - U.rows.x, 0.001);
        float yy = clamp((uv.y - U.rows.x) / span, -0.1, 1.1);
        float macro = U.env.z * (0.40 - yy) * 1.05 + U.env.w;

        float ny = nyUp + macro + pgy * 30.0;
        float nxx = nx - pgx * 30.0 * 0.5;
        float l2 = nxx * nxx + ny * ny;
        float sc = l2 > 0.96 ? sqrt(0.96 / max(l2, 0.000001)) : 1.0;
        nxx *= sc;
        ny *= sc;
        float nz = sqrt(clamp(1.0 - nxx * nxx - ny * ny, 0.02, 1.0));
        float3 n = float3(nxx, ny, nz);
        float3 r = float3(2.0 * nxx * nz, 2.0 * ny * nz, 2.0 * nz * nz - 1.0);

        float shine = U.look.x;
        float3 col = chrome_env(r, U.env.x, U.env.y);
        col = 1.0 - exp(-col * 2.3 * (0.8 + 0.4 * shine));

        // tiny hot highlights where a bevel faces the key light
        float3 L = normalize(float3(-0.35, 0.55, 0.76));
        float3 Hh = normalize(L + float3(0.0, 0.0, 1.0));
        float nd = clamp(dot(n, Hh), 0.0, 1.0);
        float spec = pow(nd, 420.0) * 1.8 + pow(nd, 60.0) * 0.12;
        col += float3(spec * shine);

        // crowded areas (counters, tight joins) sit a little darker
        float halo = c0.a;
        col *= 1.0 - 0.10 * sstep(0.45, 0.9, halo);

        // previous and next words: greyer and flatter
        float dim = U.look.y;
        float grey = dot(col, kLum);
        col = mix(col, float3(grey * 0.82), dim * 0.8);

        if (U.tint.w > 0.001) {
            float peak = max(max(U.tint.x, U.tint.y), max(U.tint.z, 0.001));
            float3 tc = U.tint.xyz / peak;
            float lum = dot(col, kLum);
            col = mix(col, tc * lum * 1.1 + col * 0.1, U.tint.w);
        }

        float cov = sstep(-aa, aa, sd);

        // extrusion: the silhouette stacked downward, getting darker with depth
        float depthT = U.look.z * em;
        float3 ext = float3(0.0);
        float extA = 0.0;
        if (depthT > 0.4) {
            for (int k = 6; k >= 1; k--) {
                float kk = float(k) / 6.0;
                float2 off = float2(0.25, 1.0) * depthT * kk * px;
                float sk = (tex.sample(smp, uv - off, level(0)).r * 2.0 - 1.0) * S;
                float ck = sstep(-aa, aa, sk);
                float3 tone = mix(float3(0.30, 0.31, 0.36), float3(0.03, 0.03, 0.05), kk);
                ext = mix(ext, tone, ck);
                extA = max(extA, ck);
            }
        }

        // faint bloom around bright metal
        float3 glow = float3(0.55, 0.60, 0.80) * (halo * 0.35 * 0.25 * (1.0 - dim * 0.6) * U.look.w * (1.0 - cov));

        float3 rgb = glow;
        float a = 0.0;
        rgb = rgb * (1.0 - extA) + ext * extA * (1.0 - dim * 0.5);
        a = extA;
        rgb = rgb * (1.0 - cov) + col * cov;
        a = a * (1.0 - cov) + cov;
        return float4(rgb, a) * (wgt * U.move.w);
    }

    // MARK: star glints

    vertex ChromeVOut chrome_star_v(uint vid [[vertex_id]], constant StarUniforms &U [[buffer(0)]]) {
        float2 c = float2(float(vid & 1u), float((vid >> 1u) & 1u));
        float2 local = (c - 0.5) * 2.0;
        float cs = cos(U.rect.w);
        float sn = sin(U.rect.w);
        float2 rp = float2(local.x * cs - local.y * sn, local.x * sn + local.y * cs) * U.rect.z;
        float2 p = U.rect.xy + rp;
        ChromeVOut o;
        o.position = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0.0, 1.0);
        o.uv = local;
        return o;
    }

    fragment float4 chrome_star_f(ChromeVOut in [[stage_in]], constant StarUniforms &U [[buffer(0)]]) {
        float s = max(U.view.w, 1.0);
        float dx = in.uv.x * U.rect.z;
        float dy = in.uv.y * U.rect.z;
        float arm = exp(-fabs(dx) / (s * 0.025) - fabs(dy) / (s * 0.55))
                  + exp(-fabs(dy) / (s * 0.025) - fabs(dx) / (s * 0.55));
        float core = exp(-(dx * dx + dy * dy) / ((s * 0.12) * (s * 0.12)));
        float v = min((arm * 0.9 + core * 1.4) * U.view.z, 2.0);
        return float4(U.color.xyz * v, 0.0);
    }
    """
}
