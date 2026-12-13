import Foundation
import CoreGraphics

// TypographyTransformEngine: turns "what time is it, and which word is current" into the list of layers to draw. It
// combines the scale, position, camera, ghost and blur parts. It keeps no state: every layer is a function of the
// time, so pausing freezes the picture, a seek lands on the right frame at once, and nothing is replayed.

/// One thing to draw: a word (or a ghost of one) at a size, place, rotation, opacity and blur.
struct KineticLayer {
    var text: String
    var em: CGFloat                 // font size in points
    var center: CGPoint             // points
    var rotation: Double
    var alpha: Float
    var smear: SIMD2<Float>         // motion blur, points
    var zoom: Float                 // zoom blur: log of the size ratio over one exposure (positive = growing)
}

private struct KineticGeometry {
    var em: Double
    var cx: Double
    var cy: Double
    var rot: Double
    var alpha: Double
    var tau: Double
    var te: Double?
}

final class TypographyTransformEngine {
    let coordinator = LyricsTransitionCoordinator()
    let camera = TypographyCameraController()
    /// Length of the simulated shutter, seconds.
    var exposure: Double = 0.06

    /// The settled font size of a word: about a fifth of the stage height, reduced so a long word fits.
    func baseEm(_ m: LyricsWordModel, size: CGSize) -> Double {
        let byHeight: Double = 0.205 * Double(size.height)
        let fit: Double = 0.84 * Double(size.width) / (max(Double(m.widthEm), 0.3) * 1.18)
        return min(byHeight, fit)
    }

    private func geometry(_ m: LyricsWordModel, t: Double, cam: KineticCameraPose, size: CGSize) -> KineticGeometry {
        let tau: Double = max(t - m.start, 0)
        var scale: Double = WordScaleAnimator.entry(m.kind, tau: tau, q: m.speed)
            * WordScaleAnimator.push(min(tau, m.dwell))
        var alpha: Double = WordScaleAnimator.entryAlpha(m.kind, tau: tau, q: m.speed)
        var off: CGPoint = WordPositionAnimator.entryOffset(m, tau: tau)
        var te: Double? = nil
        if t > m.exitStart {
            let e: Double = t - m.exitStart
            te = e
            let ex = WordScaleAnimator.exit(m.exitMode, next: m.nextKind, te: e, q: m.exitSpeed)
            scale *= ex.scale
            alpha *= ex.alpha
            let eo: CGPoint = WordPositionAnimator.exitOffset(m, te: e)
            off.x += eo.x
            off.y += eo.y
        }
        let base: Double = baseEm(m, size: size)
        let em: Double = base * scale * cam.scale
        return KineticGeometry(
            em: em,
            cx: Double(size.width) / 2 + cam.dx * Double(size.height) + cam.scale * Double(off.x) * base,
            cy: Double(size.height) / 2 + cam.dy * Double(size.height) + cam.scale * Double(off.y) * base,
            rot: WordPositionAnimator.rotation(m, tau: tau, te: te) + cam.rot,
            alpha: alpha, tau: tau, te: te)
    }

    /// Everything to draw at time `t`, oldest first, the newest word on top.
    func layers(at t: Double, words: [ChromeWord], current: Int, size: CGSize, cameraGain: Double, blurGain: Double,
                widthEm: (String) -> CGFloat) -> [KineticLayer] {
        if current < 0 || current >= words.count || size.width < 2 || size.height < 2 { return [] }
        let newest: LyricsWordModel = coordinator.model(current, words: words, widthEm: widthEm)
        func cam(_ at: Double) -> KineticCameraPose {
            camera.pose(t: at, start: newest.start, kind: newest.kind, intensity: newest.intensity, gain: cameraGain)
        }
        let camNow: KineticCameraPose = cam(t)
        let camBefore: KineticCameraPose = cam(t - exposure)

        var out: [KineticLayer] = []
        let first: Int = max(0, current - 2)
        for i in first...current {
            let m: LyricsWordModel = i == current ? newest : coordinator.model(i, words: words, widthEm: widthEm)
            if t - m.exitStart > WordScaleAnimator.exitDuration(m.exitMode, next: m.nextKind, speed: m.exitSpeed) { continue }
            let g: KineticGeometry = geometry(m, t: t, cam: camNow, size: size)
            if g.alpha < 0.004 { continue }
            let b: KineticGeometry = geometry(m, t: t - exposure, cam: camBefore, size: size)

            let gain: Double = blurGain * m.blurScale
            let smear: SIMD2<Float> = DirectionalMotionBlur.vector(now: CGPoint(x: g.cx, y: g.cy), before: CGPoint(x: b.cx, y: b.cy),
                                                                   em: g.em, gain: gain)
            let zoom: Float = ZoomBlurEffect.trail(emNow: g.em, emBefore: b.em, gain: gain)

            let main = KineticLayer(text: m.text, em: CGFloat(g.em), center: CGPoint(x: g.cx, y: g.cy), rotation: g.rot,
                                    alpha: Float(g.alpha), smear: smear, zoom: zoom)
            for e in GhostWordTransition.echoes(m, tau: g.tau, te: g.te) where e.alpha > 0.004 {
                var l: KineticLayer = main
                l.em = main.em * CGFloat(e.scale)
                l.center = CGPoint(x: main.center.x + CGFloat(e.offset.x) * main.em, y: main.center.y + CGFloat(e.offset.y) * main.em)
                l.alpha = main.alpha * Float(e.alpha)
                out.append(l)
            }
            out.append(main)
            if let s = SecondaryWordRenderer.layer(for: m, main: main) { out.append(s) }
        }
        return out
    }
}
