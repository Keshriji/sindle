import SwiftUI

// SpiralDisplayFrame: the display frame around the stage. A thin rounded outline, a soft warm-white to pink glow along
// it that is stronger down the left side and along the bottom, and small highlights at the corners.

struct SpiralDisplayFrame: View {
    let size: CGSize

    private var warm: Color { Color(red: 1.0, green: 0.93, blue: 0.95) }
    private var pink: Color { Color(red: 1.0, green: 0.62, blue: 0.80) }

    var body: some View {
        let inset: CGFloat = max(size.height * 0.006, 3)
        let shape = RoundedRectangle(cornerRadius: size.height * 0.022, style: .continuous)
        let line: CGFloat = max(size.height * 0.0016, 1.2)

        // brighter along the left and the bottom, as in the reference
        let ramp = LinearGradient(stops: [
            .init(color: warm.opacity(0.55), location: 0.0),
            .init(color: pink.opacity(0.80), location: 0.45),
            .init(color: warm.opacity(0.95), location: 1.0)
        ], startPoint: .topTrailing, endPoint: .bottomLeading)

        ZStack {
            shape.stroke(pink.opacity(0.35), lineWidth: line * 6).blur(radius: line * 7)
            shape.stroke(ramp, lineWidth: line * 2.4).blur(radius: line * 1.8).opacity(0.75)
            shape.stroke(ramp, lineWidth: line)
            corners(inset: inset)
        }
        .padding(inset)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// Small bright flecks where the outline turns the corners.
    private func corners(inset: CGFloat) -> some View {
        let d: CGFloat = max(size.height * 0.012, 6)
        return ZStack {
            ForEach(0..<4, id: \.self) { i in
                Circle()
                    .fill(RadialGradient(colors: [Color.white.opacity(i == 2 || i == 3 ? 0.85 : 0.55), .clear],
                                         center: .center, startRadius: 0, endRadius: d))
                    .frame(width: d * 2, height: d * 2)
                    .position(corner(i, inset: inset))
            }
        }
    }

    private func corner(_ i: Int, inset: CGFloat) -> CGPoint {
        let w: CGFloat = size.width - 2 * inset
        let h: CGFloat = size.height - 2 * inset
        let r: CGFloat = size.height * 0.022 * 0.3
        switch i {
        case 0: return CGPoint(x: r, y: r)
        case 1: return CGPoint(x: w - r, y: r)
        case 2: return CGPoint(x: r, y: h - r)
        default: return CGPoint(x: w - r, y: h - r)
        }
    }
}
