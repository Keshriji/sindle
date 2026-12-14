// AlbumAmbientLightingView.swift — Orbit glow
// A large, very soft wash of the album colour around the lyrics, over the dark navy ground.
import SwiftUI

struct AlbumAmbientLightingView: View {
    let glow: AdaptiveLyricsGlowEngine

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            Canvas { ctx, size in
                let gf = glow.frame(at: tl.date)
                guard gf.mode != .off, gf.ambient else { return }
                let pal = gf.palette
                let strength = Double(gf.strength) * (1 + 0.25 * Double(gf.pulse))

                func wash(_ rgb: OrbitRGB, center: CGPoint, rx: CGFloat, ry: CGFloat, opacity: Double) {
                    var c = ctx
                    c.translateBy(x: center.x, y: center.y)
                    c.scaleBy(x: 1, y: ry / rx)                       // stretch the circle into a wide oval
                    let rect = CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2)
                    let g = Gradient(stops: [.init(color: rgb.color.opacity(opacity), location: 0),
                                             .init(color: rgb.color.opacity(opacity * 0.35), location: 0.55),
                                             .init(color: rgb.color.opacity(0), location: 1)])
                    c.fill(Path(ellipseIn: rect), with: .radialGradient(g, center: .zero, startRadius: 0, endRadius: rx))
                }
                wash(pal.ambientTintColor, center: CGPoint(x: size.width * 0.5, y: size.height * 0.54),
                     rx: size.width * 0.52, ry: size.height * 0.40, opacity: 0.30 * strength)
                wash(pal.secondaryGlowColor, center: CGPoint(x: size.width * 0.62, y: size.height * 0.60),
                     rx: size.width * 0.34, ry: size.height * 0.26, opacity: 0.05 * strength)
            }
        }
        .allowsHitTesting(false)
    }
}
