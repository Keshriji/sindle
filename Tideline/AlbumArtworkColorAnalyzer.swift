// AlbumArtworkColorAnalyzer.swift — shared by Orbit glow and Tideline (CHANGED: caches the raw analysis)
// Off-main-thread analysis with a per-track cache. Hand it a CGImage (from the current artwork)
// and a stable key (track id, or artwork URL / hash). Unchanged artwork is never analysed twice.
import AppKit

final class AlbumArtworkColorAnalyzer {
    private final class Box { let result: ExtractionResult?; init(_ r: ExtractionResult?) { result = r } }
    private let cache = NSCache<NSString, Box>()
    private let extractor = DominantColorExtractor()

    init() { cache.countLimit = 200 }

    /// The artwork's extracted colours (nil when there is no usable artwork).
    func extraction(for image: CGImage?, key: String) async -> ExtractionResult? {
        if let hit = cache.object(forKey: key as NSString) { return hit.result }
        guard let image else { return nil }                    // missing artwork: not cached, may arrive later
        let extractor = self.extractor
        let result: ExtractionResult? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async { cont.resume(returning: extractor.extract(from: image)) }
        }
        cache.setObject(Box(result), forKey: key as NSString)
        return result
    }

    func palette(for image: CGImage?, key: String) async -> LyricsGlowPalette {
        guard let r = await extraction(for: image, key: key) else { return .neutral }
        return LyricsGlowPaletteGenerator.palette(from: r)
    }

    func cachedPalette(for key: String) -> LyricsGlowPalette? {
        guard let r = cache.object(forKey: key as NSString)?.result else { return nil }
        return LyricsGlowPaletteGenerator.palette(from: r)
    }

    static func cgImage(from image: NSImage?) -> CGImage? {
        image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
