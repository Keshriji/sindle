// TidelineLyricsView.swift — Tideline
// Words riding a glowing waveform, coloured entirely from the album artwork.
// Drawn in one Canvas, redrawn every display frame; all motion is timestamp-based (60/120 Hz identical).
import SwiftUI

struct TidelineOptions {
    var typeScale: CGFloat = 1
    var fontDesign: Font.Design = .default
    var intensity: CGFloat = 1                 // overall glow strength
    var motionTrail = true                     // the soft echo the reference shows while words travel
    var ambientWash = true                     // faint album colour around the wave
}

struct TidelineLyricsView: View {
    @ObservedObject var controller: OrbitAnimationController
    let colors: AdaptiveLyricsColorEngine
    var options = TidelineOptions()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            Canvas { ctx, size in
                let pal = colors.palette(at: tl.date)
                let energy = colors.energy
                let t = tl.date.timeIntervalSinceReferenceDate
                let wave = LyricsWaveEngine(size: size)
                let layout = WaveWordPositionEngine(wave: wave, typeScale: options.typeScale)
                let lyrics = ActiveLyricsRenderer(words: AdaptiveLyricsGlowRenderer(fontDesign: options.fontDesign))

                let media = controller.time(at: tl.date)
                let words = controller.timeline.words
                let p = controller.timeline.progress(at: media)
                let poses = layout.poses(progress: p, words: words, time: t, energy: energy)

                if options.ambientWash { drawAmbient(&ctx, size, wave, pal) }
                SecondaryWaveRenderer().draw(engine: wave, t: t, energy: energy, palette: pal, intensity: options.intensity, in: &ctx)

                if options.motionTrail {
                    for (i, w) in [(1, 0.22), (2, 0.10)] as [(Int, CGFloat)] {
                        let pPrev = controller.timeline.progress(at: media - 0.014 * Double(i))
                        if abs(pPrev - p) > 0.004 {
                            lyrics.draw(layout.poses(progress: pPrev, words: words, time: t, energy: energy),
                                        height: size.height, palette: pal, intensity: options.intensity,
                                        alphaScale: w, glow: false, in: &ctx)
                        }
                    }
                }
                let beadX = poses.first(where: { abs($0.offset) < 0.5 })?.x ?? size.width / 2
                WaveLineRenderer().draw(engine: wave, t: t, energy: energy, palette: pal, beadX: beadX,
                                        intensity: options.intensity, in: &ctx)
                lyrics.draw(poses, height: size.height, palette: pal, intensity: options.intensity, in: &ctx)
            }
        }
    }

    private func drawAmbient(_ ctx: inout GraphicsContext, _ size: CGSize, _ wave: LyricsWaveEngine, _ pal: LyricsWaveColorPalette) {
        var c = ctx
        let rx = size.width * 0.55
        c.translateBy(x: size.width / 2, y: wave.centerY - size.height * 0.03)
        c.scaleBy(x: 1, y: size.height * 0.20 / rx)
        let g = Gradient(stops: [.init(color: pal.ambientColor.color.opacity(0.30 * Double(options.intensity)), location: 0),
                                 .init(color: pal.ambientColor.color.opacity(0.10 * Double(options.intensity)), location: 0.55),
                                 .init(color: pal.ambientColor.color.opacity(0), location: 1)])
        c.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2)),
               with: .radialGradient(g, center: .zero, startRadius: 0, endRadius: rx))
    }
}

/// The full style. It draws NO background, clock or notch: put Spindle's shared lyrics background in `background`.
struct TidelineStageView<Background: View>: View {
    @ObservedObject var controller: OrbitAnimationController
    let colors: AdaptiveLyricsColorEngine
    var options = TidelineOptions()
    @ViewBuilder var background: () -> Background

    var body: some View {
        ZStack {
            background()
            TidelineLyricsView(controller: controller, colors: colors, options: options)
        }
    }
}

extension TidelineStageView where Background == Color {
    init(controller: OrbitAnimationController, colors: AdaptiveLyricsColorEngine, options: TidelineOptions = TidelineOptions()) {
        self.init(controller: controller, colors: colors, options: options) { Color.clear }
    }
}

/// Registration info for your style picker.
enum TidelineStyle {
    static let id = "tideline"
    static let title = "Tideline"
    static let summary = "Tideline: the lyrics ride a flowing wave of light. The word being sung rises large above the line while the rest drift past, and the words and the wave are lit in the colours of the album artwork."
}
