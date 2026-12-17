// LyricConstellationView.swift — Polaris
// The selectable style. Transparent: no background, frame, notch, clock, date or controls.
import SwiftUI

struct PolarisOptions {
    var typeScale: CGFloat = 1
    var fontDesign: Font.Design = .default     // the reference is SF Pro Bold; .rounded for SF Pro Rounded
    var glow = true
}

struct LyricConstellationView: View {
    @ObservedObject var controller: OrbitAnimationController
    let colors: ConstellationColorEngine
    var options = PolarisOptions()
    @State private var animator = LyricConstellationAnimator()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { tl in
            Canvas { ctx, size in
                animator.typeScale = options.typeScale
                let pal = colors.palette(at: tl.date)
                let frame = animator.frame(controller: controller, at: tl.date, size: size)
                let pulse = NodePulseRenderer()
                pulse.drawEdges(frame.edges, palette: pal, height: size.height, in: &ctx)
                pulse.drawNodes(frame.nodes, palette: pal, height: size.height, in: &ctx)
                pulse.drawMarkers(frame.nodes, palette: pal, height: size.height,
                                  time: tl.date.timeIntervalSinceReferenceDate, in: &ctx)
                ActiveLyricRenderer(fontDesign: options.fontDesign, glow: options.glow)
                    .draw(frame.labels, palette: pal, height: size.height, in: &ctx)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Registration info for your style picker (replaces the old Constellation entry).
enum PolarisStyle {
    static let id = "polaris"
    static let title = "Polaris"
    static let summary = "Polaris: every word becomes a point in a thin, angular star-map. Lines join the words as they are sung, a ring marks the one being sung, and it glows large beside its star in the colours of the album artwork."
}
