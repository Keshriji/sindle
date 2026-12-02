import SwiftUI

/// A pane of "liquid glass" like the one Apple introduced in macOS 26: a see-through, lightly tinted slab that
/// bends the light at its edges. On macOS 26 with a new enough Xcode it uses the system effect itself; everywhere
/// else it is drawn from layers: blur, tint, a sheen across the top, light gathering along the lower edge, and a rim
/// that is bright on the upper left and lower right and faint between.
struct LiquidGlassBackground<S: InsettableShape>: View {
    let shape: S
    var material: Material = .ultraThinMaterial
    var darkness: Double = 0.25          // 0 clear ... 0.8 almost black
    var tint: Color = .white

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.black.opacity(darkness * 0.55)
                .glassEffect(.regular.tint(tint.opacity(0.10)), in: shape)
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
            shape.fill(Color.black.opacity(darkness))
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
