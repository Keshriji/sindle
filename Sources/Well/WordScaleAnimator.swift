import Foundation

// WordScaleAnimator: how big a word is over its life, as a multiple of its settled size. Pure functions of time, so
// nothing is remembered and a seek needs no replay. The curves are fitted to the reference (about 24 frames a second):
//
//   coming in   (zoom)  a tiny word (about 0.14x), held for a moment, then a fast ease-out growth to 1.0 in about
//                       0.4 s with a small overshoot
//   dwelling            a slow push-in: about +10 percent in the first second, a little more after
//   going out   (zoom)  the camera flies through it: 1x to about 3x in 0.24 s, accelerating, fading in the second half

enum WordScaleAnimator {
    static func smooth(_ x: Double) -> Double {
        let t: Double = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func easeOut(_ x: Double, _ power: Double) -> Double {
        1 - pow(1 - min(max(x, 0), 1), power)
    }

    private static func overshoot(_ u: Double, _ amount: Double) -> Double {
        if u <= 0 { return 0 }
        let k: Double = (u - 1) / 0.45
        return amount * exp(-k * k)
    }

    // MARK: coming in

    static func entry(_ kind: KineticTransitionKind, tau: Double, q: Double) -> Double {
        switch kind {
        case .clean:
            return 0.85 + 0.15 * easeOut(tau / (0.26 * q), 3)
        case .directional:
            return 0.94 + 0.06 * easeOut(tau / (0.28 * q), 3)
        case .zoom, .ghost:
            let u: Double = (tau - 0.06 * q) / (0.32 * q)
            return 0.14 + 0.86 * easeOut(u, 2.2) + overshoot(u, 0.035)
        case .reveal:
            let u: Double = (tau - 0.05) / 0.55
            return 0.07 + 0.93 * easeOut(u, 3) + overshoot(u, 0.05)
        }
    }

    static func entryAlpha(_ kind: KineticTransitionKind, tau: Double, q: Double) -> Double {
        switch kind {
        case .clean: return smooth(tau / (0.22 * q))
        case .directional: return smooth(tau / (0.20 * q))
        case .zoom, .ghost: return 0.55 + 0.45 * smooth(tau / (0.20 * q))
        case .reveal: return smooth(tau / 0.35)
        }
    }

    // MARK: dwelling

    /// The slow push-in while the word is held.
    static func push(_ tau: Double) -> Double {
        let t: Double = max(tau, 0)
        return 1 + 0.16 * (1 - exp(-t / 0.9)) + 0.015 * min(t, 6)
    }

    // MARK: going out

    static func exitDuration(_ mode: KineticExitMode, next: KineticTransitionKind, speed q: Double) -> Double {
        switch mode {
        case .fade: return 0.40
        case .linger: return 0.45
        case .through:
            switch next {
            case .clean: return 0.20 * q
            case .directional: return 0.22 * q
            case .zoom, .ghost, .reveal: return 0.24 * q
            }
        }
    }

    /// Scale multiplier and opacity of the leaving word, `te` seconds after it started to leave.
    static func exit(_ mode: KineticExitMode, next: KineticTransitionKind, te: Double, q: Double) -> (scale: Double, alpha: Double) {
        let d: Double = exitDuration(mode, next: next, speed: q)
        let u: Double = min(max(te / d, 0), 1)
        switch mode {
        case .fade:
            return (1 + 0.12 * u * u, 1 - smooth(u))
        case .linger:
            return (1 + 0.15 * smooth(u), 1 - smooth(u))
        case .through:
            switch next {
            case .clean:
                return (1 + 0.04 * smooth(u), 1 - smooth(u))
            case .directional:
                return (1, 1 - smooth((u - 0.1) / 0.9))
            case .zoom, .ghost, .reveal:
                return (exp(log(3.0) * smooth(u)), 1 - smooth((u - 0.45) / 0.55))
            }
        }
    }
}
