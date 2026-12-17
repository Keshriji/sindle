import SwiftUI

/// A pane of "liquid glass" like the one Apple introduced in macOS 26: a see-through, lightly tinted slab that
/// bends the light at its edges. On macOS 26 with a new enough Xcode it uses the system effect itself; everywhere
/// else it is drawn from layers: blur, a grey veil, a sheen across the top, light gathering along the lower and right
/// edges, and a rim.
///
/// With `notchFade` on (the island hanging from the notch) the pane is near-black at the top, where it joins the notch and
/// the menu bar, and clears downwards into frosted, slightly desaturated glass with a bright rim along its lower and right
/// edges. That is how the reference looks. With it off the pane is one even tint, with a rim bright on the upper left and
/// lower right.
/// The edge layers of rdev/liquid-glass-react (https://github.com/rdev/liquid-glass-react), drawn natively.
///
/// That library builds Apple's glass in a browser from an SVG displacement filter plus these edge layers, and the filter
/// has no counterpart in SwiftUI (nothing here can bend the pixels behind a view), so the bending itself comes from the
/// system glass on macOS 26 and from the blur and sheen elsewhere. What is ported is its recipe for the edge: two 1.5pt
/// rings painted with a 135 degree gradient that is clear at both ends and brightest about two thirds of the way across
/// (one screened at 20%, one overlaid), the 0.5pt white hairline and soft inner top light that sit in the ring, and the
/// fringe of red and blue that chromatic aberration leaves along the rim (aberrationIntensity 2).
struct LiquidGlassRings<S: InsettableShape>: View {
    let shape: S
    /// 0 off ... 1 as in the library; scales every layer.
    var strength: Double = 1

    private func ring(_ a: Double, _ b: Double) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: .white.opacity(0.0), location: 0.0),
            .init(color: .white.opacity(a), location: 0.33),
            .init(color: .white.opacity(b), location: 0.66),
            .init(color: .white.opacity(0.0), location: 1.0)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        ZStack {
            // aberration: the red and blue channels sit a hair apart along the rim
            shape.strokeBorder(Color(red: 1.0, green: 0.25, blue: 0.2).opacity(0.22 * strength), lineWidth: 1.0)
                .offset(x: -0.7, y: -0.7)
                .blendMode(.plusLighter)
            shape.strokeBorder(Color(red: 0.2, green: 0.55, blue: 1.0).opacity(0.22 * strength), lineWidth: 1.0)
                .offset(x: 0.7, y: 0.7)
                .blendMode(.plusLighter)
            // the two gradient rings
            shape.strokeBorder(ring(0.12, 0.40), lineWidth: 1.5)
                .opacity(0.2 * strength * 4)           // the library's 20% layer, lifted: SwiftUI's screen over a dark pane is fainter
                .blendMode(.screen)
            shape.strokeBorder(ring(0.32, 0.60), lineWidth: 1.5)
                .opacity(strength)
                .blendMode(.overlay)
            // inset hairline and soft light along the top
            shape.strokeBorder(Color.white.opacity(0.5 * strength), lineWidth: 0.5)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.25 * strength), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4)),
                               lineWidth: 2)
                .blur(radius: 1.2)
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

struct LiquidGlassBackground<S: InsettableShape>: View {
    let shape: S
    /// 0 Light, 1 Medium, 2 Heavy, 3 Solid (Settings > Island > Look > Frost).
    var frost: Int = 0
    var darkness: Double = 0.25          // 0 clear ... 0.8 almost black
    var tint: Color = .white
    /// Black at the top, clearing downwards (see above).
    var notchFade: Bool = false
    var interactive: Bool = false
    /// Apple's fully see-through glass: no frost, no grey veil, no darkening. Only the bent light at the rim shows,
    /// so the wallpaper (or the lyric backdrop) is seen through the card exactly as it is.
    var transparent: Bool = false

    /// How much of the backdrop is blurred, and how dark the pane is, per frost level. Each step is clearly different.
    private var level: Int { min(max(frost, 0), 3) }
    private var material: Material { [Material.ultraThinMaterial, .thinMaterial, .regularMaterial, .ultraThickMaterial][level] }
    private var shade: Double {
        let base: Double = min(0.92, darkness * [0.7, 1.0, 1.25, 0.0][level] + [0.0, 0.08, 0.2, 0.0][level])
        return notchFade ? base * 0.35 : base                    // the fade supplies the darkness
    }

