// AlbumColorTransitionAnimator.swift — shared by Orbit glow and Tideline (CHANGED: now generic)
// Time-based palette morph in OKLab. A new target always starts from what is on screen right now,
// so rapid track changes retarget smoothly: never two competing transitions, never a jump.
import Foundation

protocol BlendablePalette: Equatable {
    static var neutral: Self { get }
    static func blend(_ a: Self, _ b: Self, _ t: Double) -> Self
}
extension LyricsGlowPalette: BlendablePalette {}

final class AlbumColorTransitionAnimator<P: BlendablePalette> {
    var duration: TimeInterval = 1.6
    private var from: P
    private var to: P
    private var start: TimeInterval = 0
    private let lock = NSLock()

    init(initial: P = P.neutral) { from = initial; to = initial }

    private func ease(_ u: Double) -> Double { let x = min(1, max(0, u)); return x * x * x * (x * (x * 6 - 15) + 10) }

    private func currentLocked(at t: TimeInterval) -> P {
        if from == to { return to }
        let u = (t - start) / duration
        return u >= 1 ? to : P.blend(from, to, ease(u))
    }

    func current(at t: TimeInterval) -> P {
        lock.lock(); defer { lock.unlock() }
        return currentLocked(at: t)
    }

    func retarget(to palette: P, at t: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        if palette == to { return }
        from = currentLocked(at: t)
        to = palette
        start = t
    }
}
