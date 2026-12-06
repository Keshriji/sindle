import Foundation

/// Spindle's independently authored Metal shader for animated lyric treatments.
enum WordShader {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct WordU {
        float2 center, halfSize, viewport, barPad;
        float4 ink, barInk, textRect, barText;
        float shadow, alpha, bar, corner;
        float angle, glow, shape, stroke;
        float4 uvRect;
        float4 effect;
        float4 fx;
    };

    struct WordOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex WordOut word_v(uint id [[vertex_id]], constant WordU &u [[buffer(0)]]) {
        float2 tex = float2(float(id & 1u), float((id >> 1u) & 1u));
        float2 q = tex * 2.0 - 1.0;
        float c = cos(u.angle), s = sin(u.angle);
        float2 p = float2(c * q.x - s * q.y, s * q.x + c * q.y) * u.halfSize + u.center;
        WordOut out;
        out.position = float4(2.0 * p.x / max(u.viewport.x, 1.0) - 1.0,
                              1.0 - 2.0 * p.y / max(u.viewport.y, 1.0), 0, 1);
        out.uv = mix(u.uvRect.xy, u.uvRect.zw, tex[id]);
        return out;
    }

    float roundedBox(float2 p, float2 halfExtent, float radius) {
        float2 d = abs(p) - halfExtent + radius;
        return length(max(d, float2(0))) + min(max(d.x, d.y), 0.0) - radius;
    }

    float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float4 glyphColor(float2 uv, float4 ink, float alpha, texture2d<float> tex, sampler smp,
                      float shadow, float glow) {
        float2 mask = tex.sample(smp, uv).rg;
        float body = saturate(mask.r);
        float haze = saturate(mask.g);
        float a = body + (1.0 - body) * haze * shadow;
        float shine = (1.0 - body) * haze * glow;
        return float4(ink.rgb * (body + shine), saturate(a + shine)) * alpha;
    }

    float4 globeSurface(float2 uv, constant WordU &u,
                        texture2d<float> tex, sampler smp) {
        // Map each word across a shallow longitude and shade it as part of a shared sphere.
        float longitude = asin(clamp((uv.x - 0.5) * 1.82, -0.98, 0.98)) + u.fx.x * 0.16;
        float latitude = (0.5 - uv.y) * 0.85;
        float3 normal = normalize(float3(sin(longitude) * cos(latitude),
                                         -sin(latitude), cos(longitude) * cos(latitude)));
        float3 lightDir = normalize(float3(-0.48, -0.36, 0.80));
        float diffuse = 0.64 + 0.36 * max(dot(normal, lightDir), 0.0);
        float rim = pow(1.0 - max(normal.z, 0.0), 2.3);
        float2 bentUV = uv;
        bentUV.x = 0.5 + longitude / 3.14159265;
        bentUV.y += (1.0 - cos(longitude)) * 0.035;
        float4 text = glyphColor(bentUV, u.ink, u.alpha, tex, smp, u.shadow, u.glow);
        float sheen = pow(max(dot(normal, lightDir), 0.0), 18.0) * 0.20;
        float3 rgb = text.rgb * diffuse + u.ink.rgb * (rim * 0.16 + sheen * text.a);
        return float4(rgb, text.a);
    }

