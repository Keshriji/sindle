import SwiftUI
import AppKit

/// Album-art backgrounds shared by the lock screen and the lyrics views.
/// Modes: 0 System (clear so the wallpaper shows through), 1 Album blur, 2 Sharp cover, 3 Aura, 4 Black, 5 White.
struct AlbumBackdrop: View {
    let url: URL?
    let audio: AudioLevel
    var palette: AlbumPalette = .fallback
    var mode: Int = 1
    var blur: Double = 0.55
    var saturation: Double = 1.25
    var dim: Double = 0.45
    var beat: Bool = true
    var playing: Bool = true
    var stars: Bool = false

    @State private var sharp: NSImage?
    @State private var soft: NSImage?
    @State private var resolvedPalette: AlbumPalette = .fallback

    private var activePalette: AlbumPalette { url == nil ? palette : resolvedPalette }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            LockTimeline(every: 1.0 / 20.0) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                let live = tl.date.timeIntervalSince(audio.lastSample) < 1.5
                let level = (beat && playing) ? (live ? audio.level : 0.28 + 0.16 * sin(t * 1.4)) : 0.0
                ZStack {
                    switch mode {
                    case 0:
                        Color.black.opacity(dim * 0.55)
                    case 2:
                        coverLayer(w: w, h: h, t: t, level: level, crisp: true)
                        vignette(w: w, h: h)
                        Color.black.opacity(dim * 0.65)
                    case 3:
                        auraLayer(w: w, h: h, t: t, level: level)
                    case 4:
                        Color.black
                        RadialGradient(colors: [activePalette.deep.opacity(0.8), .black],
                                       center: .center, startRadius: 0, endRadius: max(w, h) * 0.7)
                    case 5:
                        Color(white: 0.93)
                        RadialGradient(colors: [activePalette.tint.opacity(0.22 + 0.12 * level), .clear],
                                       center: .top, startRadius: 0, endRadius: max(w, h) * 0.8)
                    default:
                        coverLayer(w: w, h: h, t: t, level: level, crisp: false)
                        Color.black.opacity(min(0.9, dim * 0.85 + 0.08))
                    }
                    if stars && mode != 5 { StarField().opacity(0.55) }
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .task(id: url) {
            guard let url else {
                sharp = nil; soft = nil
                return
            }
            let p = await CoverLoader.palette(for: url)
            withAnimation(.easeInOut(duration: 0.9)) { resolvedPalette = p }
            if let img = await CoverLoader.image(for: url, maxSide: 1400) {
                let small = Self.downsample(img, to: 64)
                withAnimation(.easeInOut(duration: 1.1)) {
                    sharp = img
                    soft = small
                }
            }
        }
    }

