import SwiftUI
import AppKit
import ImageIO

// MARK: - album palette

/// Colours lifted from the playing cover: a vivid tint for words and light, a second accent for gradients,
/// and a deep shade for the ground under them.
struct AlbumPalette: Equatable {
    var tint: Color
    var secondary: Color
    var deep: Color
    var isLight: Bool

    static let fallback = AlbumPalette(
        tint: Color(red: 0.42, green: 0.58, blue: 0.98),
        secondary: Color(red: 0.78, green: 0.36, blue: 0.68),
        deep: Color(red: 0.05, green: 0.06, blue: 0.13),
        isLight: false
    )
}

private final class PaletteBox {
    let palette: AlbumPalette
    init(_ palette: AlbumPalette) { self.palette = palette }
}

// MARK: - cover loader

/// Loads album art from either the network (Spotify, browsers, iTunes URLs) or a local file (Music.app writes
/// raw artwork bytes into Caches). `URLSession` and SwiftUI's `AsyncImage` reject `file://` URLs on macOS, which
/// used to leave every Music.app cover and album-tinted backdrop empty. Decoding goes through ImageIO off the
/// main thread, downsamples oversized covers, and caches both the image and its palette in memory.
private actor CoverInFlight {
    private var tasks: [URL: Task<NSImage?, Never>] = [:]

    func shared(for url: URL, maxSide: Int, work: @escaping @Sendable () async -> NSImage?) -> Task<NSImage?, Never> {
        if let running = tasks[url] { return running }
        let task = Task<NSImage?, Never>(priority: .userInitiated) {
            let img = await work()
            await CoverLoader.inFlight.finish(url)
            return img
        }
        tasks[url] = task
        return task
    }

    private func finish(_ url: URL) { tasks.removeValue(forKey: url) }
}

enum CoverLoader {
    fileprivate static let inFlight = CoverInFlight()
    private static let images = NSCache<NSURL, NSImage>()
    private static let palettes = NSCache<NSURL, PaletteBox>()

    static func image(for url: URL?, maxSide: Int = 1200) async -> NSImage? {
        guard let url else { return nil }
        let key = upgraded(url, maxSide: maxSide) as NSURL
        if let hit = images.object(forKey: key) { return hit }
        if let original = images.object(forKey: url as NSURL) { return original }
        let task = await inFlight.shared(for: url, maxSide: maxSide) {
            await fetchAndDecode(url, maxSide: maxSide)
        }
        return await task.value
    }

    private static func fetchAndDecode(_ url: URL, maxSide: Int) async -> NSImage? {
        let target = upgraded(url, maxSide: maxSide)
        var data = await rawData(target)
        if data == nil, target != url { data = await rawData(url) }
        guard let bytes = data, let cg = decode(bytes, maxSide: maxSide) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        images.setObject(img, forKey: target as NSURL)
        images.setObject(img, forKey: url as NSURL)
        return img
    }

    private static func rawData(_ url: URL) async -> Data? {
        if url.isFileURL {
            return await Task.detached(priority: .utility) { try? Data(contentsOf: url) }.value
        }
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Spindle/1.0", forHTTPHeaderField: "User-Agent")
        return try? await URLSession.shared.data(for: req).0
    }

    private static func decode(_ data: Data, maxSide: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return thumb }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Apple's CDN carries the pixel size in the filename ("100x100bb.jpg"); ask for a crisp copy when allowed.
    static func upgraded(_ url: URL, maxSide: Int = 1200) -> URL {
        guard !url.isFileURL, let host = url.host else { return url }
        let side = max(256, min(maxSide, 1400))
        let text = url.absoluteString
        if host.contains("mzstatic.com") {
            let big = text.replacingOccurrences(of: #"/\d+x\d+(bb)?(-\d+)?\.(jpg|png|webp)$"#,
                                                with: "/\(side)x\(side)bb.jpg", options: .regularExpression)
            if big != text, let u = URL(string: big) { return u }
        }
        if host.contains("scdn.co"), text.contains("/image/") { return url }
        return url
    }

    // MARK: palette

