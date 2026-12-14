// AdaptiveLyricsColorEngine.swift — Tideline
// Artwork → palette → smooth transition. Also keeps a smoothed loudness that makes the wave swell a little.
import SwiftUI
import AppKit

final class AdaptiveLyricsColorEngine: ObservableObject {
    private let analyzer = AlbumArtworkColorAnalyzer()
    private let animator = AlbumColorTransitionAnimator<LyricsWaveColorPalette>()
    private var pending: Task<Void, Never>?
    private var appliedKey: String?
    private var smoothedLevel = 0.0
    private let lock = NSLock()

    init() {}

    /// Call whenever the track or its artwork changes. `key` identifies the artwork (track id / URL / hash).
    /// Rapid changes collapse into the last one; artwork arriving just after the track change replaces a
    /// missing one without flashing through the neutral palette.
    func updateArtwork(_ image: NSImage?, key: String) {
        let cg = AlbumArtworkColorAnalyzer.cgImage(from: image)
        lock.lock()
        let skip = (cg == nil && key == appliedKey)
        lock.unlock()
        if skip { return }
        pending?.cancel()
        pending = Task.detached { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let extraction = await self.analyzer.extraction(for: cg, key: key)
            guard !Task.isCancelled else { return }
            let palette = extraction.map { LyricsWavePaletteGenerator.palette(from: $0) } ?? .neutral
            self.lock.lock()
            self.appliedKey = key
            self.lock.unlock()
            self.animator.retarget(to: palette, at: Date.timeIntervalSinceReferenceDate)
        }
    }

    func palette(at date: Date) -> LyricsWaveColorPalette {
        animator.current(at: date.timeIntervalSinceReferenceDate)
    }

    /// Optional: a 0…1 loudness (your existing audio tap). Only affects how big the wave swells.
    func feed(level: Double) {
        lock.lock(); smoothedLevel += (min(1, max(0, level)) - smoothedLevel) * 0.25; lock.unlock()
    }
    var energy: CGFloat { lock.lock(); defer { lock.unlock() }; return CGFloat(smoothedLevel) }
}