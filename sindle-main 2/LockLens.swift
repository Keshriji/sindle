import SwiftUI
import AppKit
import MetalKit

// Lens: lock-screen lyric style 6. A port of the approved preview page (lens-preview.html); the numbers are the same.
//
//  Words    three at a time in a portrait column: the one before small above, the one being sung huge in the middle,
//           the next small below. At each change the words slide one place and smear into a vertical glass streak
//           with a warm fringe. The last word of a line cracks and breaks into shards instead of sliding away.
//  Backdrop the cover dimmed behind a big soft round "lens" of fogged cover that drifts and breathes.
//
// The timings in the reference clip were measured at 30 fps: a change lasts about 0.16 s and is centred just before
// the word's start time. It shares no code with Mist (only its font, icons and playhead helpers).

// MARK: - the numbers

enum LensSpec {
    static let colRatio: CGFloat = 0.5625       // the portrait column is this wide relative to the screen height
    static let bigCap: CGFloat = 0.36           // biggest a word gets, as a share of the column width
    static let fit: CGFloat = 0.9               // long words shrink to fit this share of the column width
    static let smallSize: CGFloat = 0.092       // the small words' font size, share of the column width
    static let samples: Int = 8                 // shutter samples of the streak
    static let slices: Int = 12                 // vertical slices: the middle of a word stretches most, so the streak is barrel-shaped
    static let durMax: Double = 0.13            // length of one change (about 0.1 s in the reference)
    static let durMin: Double = 0.05
    static let leadShare: Double = 0.46         // how much of the change happens before the start time
    static let refWidth: CGFloat = 540          // the width the preview page was drawn at
}

struct LensWord {
    let id: Int
    let text: String
    let start: Double
    let lineEnd: Bool
}

enum LensWords {
    /// One entry per word. A line's words share its time, weighted by length, like the other word styles.
    static func build(_ lines: [LyricLine]) -> [LensWord] {
        var out: [LensWord] = []
        for (i, line) in lines.enumerated() {
            let words: [String] = line.s.split(separator: " ").map(String.init)
            if words.isEmpty { continue }
            let start: Double = line.t
            let end: Double = i + 1 < lines.count ? lines[i + 1].t : start + 4
            let span: Double = max(0.6, (end - start) * 0.92)
            let weights: [Double] = words.map { Double(max($0.count, 2)) }
            let total: Double = weights.reduce(0, +)
            var acc: Double = 0
            for (g, w) in words.enumerated() {
                out.append(LensWord(id: out.count, text: w, start: start + span * acc / total, lineEnd: g == words.count - 1))
                acc += weights[g]
            }
        }
        return out
    }
}

enum LensIcon {
    private static let own: [String: String] = [
        "call": "phone.fill", "calls": "phone.fill", "gold": "sparkles", "golden": "sparkles",
        "shine": "sparkles", "sparkle": "sparkles", "sparkles": "sparkles"
    ]

    static func symbol(for word: String) -> String? {
        let key: String = word.lowercased().filter { $0.isLetter }
        return own[key] ?? MistIcon.symbol(for: word)
    }
}

// MARK: - per-word measurements

struct LensShard {
    let tri: [CGPoint]      // corners, relative to the word's centre
    let g: CGPoint          // the piece's own centre, relative to the word's centre
    let vx: CGFloat
    let vy: CGFloat
    let rot: Double
}

struct LensMetric {
    let fs: CGFloat
    let w: CGFloat
    let h: CGFloat
    let icon: String?
    let shards: [LensShard]
    let gravity: CGFloat
}

// MARK: - the words

final class LensStageModel {
    private(set) var words: [LensWord] = []
    private var lead: [Double] = []
    private var dur: [Double] = []
    let head = MistPlayhead()
    private var cache: [Int: LensMetric] = [:]
    private var cacheKey: String = ""

    func configure(lines: [LyricLine]) {
        words = LensWords.build(lines)
        lead = []
        dur = []
        for i in 0..<words.count {
            let gap: Double = i > 0 ? words[i].start - words[i - 1].start : 1
            let d: Double = min(LensSpec.durMax, max(LensSpec.durMin, gap * 0.55))
            dur.append(d)
            lead.append(d * LensSpec.leadShare)
        }
        cache.removeAll()
    }

    // MARK: measuring

