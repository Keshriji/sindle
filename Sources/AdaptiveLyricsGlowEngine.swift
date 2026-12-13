// AdaptiveLyricsGlowEngine.swift — Orbit glow
// Connects artwork → palette → transition, and (for Beatlight) an audio level → beat pulse.
// Call from the main thread.
import SwiftUI
import AppKit

/// Everything the renderer needs for one frame.
struct GlowFrame {
    var mode: OrbitGlowMode
    var palette: LyricsGlowPalette
    var strength: CGFloat      // overall brightness of the glow layers
    var bloomScale: CGFloat    // 1 = resting size; swells on beats in Beatlight
    var pulse: CGFloat         // 0…1 beat envelope
    var ambient: Bool
}

/// Onset detector: a level that jumps above its recent average starts a short, decaying pulse.
struct BeatEnvelope {
    private var mean = 0.0, variance = 0.0
    private var lastOnset = -10.0, strength = 0.0
    mutating func feed(level: Double, time: Double) {
        let threshold = mean + 1.3 * variance.squareRoot() + 0.03
        if level > threshold && time - lastOnset > 0.17 {
            lastOnset = time
            strength = min(1, 0.55 + 2.5 * (level - threshold))
        }
        mean += 0.05 * (level - mean)
        let d = level - mean
        variance += 0.05 * (d * d - variance)
    }
    func pulse(at time: Double) -> Double { strength * exp(-(time - lastOnset) / 0.24) }
}

final class AdaptiveLyricsGlowEngine: ObservableObject {
    let settings: OrbitGlowSettings
    private let analyzer = AlbumArtworkColorAnalyzer()
    private let animator = AlbumColorTransitionAnimator<LyricsGlowPalette>()
    private var pending: Task<Void, Never>?
    private var appliedKey: String?
    private var envelope = BeatEnvelope()
    private let lock = NSLock()

    init(settings: OrbitGlowSettings = OrbitGlowSettings()) { self.settings = settings }

    // MARK: artwork

    /// Call whenever the track or its artwork changes. `key` must identify the artwork (track id / URL / hash).
    /// Calls within 250 ms of each other collapse into the last one, and an artwork that arrives a moment
    /// after the track change replaces a missing one without a flash through the neutral palette.
    func updateArtwork(_ image: NSImage?, key: String) {
        let cg = AlbumArtworkColorAnalyzer.cgImage(from: image)
        if cg == nil, key == appliedKey { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let palette = await self.analyzer.palette(for: cg, key: key)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.appliedKey = key
                self.animator.retarget(to: palette, at: Date.timeIntervalSinceReferenceDate)
            }
        }
    }

    // MARK: beat

    /// Feed a 0…1 loudness value (your existing audio tap), ideally 30–60 times a second.
    func feed(level: Double, at date: Date = Date()) {
        lock.lock(); envelope.feed(level: level, time: date.timeIntervalSinceReferenceDate); lock.unlock()
    }

    // MARK: per frame

    func frame(at date: Date) -> GlowFrame {
        let t = date.timeIntervalSinceReferenceDate
        let palette = animator.current(at: t)
        let k = CGFloat(settings.intensity)
        switch settings.mode {
        case .off:
            return GlowFrame(mode: .off, palette: palette, strength: 0, bloomScale: 1, pulse: 0, ambient: false)
        case .albumHalo:
            return GlowFrame(mode: .albumHalo, palette: palette, strength: k, bloomScale: 1, pulse: 0,
                             ambient: settings.ambientWash)
        case .beatlight:
            lock.lock(); let p = CGFloat(envelope.pulse(at: t)); lock.unlock()
            return GlowFrame(mode: .beatlight, palette: palette, strength: k * (0.7 + 0.5 * p),
                             bloomScale: 1 + 0.35 * p, pulse: p, ambient: settings.ambientWash)
        }
    }
}