    private let ink = Color(red: 0.024, green: 0.031, blue: 0.05)

    var body: some View {
        if transparent {
            clearPane
        } else if level == 3 {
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

    @ViewBuilder private var clearPane: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.clear
                .clipShape(shape)
                .glassEffect(.clear.interactive(interactive), in: shape)
                .overlay(shape.strokeBorder(rim, lineWidth: 0.8))
                .overlay(LiquidGlassRings(shape: shape, strength: 0.7))
        } else {
            clearLayered
        }
        #else
        clearLayered
        #endif
    }

    /// No material at all: the backdrop is not blurred or tinted. A breath of white and the rim say "glass".
    private var clearLayered: some View {
        ZStack {
            shape.fill(Color.white.opacity(0.035))
            shape.fill(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.02), .clear],
                                      startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.55)))
                .blendMode(.plusLighter)
            shape.strokeBorder(rim, lineWidth: 0.9)
            LiquidGlassRings(shape: shape, strength: 0.7)
        }
        .compositingGroup()
        .environment(\.colorScheme, .dark)
    }

    /// Near-black where the pane meets the notch, clearing to a faint veil by the bottom.
    private var fade: some View {
        shape.fill(LinearGradient(stops: [
            .init(color: ink.opacity(0.98), location: 0),
            .init(color: ink.opacity(0.90), location: 0.42),
            .init(color: ink.opacity(0.12), location: 0.85),
            .init(color: ink.opacity(0.10), location: 1)
        ], startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private var glass: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            ZStack {
                if level >= 1 { shape.fill(material) }                       // extra blur under the system glass
                Color.black.opacity(shade * 0.7)
            }
            .clipShape(shape)
            .glassEffect(level == 0 ? .clear.tint(tint.opacity(0.08)).interactive(interactive) : .regular.tint(tint.opacity(0.10)).interactive(interactive), in: shape)
            .overlay { if notchFade { fade.allowsHitTesting(false) } }
            .overlay(shape.strokeBorder(rim, lineWidth: notchFade ? 1.3 : 0.8))
            .overlay(LiquidGlassRings(shape: shape, strength: notchFade ? 0.6 : 1))
        } else {
            layered
        }
        #else
        layered
        #endif
    }

    private var rim: LinearGradient {
        if notchFade {
            // faint at the top, bright along the bottom, and up the right-hand edge as it nears the corner
            return LinearGradient(stops: [
                .init(color: .white.opacity(0.06), location: 0),
                .init(color: .white.opacity(0.16), location: 0.45),
                .init(color: .white.opacity(0.62), location: 0.8),
                .init(color: .white.opacity(0.95), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.08), .white.opacity(0.4)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var layered: some View {
        ZStack {
            shape.fill(material)
            // the grey veil: what makes it frosted rather than just blurred, and takes the colour down a little
            shape.fill(Color(red: 0.47, green: 0.49, blue: 0.54).opacity(notchFade ? 0.26 : 0.0))
            shape.fill(tint.opacity(0.08))
            shape.fill(Color.black.opacity(shade))
            if notchFade { fade }
            // the sheen: light skimming across the upper left
            shape.fill(LinearGradient(colors: [.white.opacity(notchFade ? 0.12 : 0.26), .white.opacity(0.05), .clear],
                                      startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.55)))
                .blendMode(.plusLighter)
            // light gathering just inside the lower edge, the way a thick pane bends it
            shape.strokeBorder(LinearGradient(colors: [.clear, .white.opacity(notchFade ? 0.28 : 0.20)],
                                              startPoint: UnitPoint(x: 0.5, y: 0.55), endPoint: .bottom),
                               lineWidth: notchFade ? 9 : 7)
                .blur(radius: notchFade ? 6 : 5)
                .clipShape(shape)
            if notchFade {
                // and down the right-hand edge
                shape.strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.20)],
                                                  startPoint: UnitPoint(x: 0.6, y: 0.5), endPoint: .trailing), lineWidth: 8)
                    .blur(radius: 6)
                    .clipShape(shape)
            }
            shape.strokeBorder(rim, lineWidth: notchFade ? 1.4 : 1)
            shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 3).blur(radius: 1.5).clipShape(shape)
            LiquidGlassRings(shape: shape, strength: notchFade ? 0.6 : 1)
        }
        .compositingGroup()
        .environment(\.colorScheme, .dark)
    }
}