    private func metric(_ i: Int, _ wv: CGFloat, _ weight: Double) -> LensMetric {
        let key: String = "\(Int(wv))|\(weight)"
        if key != cacheKey {
            cache.removeAll()
            cacheKey = key
        }
        if let m = cache[i] { return m }
        let text: String = words[i].text
        let icon: String? = LensIcon.symbol(for: text)
        let extra: CGFloat = icon != nil ? 62 : 0
        let em: CGFloat = (MistFont.width(text, size: 100, weight: weight) + extra) / 100
        let fs: CGFloat = min(LensSpec.bigCap * wv, LensSpec.fit * wv / max(em, 0.5))
        let w: CGFloat = em * fs + fs * 0.6
        let h: CGFloat = fs * 1.5
        let k: CGFloat = wv / LensSpec.refWidth

        // Shards: a jittered 6 x 3 grid, two triangles per cell.
        var grid: [[CGPoint]] = []
        for j in 0...3 {
            var row: [CGPoint] = []
            for c in 0...6 {
                let edge: Bool = c == 0 || c == 6 || j == 0 || j == 3
                let jx: CGFloat = edge ? 0 : CGFloat(MistLayout.unit(i, c * 9 + j) - 0.5) * w / 6 * 1.1
                let jy: CGFloat = edge ? 0 : CGFloat(MistLayout.unit(i, c * 7 + j + 50) - 0.5) * h / 3 * 1.1
                row.append(CGPoint(x: CGFloat(c) / 6 * w + jx - w / 2, y: CGFloat(j) / 3 * h + jy - h / 2))
            }
            grid.append(row)
        }
        var shards: [LensShard] = []
        for j in 0..<3 {
            for c in 0..<6 {
                let a: CGPoint = grid[j][c]
                let b: CGPoint = grid[j][c + 1]
                let d: CGPoint = grid[j + 1][c]
                let e: CGPoint = grid[j + 1][c + 1]
                let tris: [[CGPoint]] = MistLayout.unit(i, c + j * 6) > 0.5 ? [[a, b, e], [a, e, d]] : [[a, b, d], [b, e, d]]
                for tri in tris {
                    let gx: CGFloat = (tri[0].x + tri[1].x + tri[2].x) / 3
                    let gy: CGFloat = (tri[0].y + tri[1].y + tri[2].y) / 3
                    let r: CGFloat = CGFloat(MistLayout.unit(i, Int(abs(gx + gy))))
                    let spin: Double = (MistLayout.unit(i, Int(abs(gx))) - 0.5) * 3.2
                    shards.append(LensShard(tri: tri, g: CGPoint(x: gx, y: gy),
                                            vx: gx * 1.7 + (r - 0.5) * 70 * k,
                                            vy: gy * 1.4 - 40 * k + (r - 0.5) * 70 * k,
                                            rot: spin))
                }
            }
        }
        let m = LensMetric(fs: fs, w: w, h: h, icon: icon, shards: shards, gravity: 420 * k)
        cache[i] = m
        return m
    }

    private func makeText(_ k: Int, _ m: LensMetric, _ weight: Double) -> Text {
        let font: Font = Font(MistFont.ns(m.fs, weight: weight) as CTFont)
        var t: Text = Text(words[k].text).font(font).tracking(MistSpec.tracking * m.fs)
        if let icon = m.icon {
            t = t + Text("  ").font(font) + Text(Image(systemName: icon)).font(.system(size: m.fs * 0.42, weight: .bold))
        }
        return t
    }

    /// Height of a word's slot (share of the screen height) for a place `d` words from the front:
    /// -1 is the one before, 0 the one being sung, 1 the next.
    private func yFrac(_ d: Double) -> CGFloat {
        var v: Double
        if d <= -1 {
            v = 0.31 + (d + 1) * 0.09
        } else if d <= 0 {
            v = 0.31 + (d + 1) * 0.225
        } else if d <= 1 {
            v = 0.535 + d * 0.165
        } else {
            v = 0.70 + (d - 1) * 0.09
        }
        return CGFloat(v)
    }

    // MARK: drawing

