// AlbumArtworkView.swift — Glass card experience
// One view for both looks in the reference: a record with the album art as its label, which grows into the
// large square artwork. `morph` 0 = record, 1 = large square. It is Animatable, so a spring on `morph`
// interpolates the size, the corner radius (circle → rounded square) and the record fading away, with the
// artwork kept sharp throughout (it is always drawn at its final resolution, only scaled by layout).
import SwiftUI

struct AlbumArtworkView: View, Animatable {
    var artwork: NSImage?
    var artworkURL: URL?
    var trackID: String
    var morph: CGFloat
    var spin: Double                // radians, from the shared spinner
    var side: CGFloat               // the large square's side
    var disc: CGFloat               // the record's diameter

    var animatableData: CGFloat { get { morph } set { morph = newValue } }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    var body: some View {
        let labelD = disc * 0.37
        let artSize = lerp(labelD, side, morph)
        let radius = lerp(labelD / 2, side * 0.085, morph)
        let discFade = 1 - min(1, morph / 0.5)
        ZStack {
            VinylDisc(diameter: disc)
                .opacity(Double(discFade))
                .scaleEffect(lerp(1, 1.3, morph))
            ZStack {
                if let artwork {
                    Image(nsImage: artwork).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                        .id(trackID)
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))   // new track: crossfade + gentle scale-in
                } else {
                    AsyncImage(url: artworkURL) { phase in
                        switch phase {
                        case .success(let image): image.resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                        default: Rectangle().fill(Color.white.opacity(0.18))
                        }
                    }
                }
            }
            .frame(width: artSize, height: artSize)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .rotationEffect(.radians(spin * Double(1 - morph)))
            .shadow(color: .black.opacity(0.28 * Double(morph)), radius: 26 * morph, y: 14 * morph)
            .animation(.easeInOut(duration: 0.55), value: trackID)
        }
        .frame(width: max(side, disc), height: max(side, disc))
    }
}

/// A black record: fine grooves, two soft fixed highlights, and a hole in the middle.
struct VinylDisc: View {
    var diameter: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.16), Color(white: 0.05)], center: .center,
                                         startRadius: 0, endRadius: diameter / 2))
            ForEach(0..<16, id: \.self) { i in
                let d = diameter * (0.46 + 0.0295 * 2 * CGFloat(i))        // ring diameters from the label edge to the rim
                Circle().stroke(Color.white.opacity(i % 3 == 0 ? 0.055 : 0.028), lineWidth: 0.6).frame(width: d, height: d)
            }
            Circle().fill(AngularGradient(stops: [.init(color: .white.opacity(0.0), location: 0.00),
                                                  .init(color: .white.opacity(0.12), location: 0.10),
                                                  .init(color: .white.opacity(0.0), location: 0.25),
                                                  .init(color: .white.opacity(0.0), location: 0.60),
                                                  .init(color: .white.opacity(0.10), location: 0.72),
                                                  .init(color: .white.opacity(0.0), location: 0.85)],
                                          center: .center, angle: .degrees(-30)))
                .blendMode(.plusLighter)
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 0.8)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(0.35), radius: diameter * 0.08, y: diameter * 0.04)
    }
}

/// Keeps the record's angle between frames so pausing stops it where it is and resuming never jumps.
final class VinylSpinner {
    private var angle = 0.0
    private var last: Date?
    var secondsPerTurn = 3.2
    func advance(to date: Date, playing: Bool) -> Double {
        defer { last = date }
        guard playing, let last else { return angle }
        let dt = min(0.1, max(0, date.timeIntervalSince(last)))
        angle += dt * 2 * .pi / secondsPerTurn
        return angle
    }
}
