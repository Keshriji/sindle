import Foundation

// TypographyCameraController: the virtual camera. It moves the whole lyric composition (never a monitor or a room),
// and only a little: a quick punch-in when a word lands (with a slight overshoot), a pull-back after a dramatic reveal,
// a very slow push, and a barely perceptible drift so the typography is never perfectly mechanical. Like the rest of
// the effect it is a pure function of time.

struct KineticCameraPose {
    var scale: Double = 1
    var dx: Double = 0              // fractions of the stage height
    var dy: Double = 0
    var rot: Double = 0             // radians
}

final class TypographyCameraController {
    /// `start` is when the newest word began; `kind` is how it came in; `gain` is the camera setting (0 turns it off).
    func pose(t: Double, start: Double, kind: KineticTransitionKind, intensity: Double, gain: Double) -> KineticCameraPose {
        if gain <= 0.001 { return KineticCameraPose() }
        let tau: Double = max(t - start, 0)
        var s: Double = 1
        switch kind {
        case .zoom, .ghost:
            // a light punch as the zoom lands (the zoom itself is the main camera move)
            s += 0.016 * intensity * exp(-tau / 0.13) * cos(tau * 14)
        case .reveal:
            // pull-back: begin a little close, ease out to the full word
            s += 0.06 * intensity * exp(-tau / 0.30)
        case .clean:
            s += 0.010 * intensity * exp(-tau / 0.15)
        }
        s += 0.008 * (1 - exp(-tau / 2.0))                          // slow push-in while a word is held
        let g: Double = gain
        var p = KineticCameraPose()
        p.scale = 1 + (s - 1) * g
        p.dx = 0.0035 * sin(t * 0.61) * g                           // micro drift
        p.dy = 0.0028 * cos(t * 0.47) * g
        p.rot = 0.0012 * sin(t * 0.37) * g
        return p
    }
}