    func draw(_ ctx: inout GraphicsContext, size: CGSize, pos: Double, weight: Double, shake: Double, colourFor: (Int) -> Color) {
        let n: Int = words.count
        if n == 0 { return }
        let wv: CGFloat = min(size.width, size.height * LensSpec.colRatio)
        let kk: CGFloat = wv / LensSpec.refWidth
        let X: CGFloat = size.width / 2
        let H: CGFloat = size.height

        // The word being changed to: the last one whose change has begun.
        var lo: Int = 0
        var hi: Int = n - 1
        var c: Int = 0
        let probe: Double = pos + 0.1
        while lo <= hi {
            let mid: Int = (lo + hi) / 2
            if words[mid].start <= probe {
                c = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        while c > 0 && words[c].start - lead[c] > pos { c -= 1 }
        let u: Double = (pos - (words[c].start - lead[c])) / dur[c]
        let uu: Double = min(max(u, 0), 1)
        let bk: CGFloat = (u > 0 && u < 1) ? CGFloat(sin(Double.pi * u)) : 0
        let front: Double = Double(c - 1) + mistSmooth(uu)

        let first: Int = max(0, c - 4)
        let last: Int = min(n - 1, c + 3)
        for k in stride(from: last, through: first, by: -1) {
            let d: Double = Double(k) - front
            let m: LensMetric = metric(k, wv, weight)
            let tone: Color = colourFor(words[k].id)
            let text: Text = makeText(k, m, weight)

            // The last word of a line cracks, then breaks apart where it stood.
            if words[k].lineEnd && k + 1 < n {
                let s: Double = pos - words[k + 1].start
                if s > -0.14 && s < 0.6 {
                    let res: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(tone))
                    let warm: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(Color(red: 1, green: 0.55, blue: 0.37)))
                    shatter(&ctx, k: k, s: s, X: X, y: yFrac(0) * H, m: m, res: res, warm: warm, kk: kk)
                }
                if k + 1 <= c && d < 0.02 { continue }
            }

            let big: Double = min(1, max(0, 1 - abs(d)))
            var a: Double = d < -1 ? 2 + d : (d > 1 ? 2 - d : 1)
            a = max(0, min(1, a)) * (0.9 + 0.1 * big)
            if a <= 0.01 { continue }

            let y: CGFloat = yFrac(d) * H
            let small: CGFloat = LensSpec.smallSize * wv / m.fs
            let res: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(tone))
            let b: CGFloat = abs(d) < 1.01 ? bk : 0

            // Text shake: each new word lands about 8 px low and wobbles for a few frames (measured from the reference).
            // Held words are perfectly still.
            let since: Double = pos - words[c].start
            let damp: Double = since > -0.05 ? exp(-max(since, 0) / 0.09) : 0
            let e: Double = shake * damp * (0.35 + 0.65 * big)
            let ph: Double = 2 * Double.pi * 14 * since
            let sx: CGFloat = CGFloat(e * 0.035 * sin(ph + 0.5)) * m.fs
            let sy: CGFloat = CGFloat(e * 0.06 * (0.9 * cos(ph) + 0.35)) * m.fs
            let rot: Double = e * 0.07 * sin(ph + 1.2)
            let sc: CGFloat = (small + (1 - small) * CGFloat(big)) * CGFloat(1 + 0.06 * e * cos(ph * 0.5))

            if b < 0.03 {
                var l: GraphicsContext = ctx
                l.opacity = a
                l.addFilter(.shadow(color: Color.black.opacity(0.35), radius: m.fs * 0.06 * sc, x: 0, y: m.fs * 0.02 * sc))
                l.translateBy(x: X + sx, y: y + sy)
                l.rotate(by: .radians(rot))
                l.scaleBy(x: sc, y: sc)
                l.draw(res, at: .zero, anchor: .center)
                continue
            }

            // Changing: the word smears into a barrel-shaped glass streak (the middle stretches most) ...
            let samples: Int = LensSpec.samples
            for i in 0..<samples {
                let j: CGFloat = CGFloat(i) / CGFloat(samples - 1) * 2 - 1
                slab(&ctx, res, m: m, X: X + sx, y: y + sy, sc: sc, rot: rot, j: j, b: b,
                     opacity: a * 2.1 / Double(samples) * (1 - 0.3 * Double(abs(j))), plus: false)
            }
            // ... with a warm fringe along the stretch.
            let warm: GraphicsContext.ResolvedText = ctx.resolve(text.foregroundColor(Color(red: 1, green: 0.55, blue: 0.37)))
            for j in [CGFloat(-1), CGFloat(-0.55), CGFloat(0.55), CGFloat(1)] {
                slab(&ctx, warm, m: m, X: X + sx, y: y + sy, sc: sc, rot: rot, j: j, b: b, opacity: a * Double(b) * 0.4, plus: true)
            }
        }
    }

    /// One copy of a word for the streak, cut into vertical slices that each stretch by their own amount.
    private func slab(_ ctx: inout GraphicsContext, _ res: GraphicsContext.ResolvedText, m: LensMetric, X: CGFloat, y: CGFloat,
                      sc: CGFloat, rot: Double, j: CGFloat, b: CGFloat, opacity: Double, plus: Bool) {
        let slices: Int = LensSpec.slices
        let sw: CGFloat = m.w / CGFloat(slices)
        for i in 0..<slices {
            let u: CGFloat = (CGFloat(i) + 0.5) / CGFloat(slices) * 2 - 1
            let bulge: CGFloat = 1 - u * u * 0.72
            var l: GraphicsContext = ctx
            l.opacity = opacity
            if plus { l.blendMode = .plusLighter }
            l.translateBy(x: X, y: y + j * b * m.h * sc * 0.16 * bulge)
            l.rotate(by: .radians(rot))
            l.scaleBy(x: sc * (1 + abs(j) * b * 0.07), y: sc * (1 + j * b * 1.5 * bulge))
            l.clip(to: Path(CGRect(x: -m.w / 2 + CGFloat(i) * sw, y: -m.h, width: sw + 0.5, height: m.h * 2)))
            l.draw(res, at: .zero, anchor: .center)
        }
    }

    private func shatter(_ ctx: inout GraphicsContext, k: Int, s: Double, X: CGFloat, y: CGFloat, m: LensMetric,
                         res: GraphicsContext.ResolvedText, warm: GraphicsContext.ResolvedText, kk: CGFloat) {
        if s < 0 {
            // Hairline cracks in the last moments before it breaks.
            let count: Int = max(0, min(6, Int(ceil((s + 0.14) / 0.14 * 6))))
            var p = Path()
            for q in 0..<count {
                var px: CGFloat = (CGFloat(MistLayout.unit(k, q)) - 0.5) * m.w * 0.9
                var py: CGFloat = -m.h * 0.3
                p.move(to: CGPoint(x: X + px, y: y + py))
                for z in 1..<5 {
                    px += (CGFloat(MistLayout.unit(k, q * 9 + z)) - 0.5) * m.w * 0.2
                    py += m.h * 0.15
                    p.addLine(to: CGPoint(x: X + px, y: y + py))
                }
            }
            ctx.stroke(p, with: .color(Color(red: 0.06, green: 0.05, blue: 0.04).opacity(0.7)), lineWidth: max(1, 1.6 * kk))
            return
        }
        let f: Double = 1 - mistSstep(0.26, 0.55, s)
        if f <= 0 { return }
        let sc: CGFloat = CGFloat(s)
        for sh in m.shards {
            var l: GraphicsContext = ctx
            l.opacity = f
            let zoom: CGFloat = 1 + 0.18 * sc
            l.translateBy(x: X + (sh.g.x + sh.vx * sc) * zoom, y: y + (sh.g.y + sh.vy * sc + m.gravity * sc * sc) * zoom)
            l.rotate(by: .radians(sh.rot * s))
            var p = Path()
            p.move(to: CGPoint(x: sh.tri[0].x - sh.g.x, y: sh.tri[0].y - sh.g.y))
            p.addLine(to: CGPoint(x: sh.tri[1].x - sh.g.x, y: sh.tri[1].y - sh.g.y))
            p.addLine(to: CGPoint(x: sh.tri[2].x - sh.g.x, y: sh.tri[2].y - sh.g.y))
            p.closeSubpath()
            l.clip(to: p)
            let at = CGPoint(x: -sh.g.x, y: -sh.g.y)
            l.draw(res, at: at, anchor: .center)
            l.blendMode = .plusLighter
            l.opacity = f * 0.4 * max(0, 1 - s / 0.5)
            l.draw(warm, at: at, anchor: .center)
        }
    }
}

