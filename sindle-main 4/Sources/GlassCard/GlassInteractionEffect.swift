// GlassInteractionEffect.swift — Glass card experience
// A restrained response to a click: a soft light ripple spreading from the exact click point, a brief
// brightening of the glass, and a short spring squeeze that settles back. `expressive` is used for the main
// card activation (a slightly deeper squeeze and a wider ripple).
import SwiftUI

struct GlassInteractionEffect: ViewModifier {
    var cornerRadius: CGFloat
    var glow: Color = .white            // tinted a little by the album palette
    var expressive = false

    private struct Ripple: Identifiable { let id = UUID(); let at: CGPoint; let start: Date }
    @State private var ripples: [Ripple] = []
    @State private var press: CGFloat = 1
    @State private var flash: CGFloat = 0

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .scaleEffect(press)
            .overlay {
                ZStack {
                    shape.fill(Color.white.opacity(0.10 * flash))                    // the glass brightens
                    if !ripples.isEmpty {
                        TimelineView(.animation) { tl in
                            Canvas { ctx, size in
                                for r in ripples {
                                    let u = min(1, tl.date.timeIntervalSince(r.start) / (expressive ? 0.95 : 0.75))
                                    let e = 1 - pow(1 - u, 3)
                                    let radius = (6 + max(size.width, size.height) * (expressive ? 1.0 : 0.75) * e)
                                    let a = pow(1 - u, 1.6)
                                    let rect = CGRect(x: r.at.x - radius, y: r.at.y - radius, width: radius * 2, height: radius * 2)
                                    let g = Gradient(colors: [glow.opacity(0.30 * a), glow.opacity(0.10 * a), .clear])
                                    ctx.fill(Path(ellipseIn: rect), with: .radialGradient(g, center: r.at, startRadius: 0, endRadius: radius))
                                    ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.35 * a)), lineWidth: 1)
                                }
                            }
                        }
                    }
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { fire(at: $0.location) })
    }

    private func fire(at p: CGPoint) {
        let now = Date()
        ripples.removeAll { now.timeIntervalSince($0.start) > 1.1 }
        ripples.append(Ripple(at: p, start: now))
        withAnimation(.spring(response: 0.16, dampingFraction: 0.6)) { press = expressive ? 0.955 : 0.985; flash = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.58)) { press = 1 }
            withAnimation(.easeOut(duration: 0.45)) { flash = 0 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { ripples.removeAll { Date().timeIntervalSince($0.start) > 1.1 } }
    }
}

extension View {
    func glassInteraction(cornerRadius: CGFloat, glow: Color = .white, expressive: Bool = false) -> some View {
        modifier(GlassInteractionEffect(cornerRadius: cornerRadius, glow: glow, expressive: expressive))
    }
}
