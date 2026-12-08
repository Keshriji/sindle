import SwiftUI

/// A pane of "liquid glass" like the one Apple introduced in macOS 26: a see-through, lightly tinted slab that
/// bends the light at its edges. On macOS 26 with a new enough Xcode it uses the system effect itself; everywhere
/// else it is drawn from layers: blur, tint, a sheen across the top, light gathering along the lower edge, and a rim
/// that is bright on the upper left and lower right and faint between.
struct LiquidGlassBackground<S: InsettableShape>: View {
    let shape: S
    /// 0 Light, 1 Medium, 2 Heavy, 3 Solid (Settings > Island > Look > Frost).
    var frost: Int = 0
    var darkness: Double = 0.25          // 0 clear ... 0.8 almost black
    var tint: Color = .white

    /// How much of the backdrop is blurred, and how dark the pane is, per frost level. Each step is clearly different.
    private var level: Int { min(max(frost, 0), 3) }
    private var material: Material { [Material.ultraThinMaterial, .thinMaterial, .regularMaterial, .ultraThickMaterial][level] }
    private var shade: Double { min(0.92, darkness * [0.7, 1.0, 1.25, 0.0][level] + [0.0, 0.08, 0.2, 0.0][level]) }

    var body: some View {
        if level == 3 {
            // Solid: an opaque dark card that still has the glass rim and sheen.
            ZStack {
                shape.fill(Color(white: 0.07))
                shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear], startPoint: .top, endPoint: .center))
                shape.strokeBorder(rim, lineWidth: 1)
            }
        } else {
            glass
        }
    }

    @ViewBuilder private var glass: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            ZStack {
                if level >= 1 { shape.fill(material) }                       // extra blur under the system glass
                Color.black.opacity(shade * 0.7)
            }
            .clipShape(shape)
            .glassEffect(level == 0 ? .clear.tint(tint.opacity(0.08)) : .regular.tint(tint.opacity(0.10)), in: shape)
            .overlay(shape.strokeBorder(rim, lineWidth: 0.8))
        } else {
            layered
        }
        #else
        layered
        #endif
    }

    private var rim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.08), .white.opacity(0.4)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var layered: some View {
        ZStack {
            shape.fill(material)
            shape.fill(tint.opacity(0.08))
            shape.fill(Color.black.opacity(shade))
            // the sheen: light skimming across the upper left
            shape.fill(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.05), .clear],
                                      startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.55)))
                .blendMode(.plusLighter)
            // light gathering just inside the lower edge, the way a thick pane bends it
            shape.strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.20)], startPoint: UnitPoint(x: 0.5, y: 0.55), endPoint: .bottom),
                               lineWidth: 7)
                .blur(radius: 5)
                .clipShape(shape)
            shape.strokeBorder(rim, lineWidth: 1)
            shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 3).blur(radius: 1.5).clipShape(shape)
        }
        .compositingGroup()
        .environment(\.colorScheme, .dark)
    }
}
