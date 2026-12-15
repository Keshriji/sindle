// LyricConstellationAnimator.swift — Polaris
// Owns the engine for the current lyrics (rebuilt only when the lyrics change) and hands the view one
// frame per display refresh. Timing comes from OrbitAnimationController — the same playback clock and
// lyric timeline as the other styles — so there is no independent timer to drift away from the music.
import SwiftUI

final class LyricConstellationAnimator {
    private var cachedID: ObjectIdentifier?
    private var engine: LyricConstellationEngine?
    var typeScale: CGFloat = 1

    func frame(controller: OrbitAnimationController, at date: Date, size: CGSize) -> ConstellationFrame {
        let tl = controller.timeline
        let id = ObjectIdentifier(tl)
        if id != cachedID {
            engine = LyricConstellationEngine(words: tl.words)
            cachedID = id
        }
        guard let engine else { return ConstellationFrame() }
        engine.typeScale = typeScale
        let t = controller.time(at: date)
        return engine.frame(progress: tl.progress(at: t), size: size)
    }
}
