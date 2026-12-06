import Foundation

// The word shader: Needle 1.6's Resources/LyricsShaders/words.metal, copied over byte for byte from the shipped
// file, with two edits and nothing else:
//   * the fullscreen vertex (used by Needle's other passes) is dropped, since Spindle draws with word_v alone;
//   * Needle compiles one variant per style with -DWORD_FX=n, while Spindle compiles one shader and picks the
//     same function at runtime from the effect id (values unchanged: 2 chrome, 6 flythrough, 11 tunnel,
//     12 spiral, 13 globe, 15 zoom, 19 waveform, 20 collage).
// Every helper, every constant and every effect body is Needle's own, including the shape/line branch of word_f.
//
// Layout, 176 bytes, four-float alignment throughout:
//   center, halfSize, viewport, barPad            (float2 x4)
//   ink, barInk, textRect, barText                (float4 x4)
//   misc   = shadow, alpha, bar, corner
//   stroke = angle, glow, shape, stroke
//   uvRect
//   effect = effect, fxTime, pad, pad
//   fx     = four numbers whose meaning is the effect's own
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
        float effect, fxTime, fxPad0, fxPad1;
        float4 fx;
    };
    #define center U.center
    #define halfSize U.halfSize
    #define viewport U.viewport
    #define barPad U.barPad
    #define ink U.ink
    #define barInk U.barInk
    #define textRect U.textRect
    #define barText U.barText
    #define shadow U.shadow
    #define alpha U.alpha
    #define bar U.bar
    #define corner U.corner
    #define angle U.angle
    #define glow U.glow
    #define shape U.shape
    #define stroke U.stroke
    #define uvRect U.uvRect
    #define effect U.effect
    #define fxTime U.fxTime
    #define fxPad0 U.fxPad0
    #define fxPad1 U.fxPad1
    #define fx U.fx
    #define EFFECT effect

    // MARK: words


    struct WordOut { float4 pos [[position]]; float2 uv; };




    vertex WordOut word_v(uint id [[vertex_id]], constant WordU &U [[buffer(0)]]) {
        float2 c = float2(id & 1, (id >> 1) & 1);
        float2 cornerAt = (c * 2 - 1) * halfSize;
        float ca = cos(angle), sa = sin(angle);
        float2 p = center + float2(ca * cornerAt.x - sa * cornerAt.y, sa * cornerAt.x + ca * cornerAt.y);
        WordOut o;
        o.uv = mix(uvRect.xy, uvRect.zw, c);
        o.pos = float4(p.x / viewport.x * 2 - 1, 1 - p.y / viewport.y * 2, 0, 1);
        return o;
    }

    // a soft bump, 1 at 0 (pow's base must not be negative in HLSL, so not exp(-pow(x, 2)))
    float chrome_bump(float x) { return exp(-x * x); }

    // the studio the metal mirrors, by elevation e (1 straight up, 0 the horizon, -1 the floor)
    float3 chrome_room(sampler s, float e, float aa, float3 skyTop, float3 skyLow, float3 floorNear, float3 floorFar) {
        float3 sky = mix(skyLow, skyTop, smoothstep(0.0, 0.75, e));
        // the studio's far wall, a darker band high up: the tops of the curves carry a second line
        sky *= 1 - 0.5 * chrome_bump((e - 0.52) / 0.1);
        float3 below = mix(floorNear, floorFar, smoothstep(0.03, 0.7, -e));
        // a strip of light on the floor
        below += chrome_bump((e + 0.66) / 0.08) * 0.3;
        return mix(below, sky, smoothstep(-aa, aa, e));
    }

    // the height, always from the full-size texture: its mips keep 8 bits (each byte averaged on its own), and their
    // steps fray the horizon again; the height is a blur of ChromeRound (≥ 4 texels), so skipping the mips doesn't
    // shimmer at the at most 2× (3× on the smallest bucket) a word is drawn below its glyph's size
    float chrome_height(texture2d<float> t, sampler s, float2 uv) {
        float2 x = t.sample(s, uv, level(0)).ba;
        return sqrt(saturate(x.x + x.y / 255));
    }

    float4 fx_chrome(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        const float TAU = 6.2831853;
        float tw, th, levels;
        tw = t.get_width(); th = t.get_height(); levels = t.get_num_mip_levels();
        float2 texSize = float2(tw, th);

        // the tube's slope, over a screen pixel (at least two texels); the height is blue + alpha / 255 (16 bits)
        float2 e = max(fwidth(uv), 2.0 / texSize);
        float hR = chrome_height(t, s, uv + float2(e.x, 0)), hL = chrome_height(t, s, uv - float2(e.x, 0));
        float hD = chrome_height(t, s, uv + float2(0, e.y)), hU = chrome_height(t, s, uv - float2(0, e.y));
        float tall = 0.09 * fx.x;
        float2 slope = float2(hR - hL, hD - hU) * tall / (2 * e * texSize);
        // on the flat tops a slope this small is only the height's last steps: none, or the horizon frays
        slope *= smoothstep(0.01, 0.04, length(slope));
        float3 n = normalize(float3(-slope, 1));
        // into the screen's frame: the studio stays put while the word leans
        float ca = cos(angle), sa = sin(angle);
        n.xy = float2(ca * n.x - sa * n.y, sa * n.x + ca * n.y);

        // where this point is on the word, in the screen's frame, in heights of its line
        float2 middle = textRect.xy + textRect.zw * 0.5;
        float2 local = (uv - middle) * halfSize * 2;
        float2 onScreen = float2(ca * local.x - sa * local.y, sa * local.x + ca * local.y);
        float lineH = max(textRect.w * halfSize.y * 2, 1.0);
        float2 q = onScreen / lineH;

        // what the surface mirrors: the view reflected off it, and a little perspective across the word, so a flat
        // face shows the sky above the horizon and the floor below it
        float3 r = float3(2 * n.z * n.x, 2 * n.z * n.y, 2 * n.z * n.z - 1);
        float clock = fx.y;
        float roll = TAU * fract(clock * 5);
        float elevation = -r.y - (q.y + 0.05) * 1.5;
        // liquid: the horizon rolls slowly along the word (by place on the screen, not by the surface's lean: that
        // changes fast across a rim, and a wave of it there frayed the horizon into spikes)
        elevation += 0.05 * sin(q.x * 2.2 + roll) + 0.025 * sin(q.x * 5.1 - roll * 2);

        // the studio's colours: tinted by the word's ink when it has a colour, a cool sky and a neutral floor when not
        float3 inkC = ink.rgb;
        float top = max(inkC.r, max(inkC.g, inkC.b)), bottom = min(inkC.r, min(inkC.g, inkC.b));
        float tinted = smoothstep(0.08, 0.3, top - bottom);
        float3 hue = inkC / max(top, 0.001);
        bool dark = fx.w > 0.5;
        float3 skyTop, skyLow, floorNear, floorFar;
        if (!dark) {
            skyTop = mix(float3(0.13, 0.2, 0.36), hue * 0.36, tinted);
            skyLow = mix(float3(0.97, 0.98, 1.0), mix(float3(1, 1, 1), hue, 0.28), tinted);
            floorNear = mix(float3(0.045, 0.045, 0.055), hue * 0.06, tinted);
            floorFar = mix(float3(0.8, 0.8, 0.83), mix(hue, float3(1, 1, 1), 0.45) * 0.8, tinted);
        } else {
            skyTop = mix(float3(0.05, 0.055, 0.07), hue * 0.1, tinted);
            skyLow = mix(float3(0.62, 0.64, 0.68), mix(float3(0.62, 0.62, 0.62), hue * 0.8, 0.4), tinted);
            floorNear = float3(0.012, 0.012, 0.016);
            floorFar = mix(float3(0.3, 0.3, 0.32), hue * 0.34, tinted);
        }
        float aa = max(fwidth(elevation) * 1.5, 0.012);
        float3 c = chrome_room(s, elevation, aa, skyTop, skyLow, floorNear, floorFar);
        // a bright seam of haze just over the horizon
        c += chrome_bump((elevation - 0.03) / 0.025) * (dark ? 0.3 : 0.45);

        // a thin film's colours on the curves, faint: the Y2K sheen
        float bend = saturate(1 - n.z);
        float3 film = 0.5 + 0.5 * cos(TAU * (bend * 1.6 + q.x * 0.25 + clock * 2) + float3(0, 2.1, 4.2));
        float onCurve = smoothstep(0.05, 0.3, bend) * (1 - smoothstep(0.55, 0.9, bend));
        c = mix(c, c * (0.6 + 0.8 * mix(film, hue, tinted)), 0.22 * onCurve);

        // the key light, going slowly round: a gleam that glides along each tube
        float orbit = TAU * fract(clock * 3);
        float3 light = normalize(float3(cos(orbit) * 0.75, -0.5 + 0.25 * sin(orbit), 0.55));
        float gleam = pow(saturate(dot(r, light)), 40);
        // the studio's flash: a soft band that crosses the screen every 7.5 s, bent by the surface
        float2 pixel = center + onScreen;
        float wide = viewport.x / viewport.y;
        float sweep = mix(-0.8, wide + 0.8, fract(clock * 8));
        float band = (pixel.x + pixel.y * 0.45) / viewport.y + n.x * 0.08 - n.y * 0.04;
        float flash = chrome_bump((band - sweep) / 0.07);
        float lit = fx.z;
        c += (gleam * 1.2 + flash * 0.7) * lit;
        // the rim catches light on a dark backdrop, and darkens to an outline on White
        float rim = pow(bend, 2.5);
        c = dark ? c * (1 - 0.6 * rim) : c + rim * 0.16;
        // a word not being sung is duller metal
        c *= mix(0.68, 1.0, saturate(lit));

        float shadowA = (1 - shapeA) * halo * shadow;
        float shine = (1 - shapeA) * halo * glow;
        float3 rgb = saturate(c) * shapeA + skyLow * shine;
        return float4(rgb, saturate(shapeA + shadowA + shine)) * alpha;
    }
    float4 fx_flythrough(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        if (fx.z > 0.5) {
            float2 q = (uv - 0.5) * 2;
            float r2 = dot(q, q);
            float light = exp(-r2 * 4.0) * saturate(1 - r2);
            float2 px = uv * 2 * halfSize;
            float n = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715)))) - 0.5;
            float lit = saturate(light * alpha + n * (1.5 / 255.0) * smoothstep(0.0, 0.05, light));
            return float4(ink.rgb * lit, lit);
        }
        float amount = fx.x;
        if (amount < 0.01) return o;
        float tw, th;
        tw = t.get_width(); th = t.get_height();
        float2 pixel = (uvRect.zw - uvRect.xy) / max(2 * halfSize, float2(1, 1));
        float radius = max(fx.y, 0.5);
        float texels = radius * max(pixel.x * tw, pixel.y * th);
        float mipLevel = log2(max(texels * 0.55, 1.0));
        float2 a = pixel * radius * float2(0.66, 0.26), b = pixel * radius * float2(-0.26, 0.66);
        float2 x = t.sample(s, uv, level(mipLevel)).rg * 0.2
                 + t.sample(s, uv + a, level(mipLevel)).rg * 0.2 + t.sample(s, uv - a, level(mipLevel)).rg * 0.2
                 + t.sample(s, uv + b, level(mipLevel)).rg * 0.2 + t.sample(s, uv - b, level(mipLevel)).rg * 0.2;
        float c = mix(shapeA, x.r, amount), g = mix(halo, x.g, amount);
        float cover = c + (1 - c) * g * shadow;
        float3 rgb = ink.rgb * c;
        float shine = (1 - c) * g * glow;
        rgb += ink.rgb * shine;
        return float4(rgb, saturate(cover + shine)) * alpha;
    }
    float4 fx_tunnel(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        if (fx.w > 1.5) {
            float2 p = (uv - 0.5) * 2 * halfSize;
            float d = abs(length(p) - fx.x);
            float core = 1 - smoothstep(stroke - 0.8, stroke + 0.8, d);
            float light = exp(-d * d / max(glow * glow, 0.01)) * 0.42;
            float off = abs(atan2(p.y, p.x) - fx.y);
            off = min(off, 6.2831853 - off);
            float under = exp(-pow(max(off - fx.z, 0.0) / 0.85, 2));
            float a = saturate(core + light) * mix(0.3, 1.0, under);
            return float4(ink.rgb * a, a) * alpha;
        }
        if (fx.w > 0.5) {
            float2 g = (uv - 0.5) * 2;
            float r2 = dot(g, g);
            float light = exp(-r2 * 3.2) * saturate(1 - r2);
            float2 px = uv * 2 * halfSize;
            float n = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715)))) - 0.5;
            float lit = saturate(light * alpha + n * (1.5 / 255.0) * smoothstep(0.0, 0.05, light));
            return float4(ink.rgb * lit, lit);
        }
        float2 size = 2 * halfSize / max(uvRect.zw - uvRect.xy, float2(0.0001, 0.0001));
        float2 p = (uv - 0.5) * size;
        float r = max(fx.x, 1.0);
        float tw, th;
        tw = t.get_width(); th = t.get_height();
        float mipLevel = log2(max(tw / max(size.x, 1.0), 1.0));
        float zoom = fx.y, turn = fx.z;
        float2 from = float2(p.x, p.y + r);
        // how far this pixel's word moved over the shutter (pixels): as many taps as keep them some 3.5 px apart (20 at most), each
        // read from a softer mip so the taps run together into a streak instead of showing as copies
        float smear = length(from) * (zoom + abs(turn));
        int taps = (int)clamp(ceil(smear / 3.5), 1.0, 20.0);
        float lvl = max(mipLevel, log2(max(smear / taps * tw / max(size.x, 1.0), 1.0)));
        // the taps weigh less the further back they are: a streak that trails off behind the word, not a box
        float2 x = float2(0, 0);
        float weights = 0;
        for (int i = 0; i < taps; i++) {
            float k = taps > 1 ? (i + 0.5) / taps : 0;
            float wk = 1 - 0.65 * k;
            float a = turn * k;
            float ca = cos(a), sa = sin(a);
            float2 q = float2(ca * from.x - sa * from.y, sa * from.x + ca * from.y) / max(1 - zoom * k, 0.05);
            float2 at = float2(atan2(q.x, q.y) * r, length(q) - r) / size + 0.5;
            // nothing from past the glyph's edge: a soft mip's edge texel holds some of the word, and clamped it
            // would streak out across the box
            float2 inside = step(0, at) * step(at, 1);
            x += t.sample(s, at, level(lvl)).rg * (wk * inside.x * inside.y);
            weights += wk;
        }
        x /= weights;
        float c = x.r, g = x.g;
        float cover = c + (1 - c) * g * shadow;
        float3 rgb = ink.rgb * c;
        float shine = (1 - c) * g * glow;
        rgb += ink.rgb * shine;
        return float4(rgb, saturate(cover + shine)) * alpha;
    }
    // (the names t and s are the word shader's texture and sampler: here the turns are `turn`)
    float2 spiral_at(constant WordU &U, float turn) {
        float th = barInk.z + 6.2831853 * turn;
        return float2((barInk.x + barText.x * turn) * cos(th), (barInk.y + barText.y * turn) * sin(th));
    }

    float4 fx_spiral(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        if (fx.x > 1.5) {
            float2 X = (uv - 0.5) * 2 * halfSize;
            float ax = barInk.x, ay = barInk.y, th0 = barInk.z, gx = barText.x, gy = barText.y, turns = barText.z;
            float best = 1e9, bestT = 0;
            // where round a turn the pixel is, in the inner turn's proportions; each turn's own guess is wrapped next
            // to it, so that by the inner end's angle (where a turn's t runs on into the next's) no two guesses fall
            // on either side of it and both miss the ring the pixel is on
            float f0 = fract((atan2(X.y / ay, X.x / ax) - th0) / 6.2831853);
            for (int n = 0; n <= 4; n++) {
                if (n > turns + 0.5) break;
                float rx = ax + gx * (n + 0.5), ry = ay + gy * (n + 0.5);
                float fn = (atan2(X.y / ry, X.x / rx) - th0) / 6.2831853 - f0;
                float turn = n + f0 + fn - round(fn);
                for (int k = 0; k < 2; k++) {
                    float th = th0 + 6.2831853 * turn;
                    float cs = cos(th), sn = sin(th);
                    float qx = ax + gx * turn, qy = ay + gy * turn;
                    float2 e = float2(qx * cs, qy * sn) - X;
                    float2 d1 = float2(gx * cs - qx * 6.2831853 * sn, gy * sn + qy * 6.2831853 * cs);
                    turn = clamp(turn - dot(e, d1) / max(dot(d1, d1), 1e-3), 0.0, turns);
                }
                float d = length(spiral_at(U, turn) - X);
                if (d < best) { best = d; bestT = turn; }
            }
            float core = 1 - smoothstep(fx.w - 0.8, fx.w + 0.8, best);
            float light = exp(-best * best / max(glow * glow, 0.01)) * 0.42;
            float swell = 0.5 + 0.5 * cos(6.2831853 * (bestT * stroke + fx.z));
            float there = smoothstep(fx.y, fx.y + 0.05, bestT) * (1 - 0.55 * bestT / turns) * smoothstep(turns, turns * 0.6, bestT);
            float a = saturate(core + light) * there * (0.35 + 0.65 * swell * swell) * alpha;
            return float4(ink.rgb * a, a);
        }
        if (fx.x > 0.5) {
            float a = saturate(halo * shadow) * alpha;
            return float4(0, 0, 0, a);
        }
        return o;
    }
    float4 fx_globe(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        float eye = barText.z;
        float3 ray = normalize(float3(uv.x, -uv.y, -1.0));
        float rb = eye * ray.z;
        float disc = rb * rb - (eye * eye - 1.0);
        float3 hit = float3(0, 0, eye) + ray * (-rb - sqrt(max(disc, 0.0)));
        float facing = saturate(-dot(hit, ray));
        if (fx.w > 0.5) {
            // the outline's radius is 1 here: the camera's coordinates times the focal length over the globe's radius
            float rr = length(uv) * sqrt(eye * eye - 1.0);
            float px = max(fx.y, 0.0005);
            float inside = 1.0 - smoothstep(1.0 - px, 1.0 + px, rr);
            float2 toward = normalize(float2(hit.x, hit.y) + float2(0.00001, 0));
            float side = 0.4 + 0.6 * saturate(dot(toward, float2(-0.5, 0.866)) * 0.5 + 0.5);
            float edge = pow(1.0 - facing, fx.z > 0.5 ? 6.0 : 3.5) * inside;
            float outside = max(rr - 1.0, 0.0);
            float spill = exp(-outside * outside / (fx.z > 0.5 ? 0.0004 : 0.0018)) * (1.0 - inside);
            float light = (edge * (fx.z > 0.5 ? 0.3 : 0.36) + spill * (fx.z > 0.5 ? 0.1 : 0.15)) * side;
            // the pixel, counted from the globe's middle (interleaved gradient noise)
            float2 pix = uv * sqrt(eye * eye - 1.0) / px;
            float n = fract(52.9829189 * fract(dot(pix, float2(0.06711056, 0.00583715)))) - 0.5;
            float lit = saturate(light * alpha + n * (1.5 / 255.0) * smoothstep(0.0, 0.02, light));
            float dark = fx.x * inside * (0.75 + 0.25 * facing);
            return float4(ink.rgb * lit, saturate(lit + dark * (1.0 - lit)));
        }
        float3 axis = barInk.xyz, place = fx.xyz;
        float3 meridian = normalize(place - dot(place, axis) * axis);
        float3 east = cross(axis, meridian);
        float lat = asin(clamp(dot(hit, axis), -1.0, 1.0));
        float lon = atan2(dot(hit, east), dot(hit, meridian));
        float2 g = float2(0.5 + lon * barText.x, 0.5 - (lat - stroke) * barText.y);
        float4 c = t.sample(s, g);
        float inBox = step(0.0, g.x) * step(g.x, 1.0) * step(0.0, g.y) * step(g.y, 1.0);
        float body = c.r * inBox, haze = c.g * inBox;
        float seen = smoothstep(0.03, 0.34, facing) * (0.62 + 0.38 * facing) * step(0.0, disc);
        float a = body + (1.0 - body) * haze * shadow;
        float3 rgb = ink.rgb * body;
        float shine = (1.0 - body) * haze * glow;
        rgb += ink.rgb * shine;
        a = saturate(a + shine);
        return float4(rgb, a) * alpha * seen;
    }
    // white noise per pixel of the word's own frame (an integer hash: interleaved gradient noise's diagonal grain
    // showed as hatching in a long smear)
    float zoom_noise(float2 p) {
        uint2 q = (uint2)(int2)floor(p + 65536.0);
        uint h = q.x * 1664525u + q.y * 1013904223u;
        h ^= h >> 16;
        h *= 0x7feb352du;
        h ^= h >> 15;
        h *= 0x846ca68bu;
        h ^= h >> 16;
        return (h & 0xFFFFFFu) / 16777216.0;
    }

    float4 fx_zoom(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        float defocus = barInk.x;
        float2 span = uvRect.zw - uvRect.xy;
        float2 p = ((uv - uvRect.xy) / span * 2 - 1) * halfSize;
        float2 grow = fx.xy;
        float2 was = p + float2(grow.x * p.x - grow.y * p.y, grow.x * p.y + grow.y * p.x) + fx.zw;
        float travel = length(was - p);
        if (travel < 0.75 && defocus < 0.75) return o;
        float tw, th;
        tw = t.get_width(); th = t.get_height();
        float2 perPixel = span / max(2 * halfSize, float2(1, 1));
        float texels = max(perPixel.x * tw, perPixel.y * th);
        // the lens's blur: the samples spread over a disc of the blur's radius (a golden-angle spiral, turned per
        // pixel), each from a mip a little softer than a pixel — a single read of the mip as wide as the blur showed
        // that mip's texels, magnified, as facets along a big letter's curve
        bool lens = defocus >= 0.75;
        // nothing of the word anywhere the smear and the blur reach from here (one read of a mip whose texels span
        // three times that): clear at once. A word blowing out covers the screen for a few frames, most of it the
        // space between its huge letters, and every sample there would read nothing
        float reach = (travel * 1.5 + defocus + 2) * texels;
        float2 around = t.sample(s, uv, level(log2(max(reach * 3, 1.0)))).rg;
        if (max(around.x, around.y) < 0.002) return float4(0, 0, 0, 0);
        float mipLevel = log2(max(texels * max(defocus * 0.3, 1.0), 1.0));
        // a step of a pixel or less between samples is smooth as it is; only longer steps (a word rushing past) are
        // jittered, which turns their ghosts into a fine grain (on a slow word it frayed the edges)
        int n = (int)clamp(ceil(travel), lens ? 12.0 : 1.0, 24.0);
        float noise = zoom_noise(p);
        float jitter = travel / n > 1.25 || lens ? noise : 0.5;
        float2 sum = float2(0, 0);
        float weight = 0;
        for (int k = 0; k < n; k++) {
            float back = (k + jitter) / n;
            // the point of the word that lay here `back` of the shutter ago: p = q + back·((S − 1)q + shift), so
            // q = (p − back·shift) / (1 + back·(S − 1)), a division of complex numbers
            float2 num = p - back * fx.zw;
            float2 den = float2(1 + back * grow.x, back * grow.y);
            float2 q = float2(num.x * den.x + num.y * den.y, num.y * den.x - num.x * den.y) / max(dot(den, den), 1e-6);
            if (lens) {
                float turn = k * 2.39996323 + noise * 6.2831853;
                q += float2(cos(turn), sin(turn)) * defocus * sqrt((k + 0.5) / n);
            }
            float2 at = uvRect.xy + (q / max(halfSize, float2(1e-3, 1e-3)) * 0.5 + 0.5) * span;
            // the trail fades toward the past: a shutter that opens at once and closes slowly (26.11.2026: an even
            // one drew a fast zoom's trail as hard-edged copies of the word, one at each end)
            float w = 1 - 0.85 * back;
            sum += t.sample(s, at, level(mipLevel)).rg * w;
            weight += w;
        }
        sum /= weight;
        float c = sum.x, g = sum.y;
        float cover = c + (1 - c) * g * shadow;
        float3 rgb = ink.rgb * c;
        float shine = (1 - c) * g * glow;
        rgb += ink.rgb * shine;
        return float4(rgb, saturate(cover + shine)) * alpha;
    }
    constant float3 WFORM_K = float3(1.31, 2.63, 6.1);
    constant float3 WFORM_MAIN = float3(1, 1, 0.35);
    constant float3 WFORM_M[3] = { float3(0.72, 1.3, 1.6), float3(1.22, 0.62, 0.9), float3(-0.58, 0.95, 2.1) };
    constant float3 WFORM_D[3] = { float3(0.55, -0.9, 1.7), float3(-0.48, 1.25, -2.1), float3(1.35, 0.4, 0.9) };
    constant float WFORM_A[3] = { 0.55, 0.36, 0.24 };

    float wform_unit(constant WordU &U) { return min(viewport.x, viewport.y * 1.9); }

    float wform_offset(constant WordU &U, float x, float3 m, float3 shift) {
        float sx = (x - viewport.x * 0.5) / wform_unit(U);
        float env = 0.22 + 0.78 * exp(-7.0 * sx * sx);
        float3 a = 6.2831853 * sx * WFORM_K + barInk.xyz + shift;
        return env * dot(m * fx.xyz, sin(a));
    }

    float4 fx_waveform(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        if (fx.w < -0.5) {
            float2 p = uv;
            float sx = (p.x - viewport.x * 0.5) / wform_unit(U);
            float ends = smoothstep(0.0, viewport.x * 0.09, p.x) * smoothstep(viewport.x, viewport.x * 0.91, p.x);
            float middle = 0.55 + 0.45 * exp(-5.0 * sx * sx);
            float thick = corner * 20.0, reach = max(glow, 0.5);
            bool bright = fx.w > -1.5;
            float lit = 0, dark = 0;
            for (int i = 0; i < 3; i++) {
                float3 m = bright ? WFORM_MAIN : WFORM_M[i];
                float3 shift = bright ? float3(0, 0, 0) : WFORM_D[i];
                float strength = bright ? 1.0 : WFORM_A[i];
                float y = barText.x + wform_offset(U, p.x, m, shift);
                float slope = (wform_offset(U, p.x + 1, m, shift) - wform_offset(U, p.x - 1, m, shift)) * 0.5;
                float d = abs(p.y - y) / sqrt(1 + slope * slope);
                float core = 1 - smoothstep(thick - 0.7, thick + 0.7, d);
                float r2 = d * d / (reach * reach);
                float light = exp(-r2) * 0.32 + exp(-r2 / 9.0) * 0.07;
                lit += saturate(core * 0.95 + light * (barText.y > 0.5 ? 1.0 : 0.25)) * strength;
                dark = max(dark, exp(-r2 / 16.0) * strength);
                if (bright) break;
            }
            float2 px = p;
            float n = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715)))) - 0.5;
            float k = saturate(lit * ends * middle * alpha);
            k = saturate(k + n * (1.5 / 255.0) * smoothstep(0.0, 0.03, k));
            float a = k + (1 - k) * dark * shadow * 0.55 * ends * alpha;
            return float4(ink.rgb * k, a);
        }
        // a word on the wave: its letters bent along the line
        float2 span = uvRect.zw - uvRect.xy;
        float2 q = (uv - uvRect.xy) / span;
        float2 local = (q - 0.5) * halfSize * 2;
        float c = cos(angle);
        float bx = barText.y;
        float along = local.x * c;
        float off = wform_offset(U, bx + along, WFORM_MAIN, float3(0, 0, 0)) - wform_offset(U, bx, WFORM_MAIN, float3(0, 0, 0)) - tan(angle) * along;
        float bend = off * c * fx.w;
        float2 at = uv - float2(0, bend) * span / max(halfSize * 2, float2(1, 1));
        float2 g = t.sample(s, at).rg;
        float body = g.r, soft = g.g;
        float3 rgb = ink.rgb * body;
        float cover = body + (1 - body) * soft * shadow;
        float shine = (1 - body) * soft * glow;
        rgb += ink.rgb * shine;
        return float4(rgb, saturate(cover + shine)) * alpha;
    }
    float collage_hash(float n) { return fract(sin(n) * 43758.5453); }
    // how far p is outside the edge from a to b (the corners run clockwise on the screen)
    float collage_edge(float2 p, float2 a, float2 b) {
        float2 e = normalize(b - a);
        return (p.x - a.x) * e.y - (p.y - a.y) * e.x;
    }
    // the paper's edge: a box whose corners the scissors each missed by a hair, so no side runs quite parallel
    float collage_paper(float2 p, float2 h, float seed) {
        float j = min(h.y * 0.07, h.x * 0.05);
        float k = seed * 61.7;
        float2 c0 = float2(-h.x, -h.y) + (float2(collage_hash(k + 1.3), collage_hash(k + 2.9)) - 0.5) * 2 * j;
        float2 c1 = float2(h.x, -h.y) + (float2(collage_hash(k + 4.1), collage_hash(k + 0.7)) - 0.5) * 2 * j;
        float2 c2 = float2(h.x, h.y) + (float2(collage_hash(k + 3.3), collage_hash(k + 5.6)) - 0.5) * 2 * j;
        float2 c3 = float2(-h.x, h.y) + (float2(collage_hash(k + 6.2), collage_hash(k + 1.8)) - 0.5) * 2 * j;
        return max(max(collage_edge(p, c0, c1), collage_edge(p, c1, c2)), max(collage_edge(p, c2, c3), collage_edge(p, c3, c0)));
    }
    float4 fx_collage(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
        float2 span = uvRect.zw - uvRect.xy;
        float2 p = ((uv - uvRect.xy) / span - 0.5) * 2 * halfSize;
        // the shadow's offset is the light's, on the screen: turned into the piece's own frame
        float ca = cos(angle), sa = sin(angle);
        float2 off = float2(ca * fx.z + sa * fx.w, -sa * fx.z + ca * fx.w);
        float blur = max(glow, 0.75);
        float2 inG = step(float2(0, 0), uv) * step(uv, float2(1, 1));
        float text = shapeA * inG.x * inG.y;
        float2 su = uv - off / (2 * halfSize) * span;
        float2 inS = step(float2(0, 0), su) * step(su, float2(1, 1));
        float cast = t.sample(s, su, bias(max(stroke, 0.0))).g * inS.x * inS.y;
        if (bar > 0.5) {
            float d = collage_paper(p, fx.xy, stroke);
            float paper = saturate(0.5 - d);
            float ds = collage_paper(p - off, fx.xy, stroke);
            float sh = (1 - smoothstep(-blur, blur, ds)) * shadow;
            float3 rgb = mix(barInk.rgb, ink.rgb, text);
            return float4(rgb * paper, paper + (1 - paper) * sh) * alpha;
        }
        float a = text + (1 - text) * saturate(cast * shadow + halo * inG.x * inG.y * barText.x);
        return float4(ink.rgb * text, a) * alpha;
    }
    float4 word_fx(constant WordU &U, texture2d<float> t, sampler s, float4 o, float2 uv, float shapeA, float halo) {
    float e = EFFECT;
        if (e > 1.5 && e < 2.5) return fx_chrome(U, t, s, o, uv, shapeA, halo);
        if (e > 5.5 && e < 6.5) return fx_flythrough(U, t, s, o, uv, shapeA, halo);
        if (e > 10.5 && e < 11.5) return fx_tunnel(U, t, s, o, uv, shapeA, halo);
        if (e > 11.5 && e < 12.5) return fx_spiral(U, t, s, o, uv, shapeA, halo);
        if (e > 12.5 && e < 13.5) return fx_globe(U, t, s, o, uv, shapeA, halo);
        if (e > 14.5 && e < 15.5) return fx_zoom(U, t, s, o, uv, shapeA, halo);
        if (e > 18.5 && e < 19.5) return fx_waveform(U, t, s, o, uv, shapeA, halo);
        if (e > 19.5 && e < 20.5) return fx_collage(U, t, s, o, uv, shapeA, halo);
        return o;
    }


    fragment float4 word_f(WordOut i [[stage_in]], constant WordU &U [[buffer(0)]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) {
        if (shape > 0.5) {
            // lines and rings are worked out exactly for every pixel, so they stay smooth at any angle
            float along = 1;
            float d;
            if (shape < 1.5) {
                d = abs(i.uv.y - 0.5) * 2 * halfSize.y;
                if (barPad.x > 0.5) { along = pow(abs(1 - abs(i.uv.x - 0.5) * 2), 1.6); }
            } else {
                d = abs(length((i.uv - 0.5) * 2 * halfSize) - textRect.x);
            }
            float core = 1 - smoothstep(stroke - 0.8, stroke + 0.8, d);
            float light = exp(-d * d / max(glow * glow, 0.01)) * 0.42;
            float a = saturate(core + light) * along;
            return float4(ink.rgb * a, a) * alpha;
        }
        float4 x = t.sample(s, i.uv);
        float shapeA = x.r, halo = x.g;

        // the label behind the next word: a rounded bar around the text, the text cut out of it dark
        float2 middle = textRect.xy + textRect.zw * 0.5;
        float2 p = (i.uv - middle) * halfSize * 2;
        float2 box = textRect.zw * halfSize + barPad;
        float2 d = abs(p) - box + corner;
        float edgeDistance = length(max(d, float2(0, 0))) + min(max(d.x, d.y), 0.0) - corner;
        float barA = (1 - smoothstep(-1.0, 1.0, edgeDistance)) * bar;

        float3 text = mix(ink.rgb, barText.rgb, bar);
        float3 rgb = text * shapeA + barInk.rgb * barA * (1 - shapeA);
        float a = shapeA + barA * (1 - shapeA);
        a += (1 - a) * halo * shadow * (1 - bar);
        // a shining word or star: its own colour, spilling out around it
        float shine = (1 - shapeA) * halo * glow;
        rgb += ink.rgb * shine;
        a = saturate(a + shine);
        float4 o = float4(rgb, a) * alpha;
        // a style's own touch (LyricsFx, 26.11.2026)
        if (effect > 0.5) o = word_fx(U, t, s, o, i.uv, shapeA, halo);
        return o;
    }


    """
}