    fragment float4 word_f(WordOut in [[stage_in]], constant WordU &u [[buffer(0)]],
                           texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {
        float2 uv = in.uv;
        float2 local = (uv - 0.5) * 2.0;
        float4 base = tex.sample(smp, uv);
        float body = saturate(base.r);
        float haze = saturate(base.g);
        float4 out = glyphColor(uv, u.ink, u.alpha, tex, smp, u.shadow, u.glow);
        int effect = int(round(u.effect.x));

        if (u.shape > 0.5) {
            float dist;
            if (u.shape < 1.5) {
                dist = abs(local.y) * u.halfSize.y;
            } else {
                dist = abs(length(local * u.halfSize) - u.textRect.x);
            }
            float core = 1.0 - smoothstep(u.stroke - 0.8, u.stroke + 0.8, dist);
            float bloom = exp(-dist * dist / max(u.glow * u.glow, 0.01)) * 0.35;
            return float4(u.ink.rgb * (core + bloom), saturate(core + bloom)) * u.alpha;
        }

        if (effect == 0) { // Chrome: reflective bands following the glyph's relief
            float2 texel = 1.0 / float2(tex.get_width(), tex.get_height());
            float l = tex.sample(smp, uv - float2(texel.x, 0)).b;
            float r = tex.sample(smp, uv + float2(texel.x, 0)).b;
            float t = tex.sample(smp, uv - float2(0, texel.y)).b;
            float b = tex.sample(smp, uv + float2(0, texel.y)).b;
            float3 n = normalize(float3((l-r) * 3.0, (t-b) * 3.0, 1.0));
            float band = 0.5 + 0.5 * cos((uv.y + n.y * 0.16 + u.fx.y) * 26.0);
            float sweep = pow(max(dot(n, normalize(float3(sin(u.fx.y * 2.0), 0.3, 1))), 0.0), 10.0);
            float3 metal = mix(float3(0.12, 0.16, 0.22), float3(0.94, 0.98, 1.0), smoothstep(0.20, 0.82, band));
            metal += sweep * float3(0.8, 0.9, 1.0);
            float a = body + (1.0 - body) * haze * u.shadow;
            return float4(metal * body + u.ink.rgb * haze * u.glow, a) * u.alpha;
        }
        if (effect == 1) { // Flythrough: defocused glyph with a small directional shutter
            float radius = max(0.001, u.fx.y / max(float(tex.get_width()), float(tex.get_height())));
            float2 drift = float2(radius * 0.65, radius * 0.22);
            float2 accum = float2(0);
            for (int i = -2; i <= 2; ++i) {
                float weight = (i == 0) ? 0.28 : 0.18;
                accum += tex.sample(smp, uv + drift * float(i), level(max(0.0, log2(1.0 + u.fx.y * 0.08)))).rg * weight;
            }
            float c = mix(body, accum.x, saturate(u.fx.x));
            float h = mix(haze, accum.y, saturate(u.fx.x));
            return float4(u.ink.rgb * (c + (1.0-c)*h*u.glow),
                          saturate(c + (1.0-c)*h*u.shadow)) * u.alpha;
        }
        if (effect == 2) { // Tunnel: curve the glyph around a turning cylinder
            float angle = (uv.x - 0.5) * 2.8 + u.fx.z;
            float radius = max(0.3, u.fx.x / max(u.halfSize.x, 1.0));
            float2 curved = float2(0.5 + sin(angle) * 0.28,
                                   0.5 + local.y * (0.66 + 0.34 * cos(angle)) * mix(0.72, 1.0, saturate(radius)));
            float2 sample = tex.sample(smp, curved).rg;
            float light = 0.66 + 0.34 * cos(angle);
            return float4(u.ink.rgb * sample.x * light,
                          saturate(sample.x + sample.y * u.shadow)) * u.alpha;
        }
        if (effect == 3) { // Spiral: a luminous winding thread
            float2 p = (uv - 0.5) * 2.0 * u.halfSize;
            float angle = atan2(p.y, p.x);
            float turns = 2.8;
            float target = 18.0 + 7.0 * (angle + 3.14159265) / 6.2831853;
            float d = abs(length(p) - target);
            float line = 1.0 - smoothstep(u.fx.w - 1.2, u.fx.w + 1.2, d);
            float pulse = 0.65 + 0.35 * sin(angle * turns + u.fx.z);
            float a = saturate((line + exp(-d*d / 30.0) * 0.35) * pulse * u.alpha);
            return float4(u.ink.rgb * a, a);
        }
        if (effect == 4) { // Globe: projected curved surface with soft atmospheric rim
            return globeSurface(uv, u, tex, smp);
        }
        if (effect == 5) { // Zoom: sample the glyph through a moving magnification
            float grow = max(0.25, 1.0 + u.fx.x * 0.18 * sin(u.effect.y * 2.0));
            float2 at = (uv - 0.5) / grow + 0.5 + u.fx.zw * 0.04;
            return glyphColor(at, u.ink, u.alpha, tex, smp, u.shadow, u.glow);
        }
        if (effect == 6) { // Waveform: vertically displace the glyph along a traveling wave
            float phase = uv.x * 18.0 + u.effect.y * 3.0;
            float bend = sin(phase) * 0.055 + sin(phase * 0.43) * 0.025;
            float2 sample = tex.sample(smp, uv + float2(0, bend)).rg;
            return float4(u.ink.rgb * (sample.x + (1.0-sample.x)*sample.y*u.glow),
                          saturate(sample.x + sample.y*u.shadow)) * u.alpha;
        }
        if (effect == 7) { // Collage: rough cut-paper silhouette beneath the word
            float jitter = (hash21(floor(uv * 36.0)) - 0.5) * 0.055;
            float edge = max(abs(local.x), abs(local.y)) + jitter;
            float paper = 1.0 - smoothstep(0.91, 0.99, edge);
            float a = max(body, paper * 0.88) + haze * u.shadow * 0.3;
            float3 color = mix(u.barInk.rgb, u.ink.rgb, body);
            return float4(color * paper, saturate(a)) * u.alpha;
        }
        return out;
    }
    """
}
