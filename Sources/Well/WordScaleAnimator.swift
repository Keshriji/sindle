import Foundation

// WordScaleAnimator: how big a word is over its life, as a multiple of its settled size. Pure functions of time, so
// nothing is remembered and a seek needs no replay. The numbers are fitted to the reference video (24 fps):
//
//   preview   a small word, 0.195x of the settled size, waiting at the centre
//   entry     from 0.195x to 1.0x: a 0.04 s hold, then 0.36 s slow at first, then fast, then easing in (measured 0.7
//             at 0.23 s, 0.85 at 0.27 s, 1.0 at 0.35 s)
//   dwell     a slow push-in, about +9 percent in the first half second
//   exit      the camera flies through the word: x1.15 at 0.04 s, x1.3 at 0.06 s, x2 at 0.10 s, x3.3 at 0.14 s,
//             fading out by 0.21 s (the opacity is already low when the word is at its biggest)

enum WordScaleAnimator {
    /// The size of the waiting preview relative to the settled word (about 0.04 of the stage height against 0.205).
    static let previewScale: Double = 0.195

    static func smooth(_ x: Double) -> Double {
        let t: Double = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func easeOut(_ x: Double, _ power: Double) -> Double {
        1 - pow(1 - min(max(x, 0), 1), power)
    }

    // MARK: waiting and coming in

    /// Size at `tau` seconds after the word's start. Before the start (tau < 0) it is the waiting preview.
    static func entry(_ kind: KineticTransitionKind, tau: Double, q: Double, lifted: Bool = false) -> Double {
        if lifted && kind != .clean && kind != .reveal {
            // a word waiting above a narrow one ("I") starts growing early and takes about 0.6 s to land
            let u: Double = (tau + 0.19) / 0.64
            if u <= 0 { return 0.17 }
            return 0.17 + 0.83 * (0.5 * min(u, 1) + 0.5 * smooth(u))
        }
        if tau <= 0 { return kind == .clean ? 0.85 : previewScale }
        switch kind {
        case .clean:
            return 0.85 + 0.15 * easeOut(tau / (0.26 * q), 3)
        case .zoom, .ghost:
            let u: Double = (tau - 0.04 * q) / (0.36 * q)
            let blend: Double = 0.7 * smooth(u) + 0.3 * easeOut(u, 2)
            return previewScale + (1 - previewScale) * blend
        case .reveal:
            let u: Double = tau / 0.50
            let blend: Double = 0.7 * smooth(u) + 0.3 * easeOut(u, 2)
            return previewScale + (1 - previewScale) * blend
        }
    }

    /// Opacity: the preview fades up when it appears, and is fully opaque soon after the zoom begins.
    static func entryAlpha(_ m: LyricsWordModel, t: Double) -> Double {
        if m.kind == .clean { return smooth((t - m.start) / (0.22 * m.speed)) }
        let fadeIn: Double = smooth((t - m.previewStart) / m.previewFade)
        let tau: Double = t - m.start
        let toFull: Double = tau <= 0 ? 0 : smooth(tau / (0.20 * m.speed))
        let preview: Double = 0.92
        return fadeIn * (preview + (1 - preview) * toFull)
    }

    // MARK: dwelling

    /// The slow push-in while the word is held.
    static func push(_ tau: Double) -> Double {
        let t: Double = max(tau, 0)
        return 1 + 0.22 * (1 - exp(-t / 0.5)) + 0.012 * min(t, 6)
    }

    // MARK: going out

    static func exitDuration(_ mode: KineticExitMode, speed q: Double) -> Double {
        switch mode {
        case .fade: return 0.40
        case .through: return 0.23 * q
        }
    }

    /// Scale multiplier and opacity of the leaving word, `te` seconds after it started to leave.
    static func exit(_ mode: KineticExitMode, te: Double, q: Double) -> (scale: Double, alpha: Double) {
        let d: Double = exitDuration(mode, speed: q)
        let u: Double = min(max(te / d, 0), 1)
        switch mode {
        case .fade:
            return (1 + 0.12 * u * u, 1 - smooth(u))
        case .through:
            // time is measured at the reference's speed, then squeezed when words come fast
            let tr: Double = u * 0.23
            let s: Double = exp(min(35 * pow(tr, 1.75), log(6.0)))
            return (s, 1 - smooth((tr - 0.04) / 0.17))
        }
    }
}
