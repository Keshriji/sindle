// LyricsDisplayBorder.swift — Orbit lyric style
import SwiftUI

/// Rounded rectangle with a small rounded notch cut into the top edge.
struct OrbitNotchedFrameShape: Shape {
    var corner: CGFloat = 26
    var notchWidth: CGFloat = 190
    var notchDepth: CGFloat = 28
    var notchRadius: CGFloat = 9

    func path(in r: CGRect) -> Path {
        var p = Path()
        let nl = r.midX - notchWidth / 2, nr = r.midX + notchWidth / 2
        let top = r.minY, nb = r.minY + notchDepth, q = notchRadius
        p.move(to: CGPoint(x: r.minX + corner, y: top))
        p.addLine(to: CGPoint(x: nl - q, y: top))
        p.addQuadCurve(to: CGPoint(x: nl, y: top + q), control: CGPoint(x: nl, y: top))
        p.addLine(to: CGPoint(x: nl, y: nb - q))
        p.addQuadCurve(to: CGPoint(x: nl + q, y: nb), control: CGPoint(x: nl, y: nb))
        p.addLine(to: CGPoint(x: nr - q, y: nb))
        p.addQuadCurve(to: CGPoint(x: nr, y: nb - q), control: CGPoint(x: nr, y: nb))
        p.addLine(to: CGPoint(x: nr, y: top + q))
        p.addQuadCurve(to: CGPoint(x: nr + q, y: top), control: CGPoint(x: nr, y: top))
        p.addLine(to: CGPoint(x: r.maxX - corner, y: top))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: top), tangent2End: CGPoint(x: r.maxX, y: top + corner), radius: corner)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - corner))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - corner, y: r.maxY), radius: corner)
        p.addLine(to: CGPoint(x: r.minX + corner, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - corner), radius: corner)
        p.addLine(to: CGPoint(x: r.minX, y: top + corner))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: top), tangent2End: CGPoint(x: r.minX + corner, y: top), radius: corner)
        p.closeSubpath()
        return p
    }
}

/// A thin lavender-white outline with a soft glow whose bright patch drifts slowly round the screen.
struct LyricsDisplayBorder: View {
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height, w = geo.size.width
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 24) / 24 * 360
                let shape = OrbitNotchedFrameShape(corner: h * 0.03, notchWidth: w * 0.18,
                                                   notchDepth: h * 0.038, notchRadius: h * 0.012)
                let lav = Color(red: 0.91, green: 0.86, blue: 0.96)
                let grad = AngularGradient(colors: [lav.opacity(0.95), lav.opacity(0.30), lav.opacity(0.75),
                                                    lav.opacity(0.20), lav.opacity(0.95)],
                                           center: .center, angle: .degrees(phase))
                ZStack {
                    shape.stroke(grad, lineWidth: 5).blur(radius: 7).opacity(0.45)
                    shape.stroke(grad, lineWidth: 1.5)
                }
                .padding(h * 0.008)
            }
        }
        .allowsHitTesting(false)
    }
}
