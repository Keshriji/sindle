import Foundation
import CoreGraphics

// TypographyTransformEngine: turns "what time is it, and which word is current" into the list of layers to draw. It
// combines the scale, position, camera, ghost and blur parts. It keeps no state: every layer is a function of the
// time, so pausing freezes the picture, a seek lands on the right frame at once, and nothing is replayed.
//
// At any moment up to four things can be on screen: the word being sung, the word before it still flying out, the next
// word waiting as a small preview on top of the current one, and a ghost or two.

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
    var exposure: Double = 0.04

    /// The settled font size of a word: about a fifth of the stage height, reduced so a long word fits.
    func baseEm(_ m: LyricsWordModel, size: CGSize) -> Double {
        let byHeight: Double = 0.205 * Double(size.height)
        let fit: Double = 0.84 * Double(size.width) / (max(Double(m.widthEm), 0.3) * 1.30)
        // a very narrow word ("I") is set larger, as in the reference, where it reads as a tall bar
        let narrow: Double = 1 + 0.28 * (1 - WordScaleAnimator.smooth((Double(m.widthEm) - 0.35) / 0.25))
        return min(byHeight * narrow, fit)
    }

    private func geometry(_ m: LyricsWordModel, t: Double, cam: KineticCameraPose, size: CGSize) -> KineticGeometry {
        let tau: Double = t - m.start                                   // negative while the word waits as a preview
        let dwell: Double = max(m.exitStart - m.start, 0)
        var scale: Double = WordScaleAnimator.entry(m.kind, tau: tau, q: m.speed, lifted: m.liftEm > 0)
            * WordScaleAnimator.push(min(max(tau, 0), dwell))
        var alpha: Double = WordScaleAnimator.entryAlpha(m, t: t)
        let off: CGPoint = WordPositionAnimator.entryOffset(m, tau: tau)
        var te: Double? = nil
        if t > m.exitStart {
            let e: Double = t - m.exitStart
            te = e
            let ex = WordScaleAnimator.exit(m.exitMode, te: e, q: m.exitSpeed)
            scale *= ex.scale
            alpha *= ex.alpha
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

    /// How far a preview that waits in a letter's counter is still from the centre, in points. It stays where the word
    /// before it was while that word flies out, and slides to the centre as the preview grows.
    private func anchorShift(_ m: LyricsWordModel, t: Double, words: [ChromeWord], cam: KineticCameraPose, size: CGSize,
                             widthEm: (String) -> CGFloat) -> CGPoint {
        guard let a = m.anchorEm, m.index > 0 else { return .zero }
        let prev: LyricsWordModel = coordinator.model(m.index - 1, words: words, widthEm: widthEm)
        let pg: KineticGeometry = geometry(prev, t: min(t, prev.exitStart), cam: cam, size: size)
        let tau: Double = t - m.start
        let s: Double = WordScaleAnimator.entry(m.kind, tau: tau, q: m.speed)
        let blend: Double = min(max((s - WordScaleAnimator.previewScale) / (1 - WordScaleAnimator.previewScale), 0), 1)
        let remain: Double = pow(1 - blend, 1.3)
        return CGPoint(x: (pg.cx - Double(size.width) / 2 + Double(a.x) * pg.em) * remain,
                       y: (pg.cy - Double(size.height) / 2 + Double(a.y) * pg.em) * remain)
    }

    /// Everything to draw at time `t`, oldest first, the newest word (and the preview of the next) on top.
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
        let last: Int = min(words.count - 1, current + 1)               // the next word may be waiting as a preview
        for i in first...last {
            let m: LyricsWordModel = i == current ? newest : coordinator.model(i, words: words, widthEm: widthEm)
            if i > current && t < m.previewStart { continue }
            if t - m.exitStart > WordScaleAnimator.exitDuration(m.exitMode, speed: m.exitSpeed) { continue }
            var g: KineticGeometry = geometry(m, t: t, cam: camNow, size: size)
            if g.alpha < 0.004 { continue }
            var b: KineticGeometry = geometry(m, t: t - exposure, cam: camBefore, size: size)
            if m.anchorEm != nil {
                let sn: CGPoint = anchorShift(m, t: t, words: words, cam: camNow, size: size, widthEm: widthEm)
                let sb: CGPoint = anchorShift(m, t: t - exposure, words: words, cam: camBefore, size: size, widthEm: widthEm)
                g.cx += Double(sn.x); g.cy += Double(sn.y)
                b.cx += Double(sb.x); b.cy += Double(sb.y)
            }

            // the flying word smears; a word growing into focus hardly at all (it shows a ghost instead)
            let gain: Double = blurGain * (g.te == nil ? 0.3 : 0.8)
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