    @ViewBuilder
    private func coverLayer(w: CGFloat, h: CGFloat, t: Double, level: Double, crisp: Bool) -> some View {
        let img = crisp ? sharp : (blur > 0.22 ? (soft ?? sharp) : sharp)
        let extraBlur: CGFloat = crisp ? 0 : (blur <= 0.22 ? CGFloat(blur / 0.22) * 14 : CGFloat((blur - 0.22) / 0.78) * 18)
        let overscan: CGFloat = crisp ? 1.04 : 1.14
        let zoom = overscan + CGFloat(level) * (crisp ? 0.015 : 0.035)
        let dx = CGFloat(sin(t * 0.07)) * w * 0.012
        let dy = CGFloat(cos(t * 0.055)) * h * 0.010
        ZStack {
            activePalette.deep
            if let img {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: w * zoom, height: h * zoom)
                    .blur(radius: extraBlur)
                    .saturation(saturation)
                    .brightness(crisp ? -0.04 : -0.10 + 0.05 * level)
                    .offset(x: dx, y: dy)
                    .id(url)
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [activePalette.deep, activePalette.tint.opacity(0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .frame(width: w, height: h)
    }

    /// Soft pools of the cover's colours that breathe with the music, plus a static fine grain so 8-bit displays
    /// don't show banding across the gradient.
    private func auraLayer(w: CGFloat, h: CGFloat, t: Double, level: Double) -> some View {
        let p = activePalette
        let breathe = 1.0 + 0.14 * level
        return ZStack {
            p.deep
            RadialGradient(colors: [p.tint.opacity(0.75), p.tint.opacity(0.25), .clear],
                           center: UnitPoint(x: 0.32 + 0.06 * sin(t * 0.18), y: 0.34 + 0.05 * cos(t * 0.15)),
                           startRadius: 0, endRadius: max(w, h) * 0.62 * breathe)
            RadialGradient(colors: [p.secondary.opacity(0.62), .clear],
                           center: UnitPoint(x: 0.74 + 0.05 * cos(t * 0.14), y: 0.68 + 0.05 * sin(t * 0.19)),
                           startRadius: 0, endRadius: max(w, h) * 0.56 * (2.0 - breathe * 0.9))
            LinearGradient(colors: [p.tint.opacity(0.22), .clear, p.secondary.opacity(0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .blendMode(.plusLighter)
            if let noise = Self.grain {
                Image(nsImage: noise)
                    .resizable(resizingMode: .tile)
                    .interpolation(.none)
                    .opacity(0.10)
                    .blendMode(.overlay)
                    .allowsHitTesting(false)
            }
            Color.black.opacity(dim * 0.55)
        }
    }

    private func vignette(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.42), .clear, .clear, .black.opacity(0.45)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.clear, .black.opacity(0.38)], center: .center,
                           startRadius: min(w, h) * 0.3, endRadius: max(w, h) * 0.72)
        }
    }

    private static func downsample(_ img: NSImage, to side: CGFloat) -> NSImage {
        let out = NSImage(size: NSSize(width: side, height: side))
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }

    private static let grain: NSImage? = {
        let n = 128
        var rng = SeededRNG(s: 0x5eed_1234)
        var bytes = [UInt8](repeating: 128, count: n * n * 4)
        for i in 0..<(n * n) {
            let v = UInt8.random(in: 70...186, using: &rng)
            bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = v; bytes[i * 4 + 3] = 255
        }
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data),
              let cg = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: n, height: n))
    }()
}

// MARK: - Wave lyric style

/// Lines drift sideways on a slow sine wave; the line being sung rides a little larger and brighter at the crest.
struct WaveLinesStage: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let colourFor: (Int) -> Color
    let size: CGSize
    var fullScreen: Bool = true

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let pos = lockLivePos(track, tl.date)
            let idx = lyrics.index(at: pos) ?? -1
            let amount = SettingsStore.shared.waveAmount
            let fs = min(size.height * (fullScreen ? 0.052 : 0.11), size.width * (fullScreen ? 0.036 : 0.085))
            let pitch = fs * 1.85
            ZStack {
                if lyrics.lines.isEmpty {
                    Text("No synced lyrics found")
                        .font(.system(size: max(14, fs * 0.6), weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                } else {
                    ForEach(window(idx), id: \.self) { i in
                        let d = Double(i - idx)
                        let ad = abs(d)
                        let isNow = i == idx
                        let wave = sin(t * 1.7 - d * 0.85)
                        let lift = isNow ? 1.14 : max(0.82, 1.0 - 0.07 * ad)
                        let opacity = isNow ? 1.0 : max(0.0, (d < 0 ? 0.42 : 0.62) - 0.15 * ad)
                        Text(lyrics.lines[i].s.isEmpty ? "♪" : lyrics.lines[i].s)
                            .font(.system(size: fs * lift, weight: isNow ? .heavy : .semibold, design: .rounded))
                            .foregroundStyle(isNow ? colourFor(i) : .white)
                            .opacity(opacity)
                            .blur(radius: isNow ? 0 : CGFloat(min(ad, 3)) * 0.8)
                            .shadow(color: colourFor(i).opacity(isNow ? 0.45 : 0), radius: fs * 0.35)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.65)
                            .frame(width: size.width * 0.86)
                            .offset(x: wave * size.width * 0.045 * amount,
                                    y: CGFloat(d) * pitch + cos(t * 1.7 - d * 0.85) * 6 * amount)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.16),
                .init(color: .black, location: 0.84),
                .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom))
        }
    }

    private func window(_ idx: Int) -> [Int] {
        guard !lyrics.lines.isEmpty else { return [] }
        let c = max(idx, 0)
        let lo = max(0, c - 3), hi = min(lyrics.lines.count - 1, c + 3)
        return lo <= hi ? Array(lo...hi) : []
    }
}
