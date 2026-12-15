import SwiftUI
import AppKit
import simd

// Globe: the SwiftUI view, and the colours taken from the album cover.

// MARK: - colours

/// Three colours that belong together: the glass edge, the word being sung, and the words around it.
struct GlobeColorPalette: Equatable {
    var outline: SIMD3<Float>
    var active: SIMD3<Float>
    var secondary: SIMD3<Float>

    /// Warm white and silver: what shows with no cover, or when the cover colours are switched off.
    static let fallback = GlobeColorPalette(outline: SIMD3<Float>(1.0, 0.93, 0.84),
                                            active: SIMD3<Float>(1.0, 0.98, 0.95),
                                            secondary: SIMD3<Float>(0.74, 0.76, 0.80))

    static func mix(_ a: GlobeColorPalette, _ b: GlobeColorPalette, _ t: Float) -> GlobeColorPalette {
        GlobeColorPalette(outline: a.outline + (b.outline - a.outline) * t,
                          active: a.active + (b.active - a.active) * t,
                          secondary: a.secondary + (b.secondary - a.secondary) * t)
    }
}

/// Reads the dominant and secondary colour of the cover (with the app's existing palette extractor, the one behind the
/// fluid backdrop) and turns them into readable globe colours: never darker than a light tint, so the words and the
/// edge stay legible on any cover.
enum GlobeArtworkColorAnalyzer {
    static func palette(for url: URL?) async -> GlobeColorPalette? {
        guard let url, let info = await FluidArtworkCache.shared.info(for: url) else { return nil }
        return make(from: info.palette)
    }

    static func make(from p: FluidPalette) -> GlobeColorPalette {
        guard p.labs.count >= 2 else { return GlobeColorPalette.fallback }
        let dom: SIMD3<Double> = lab(p.labs[0])
        let sec: SIMD3<Double> = lab(p.labs[1])
        let outline: SIMD3<Float> = srgb(lift(dom, minL: 0.84, maxC: 0.13))
        let tint: SIMD3<Float> = srgb(lift(dom, minL: 0.93, maxC: 0.08))
        let white = SIMD3<Float>(1, 1, 1)
        let active: SIMD3<Float> = white * 0.55 + tint * 0.45
        let secondTone: SIMD3<Float> = srgb(lift(sec, minL: 0.72, maxC: 0.045))
        let silver = SIMD3<Float>(0.76, 0.78, 0.82)
        let secondary: SIMD3<Float> = silver * 0.5 + secondTone * 0.5
        return GlobeColorPalette(outline: outline, active: active, secondary: secondary)
    }

    private static func lab(_ v: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z))
    }

    /// Brightens a dark colour and calms an over-strong one, keeping its hue.
    private static func lift(_ c: SIMD3<Double>, minL: Double, maxC: Double) -> SIMD3<Double> {
        let L: Double = max(c.x, minL)
        let chroma: Double = min(OKLab.chroma(c), maxC)
        return OKLab.fit(OKLab.lch(L, chroma, OKLab.hue(c)))
    }

    private static func srgb(_ lab: SIMD3<Double>) -> SIMD3<Float> {
        let lin: SIMD3<Double> = OKLab.toLinear(lab)
        func enc(_ x: Double) -> Float {
            let c: Double = min(max(x, 0), 1)
            return Float(c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055)
        }
        return SIMD3<Float>(enc(lin.x), enc(lin.y), enc(lin.z))
    }
}

// MARK: - the view

/// The globe, and nothing else: no background, no clock, no frame. It draws on a transparent layer, over the app's own
/// lyrics backdrop.
struct GlobeLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    @ObservedObject private var s = SettingsStore.shared
    @State private var feed = GlobeFeed()

    var body: some View {
        let _ = sync()
        ZStack {
            GlobeMetalView(feed: feed)
            if feed.engine?.isEmpty ?? true {
                Text("No synced lyrics found")
                    .font(.system(size: size.height * 0.04, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: track?.artworkURL) { await loadPalette() }
        .onChange(of: s.globeAlbumColour) { _, _ in Task { await loadPalette() } }
    }

    /// Hands the renderer the current track, lyrics and settings. The timeline is only rebuilt when the lyrics change.
    private func sync() {
        feed.radiusShare = s.globeSize
        feed.outline = s.globeOutline
        let key: String = track.map { "\($0.title)|\($0.artist)" } ?? ""
        if key != feed.trackKey {
            feed.trackKey = key
            feed.resetClock()
        }
        feed.track = track
        if feed.engine == nil || lyrics.lines != feed.lines {
            feed.lines = lyrics.lines
            feed.engine = SphericalLyricsEngine(lines: lyrics.lines)
        }
    }

    /// New cover, new colours: the renderer eases to them over about a second and a half.
    private func loadPalette() async {
        guard s.globeAlbumColour else {
            feed.targetPalette = GlobeColorPalette.fallback
            return
        }
        if let p = await GlobeArtworkColorAnalyzer.palette(for: track?.artworkURL) {
            feed.targetPalette = p
        } else {
            feed.targetPalette = GlobeColorPalette.fallback
        }
    }
}
