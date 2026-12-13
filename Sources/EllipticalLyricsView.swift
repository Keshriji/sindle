// EllipticalLyricsView.swift — Orbit lyric style
import SwiftUI

struct OrbitStyleOptions {
    var ratio: CGFloat = 2.9                 // width : height of the word path
    var widthFraction: CGFloat = 0.30        // half-width of the word path / view width
    var typeScale: CGFloat = 1               // 1 = reference size; ~0.5 gives the 42–54 pt-at-1080p spec sizes
    var fontDesign: Font.Design = .default   // .rounded for SF Pro Rounded
    var showRings = true
    var motionTrail = true                   // the soft echo the reference shows while words travel
    var glow = true
}

/// The words, riding the ellipse. Draws into one Canvas, redrawn every display frame.
struct EllipticalLyricsView: View {
    @ObservedObject var controller: OrbitAnimationController
    var options = OrbitStyleOptions()
    var glow: AdaptiveLyricsGlowEngine? = nil

    var body: some View {
        let playing = controller.isPlaying()
        LockTimeline(every: playing ? 1.0 / 30.0 : 1.0) { tick in
            Canvas { ctx, size in
                let g = OrbitGeometry(size: size, ratio: options.ratio, widthFraction: options.widthFraction)
                if options.showRings { drawRings(&ctx, g) }

                let t = controller.time(at: tick.date)
                let words = controller.timeline.words
                let p = controller.timeline.progress(at: t)
                let engine = EllipticalOrbitEngine(geometry: g, typeScale: options.typeScale)
                let renderer = OrbitWordRenderer(fontDesign: options.fontDesign, glow: options.glow)
                let gf = glow?.frame(at: tick.date)

                // Echo: the same words a frame or two earlier, only while something is moving.
                if options.motionTrail {
                    for (i, w) in [(1, 0.22), (2, 0.10)] as [(Int, CGFloat)] {
                        let pPrev = controller.timeline.progress(at: t - 0.014 * Double(i))
                        if abs(pPrev - p) > 0.004 {
                            for pose in engine.poses(progress: pPrev, words: words) {
                                renderer.draw(pose, height: size.height, alphaScale: w, glowFrame: gf, in: &ctx)
                            }
                        }
                    }
                }
                // Draw far-to-near so the word being sung is always on top.
                for pose in engine.poses(progress: p, words: words).sorted(by: { $0.focus < $1.focus }) {
                    renderer.draw(pose, height: size.height, glowFrame: gf, in: &ctx)
                }
            }
        }
        .id(playing)
    }

    private func drawRings(_ ctx: inout GraphicsContext, _ g: OrbitGeometry) {
        let rings: [(CGFloat, CGFloat, Double)] = [(1.32, 1.85, 0.16), (1.78, 2.70, 0.09)]
        for (sx, sy, a) in rings {
            ctx.stroke(Path(ellipseIn: g.ringRect(scaleX: sx, scaleY: sy)),
                       with: .color(Color(red: 0.55, green: 0.60, blue: 0.78).opacity(a)), lineWidth: 1)
        }
    }
}