    static func palette(for url: URL?) async -> AlbumPalette {
        guard let url else { return .fallback }
        if let hit = palettes.object(forKey: url as NSURL) { return hit.palette }
        guard let img = await image(for: url, maxSide: 128),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .fallback }
        let p = extract(cg)
        palettes.setObject(PaletteBox(p), forKey: url as NSURL)
        return p
    }

    static func colour(for url: URL?) async -> Color? {
        guard url != nil else { return nil }
        return await palette(for: url).tint
    }

    private static func extract(_ cg: CGImage) -> AlbumPalette {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(data: base, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return .fallback }

        var ar = 0.0, ag = 0.0, ab = 0.0
        var bestScore = -1.0, br = 0.5, bg = 0.6, bb = 1.0
        var bestHue = 0.0
        var secondScore = -1.0, sr = 0.8, sg = 0.4, sb = 0.7
        let count = Double(n * n)

        for i in 0..<(n * n) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            ar += r; ag += g; ab += b
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx > 0 ? (mx - mn) / mx : 0
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            // Prefer colourful mid-tones over near-black shadows and blown-out white.
            let score = sat * 1.4 + (1 - abs(lum - 0.52)) * 0.45
            if score > bestScore {
                bestScore = score; br = r; bg = g; bb = b
                bestHue = hue(r, g, b)
            }
        }
        ar /= count; ag /= count; ab /= count

        for i in 0..<(n * n) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx > 0 ? (mx - mn) / mx : 0
            guard sat > 0.18, mx > 0.15 else { continue }
            var dist = abs(hue(r, g, b) - bestHue)
            if dist > 0.5 { dist = 1 - dist }
            let score = dist * sat
            if score > secondScore { secondScore = score; sr = r; sg = g; sb = b }
        }

        let avgMax = max(ar, ag, ab, 0.001)
        let avgSat = (avgMax - min(ar, ag, ab)) / avgMax
        if avgSat < 0.08 || bestScore < 0.35 {
            // Black-and-white covers still need readable words: lift toward a warm silver, keep the wash neutral.
            let l = max(0.62, min(0.95, avgMax * 1.5 + 0.25))
            let tint = Color(red: l, green: l, blue: min(1, l * 1.04))
            let sec = Color(red: ar + 0.25, green: ag + 0.22, blue: ab + 0.28)
            return AlbumPalette(tint: tint, secondary: sec,
                                deep: Color(red: ar * 0.22, green: ag * 0.22, blue: ab * 0.24),
                                isLight: (ar + ag + ab) / 3 > 0.62)
        }

        let bm = max(br, bg, bb, 0.001)
        let sm = max(sr, sg, sb, 0.001)
        let tint = Color(red: min(1, br / bm * 0.82 + 0.18),
                         green: min(1, bg / bm * 0.82 + 0.18),
                         blue: min(1, bb / bm * 0.82 + 0.18))
        let sec = secondScore > 0.06
            ? Color(red: min(1, sr / sm), green: min(1, sg / sm), blue: min(1, sb / sm))
            : Color(hue: (bestHue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.72, brightness: 0.95)
        let deep = Color(red: (ar * 0.5 + br * 0.5) * 0.20,
                         green: (ag * 0.5 + bg * 0.5) * 0.20,
                         blue: (ab * 0.5 + bb * 0.5) * 0.22)
        return AlbumPalette(tint: tint, secondary: sec, deep: deep, isLight: (ar + ag + ab) / 3 > 0.62)
    }

    private static func hue(_ r: Double, _ g: Double, _ b: Double) -> Double {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0.0001 else { return 0 }
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h /= 6
        return h < 0 ? h + 1 : h
    }
}

// MARK: - SwiftUI image with crossfade

/// Drop-in replacement for `AsyncImage` that reads local Music.app art as well as remote art and melts from one
/// cover into the next instead of flashing an empty placeholder between songs.
struct CachedCover: View {
    let url: URL?
    var maxSide: Int = 900
    var fade: Double = 0.45
    var placeholderOpacity: Double = 0.16
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .id(url)
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [Color.white.opacity(placeholderOpacity), Color.white.opacity(placeholderOpacity * 0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: url) {
            guard let url else { withAnimation(.easeInOut(duration: fade)) { image = nil }; return }
            if let img = await CoverLoader.image(for: url, maxSide: maxSide) {
                withAnimation(.easeInOut(duration: fade)) { image = img }
            }
        }
    }
}

// MARK: - display selection

/// Maps a saved display choice onto the screens currently plugged in. Choice 0 follows the built-in notch when
/// one exists (falling back to the main screen); 1 is always the main display; 2+ pick external displays in order.
enum ScreenResolver {
    static func isBuiltIn(_ screen: NSScreen) -> Bool {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(CGDirectDisplayID(num.uint32Value)) != 0
    }

    static func hasNotch(_ screen: NSScreen) -> Bool {
        screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil && screen.safeAreaInsets.top > 0
    }

    static func screen(for choice: Int) -> NSScreen {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main! }
        let main = NSScreen.main ?? screens[0]
        if choice <= 0 {
            if let notch = screens.first(where: { hasNotch($0) }) { return notch }
            return screens.first(where: isBuiltIn) ?? main
        }
        if choice == 1 { return main }
        let externals = screens.filter { $0 != main }
        let idx = choice - 2
        return externals.indices.contains(idx) ? externals[idx] : main
    }

    /// Stable menu/settings entries for the connected displays.
    static func options() -> [(choice: Int, title: String)] {
        let screens = NSScreen.screens
        let main = NSScreen.main ?? screens.first
        var out: [(Int, String)] = [(0, screens.contains(where: hasNotch) ? "Built-in notch" : "Built-in display")]
        if let main {
            let suffix = main.localizedName.isEmpty ? "" : " · " + main.localizedName
            out.append((1, "Main display" + suffix))
        }
        let externals = screens.filter { $0 != main }
        for (i, scr) in externals.enumerated() {
            let name = scr.localizedName.isEmpty ? "Display \(i + 2)" : scr.localizedName
            out.append((i + 2, name))
        }
        return out
    }

    static func notchWidth(on screen: NSScreen) -> CGFloat {
        guard let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea,
              screen.frame.width > l.width + r.width else { return 190 }
        return screen.frame.width - l.width - r.width
    }
}