struct LensStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    @ObservedObject private var settings = SettingsStore.shared
    @State private var model = LensStageModel()

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let pos: Double = model.head.filtered(lockLivePos(track, tl.date))
            let weight: Double = settings.lensWeight
            let shake: Double = settings.lensShake
            ZStack {
                Canvas { ctx, sz in
                    model.draw(&ctx, size: sz, pos: pos, weight: weight, shake: shake, colourFor: colourFor)
                }
                if model.words.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: size.height * 0.04, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onAppear { model.configure(lines: lyrics.lines) }
        .onChange(of: lyrics.lines) { _, new in model.configure(lines: new) }
    }
}

// MARK: - the lens (a Metal shader)

/// The cover, with a glass lens over it. Outside the lens the cover is sharp and almost full brightness. Inside, the cover is
/// refracted (magnified towards the centre, with a touch of dispersion), smeared by a very wide frosted blur, tinted with the
/// cover's own hue, and shaded like thick glass: bright in the middle, dark at the rim, with a bright crescent catching the
/// light along the upper rim and a soft glint. A port of the shader in lens-preview.html.
private let lensShaderSource: String = """
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

struct LensU {
    float2 res; float asp; float time;
    float4 lens;     // x: centre offset (share of the column width), y: centre height (share of the screen), z: radius (share of the column width)
    float4 tint;     // the cover's overall colour
    float fog; float level; float pad0; float pad1;
};

vertex VOut lens_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

float lhash(float2 p) {
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

// Screen position (y down) to cover position, the cover filling the screen.
float2 lcover(float2 uv, float asp, float2 res) {
    float sa = res.x / res.y;
    float2 s = (asp > sa) ? float2(sa / asp, 1.0) : float2(1.0, asp / sa);
    return (uv - 0.5) * s + 0.5;
}

fragment float4 lens_fragment(VOut in [[stage_in]], constant LensU& u [[buffer(0)]],
                              texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 v = float2(in.uv.x, 1.0 - in.uv.y);
    float2 R = u.res;
    float Wc = min(R.x, R.y * 0.5625);                       // the portrait column
    float2 px = v * R;
    float2 c = float2(R.x * 0.5 + Wc * u.lens.x, R.y * u.lens.y);
    float rad = Wc * u.lens.z;
    float2 q = (px - c) / rad;
    float d = length(q);

    // Outside the lens: the cover, sharp, with a gentle vignette.
    float3 col = tex.sample(smp, lcover(v, u.asp, R)).rgb;
    col *= 1.0 - 0.32 * smoothstep(0.45, 1.15, length((v - 0.5) * float2(1.0, 1.5)));

    float edge = 1.0 - smoothstep(0.62, 1.0, d);
    if (edge > 0.0) {
        float2 uc = c / R;
        float k = 0.80 + 0.2 * d * d;                        // refraction: magnify towards the centre, more at the rim
        float br = (0.2 + 0.1 * u.fog) * Wc;                 // a very wide frosted blur
        float lod = log2(float(max(tex.get_width(), tex.get_height())) / 30.0);
        float3 acc = float3(0.0);
        for (int i = 0; i < 16; i++) {
            float an = float(i) * 2.39996;
            float rr = sqrt((float(i) + 0.5) / 16.0);
            float2 o2 = float2(cos(an), sin(an)) * rr * br / R;
            float2 base = (v - uc) * k + o2;
            acc.r += tex.sample(smp, lcover(uc + base * 1.016, u.asp, R), level(lod)).r;   // a touch of dispersion
            acc.g += tex.sample(smp, lcover(uc + base, u.asp, R), level(lod)).g;
            acc.b += tex.sample(smp, lcover(uc + base * 0.984, u.asp, R), level(lod)).b;
        }
        float3 B = acc / 16.0;
        float3 M = u.tint.rgb;
        float3 tint = M / max(max(M.r, max(M.g, M.b)), 0.02);   // the cover's overall hue, at full vividness
        float prof = (1.0 - 0.5 * d * d) * mix(1.25, 0.5, smoothstep(-0.55, 0.9, q.y));   // brighter up high, fading towards the bottom
        float3 f = B * (1.3 + 1.0 * u.fog) + tint * prof * (0.3 + 0.24 * u.fog);
        float Lf = max(dot(f, float3(0.299, 0.587, 0.114)), 0.001);
        f = f / Lf * (1.0 - exp(-Lf * 1.7));                 // tone-map the brightness only, so the hue stays vivid
        f = mix(float3(dot(f, float3(0.333))), f, 1.25);
        f *= mix(1.14, 0.58, smoothstep(0.3, 1.0, d));       // glass thickness: bright in the middle, dark at the rim

        float3 n = float3(q, sqrt(max(1.0 - d * d, 0.0)));
        float3 Ld = normalize(float3(0.35, -0.75, 0.55));
        float fres = pow(1.0 - n.z, 2.4);
        float cres = fres * pow(smoothstep(0.0, 0.85, dot(normalize(n.xy + 1e-4), Ld.xy)), 1.4);   // bright crescent along the upper rim
        f += mix(float3(1.0), tint, 0.5) * cres * 0.95 * (0.55 + 0.45 * u.fog);
        f += float3(1.0, 0.97, 0.9) * pow(max(dot(n, normalize(Ld + float3(0.0, 0.0, 1.0))), 0.0), 56.0) * 0.10;   // soft glint
        f += fres * 0.06 * tint * (1.0 - cres);              // a faint rim everywhere, so the edge reads as glass
        col = mix(col, f, edge * 0.95);
    }
    col += (lhash(px + u.time) - 0.5) * 0.014;
    return float4(col, 1.0);
}
"""

