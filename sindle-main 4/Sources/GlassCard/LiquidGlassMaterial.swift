// LiquidGlassMaterial.swift — Glass card experience
// Clear, light-catching glass: a thin system blur, a faint top-to-bottom sheen, soft inner reflections along
// the edge, a specular catch-light in the top-left, a fine rim brighter at the corners, and a soft shadow.
// It stays neutral: the colour you see is the wallpaper behind it.
import SwiftUI

struct LiquidGlassMaterial: ViewModifier {
    var cornerRadius: CGFloat
    /// Opt in to the system's own glass on macOS 26+ (Xcode 26). The layered material below is the default
    /// because it reproduces the reference everywhere.
    var preferSystemGlass = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if preferSystemGlass, #available(macOS 26.0, *) {
            content.glassEffect(.clear, in: shape)
        } else {
            layered(content, shape)
        }
        #else
        layered(content, shape)
        #endif
    }

    private func layered(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)                                         // gentle blur of what's behind
                    shape.fill(Color.black.opacity(0.07))                                   // keeps white text legible on bright wallpapers
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)],
                                              startPoint: .top, endPoint: .bottom))         // faint inner gradient
                    shape.stroke(Color.white.opacity(0.28), lineWidth: 5)                   // soft inner reflection along the edge
                        .blur(radius: 5).clipShape(shape)
                    shape.fill(RadialGradient(colors: [Color.white.opacity(0.30), .clear],  // specular catch-light
                                              center: .topLeading, startRadius: 0, endRadius: cornerRadius * 7))
                        .blendMode(.plusLighter).opacity(0.55)
                    shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.85), location: 0),
                                                              .init(color: .white.opacity(0.18), location: 0.35),
                                                              .init(color: .white.opacity(0.10), location: 0.65),
                                                              .init(color: .white.opacity(0.55), location: 1)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing),
                                       lineWidth: 1)                                        // fine light-catching rim
                }
                .shadow(color: .black.opacity(0.22), radius: cornerRadius * 0.9, x: 0, y: cornerRadius * 0.4)
            }
            .clipShape(shape)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat, preferSystemGlass: Bool = false) -> some View {
        modifier(LiquidGlassMaterial(cornerRadius: cornerRadius, preferSystemGlass: preferSystemGlass))
    }
}