/// Draws the lens shader full screen, about 30 times a second. If Metal or the shader is not available, it draws black.
final class LensRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var placeholder: MTLTexture?
    private var aspect: Float = 1
    private var tint: (Float, Float, Float) = (0.05, 0.08, 0.03)
    private var currentImage: NSImage?
    private let audio: AudioLevel
    private let start: Double = Date().timeIntervalSinceReferenceDate

    var metalDevice: MTLDevice? { device }

    init(audio: AudioLevel) {
        self.audio = audio
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.queue = dev?.makeCommandQueue()
        super.init()
        guard let dev else { return }
        do {
            let lib: MTLLibrary = try dev.makeLibrary(source: lensShaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "lens_vertex")
            desc.fragmentFunction = lib.makeFunction(name: "lens_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            print("Lens: the shader did not compile: \(error)")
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
            let px: [UInt8] = [12, 12, 12, 255]
            t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: px, bytesPerRow: 4)
            placeholder = t
        }
    }

    /// Hands the renderer a new cover: a texture with a mip chain (the shader's frosted blur reads the small mips), and the
    /// cover's overall colour, worked out once here.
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
        tint = LensRenderer.averageColour(cg)
    }

    private static func averageColour(_ cg: CGImage) -> (Float, Float, Float) {
        let w = 24
        let h = 40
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
        if !ok { return (0.05, 0.08, 0.03) }
        var r: Double = 0
        var g: Double = 0
        var b: Double = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            r += Double(data[i])
            g += Double(data[i + 1])
            b += Double(data[i + 2])
        }
        let n: Double = Double(w * h) * 255
        return (Float(r / n), Float(g / n), Float(b / n))
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let t: Double = Date().timeIntervalSinceReferenceDate - start
        let level: Double = min(1, max(0, audio.level))
        let settings = SettingsStore.shared
        let fog: Double = min(1, max(0, settings.lensFog * (0.9 + 0.1 * sin(t * 0.7)) + 0.25 * level))
        let beat: Double = level * 0.4
        let size: CGSize = view.drawableSize
        let u: [Float] = [
            Float(size.width), Float(size.height), aspect, Float(t),
            Float(-0.04 + 0.02 * sin(t * 0.7)), Float(0.40 + 0.012 * cos(t * 0.9)), Float(0.56 + 0.012 * sin(t * 1.1) + 0.015 * beat), 0,
            tint.0, tint.1, tint.2, 0,
            Float(fog), Float(level), 0, 0
        ]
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

struct LensMetalView: NSViewRepresentable {
    let image: NSImage?
    let audio: AudioLevel

    func makeCoordinator() -> LensRenderer {
        LensRenderer(audio: audio)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 30
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = context.coordinator
        context.coordinator.setImage(image)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.setImage(image)
    }
}

/// The lock screen's backdrop for the Lens style: the Metal lens over the cover.
struct LensBackdrop: View {
    let url: URL?
    let audio: AudioLevel
    @StateObject private var hi = HiResCover()

    var body: some View {
        GeometryReader { g in
            LensMetalView(image: hi.image, audio: audio)
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
        }
        .task(id: url) { await hi.load(url) }
    }
}
