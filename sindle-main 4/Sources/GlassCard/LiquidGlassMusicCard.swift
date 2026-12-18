// LiquidGlassMusicCard.swift — Glass card experience
// The compact card: thumbnail, title and artist, progress with times, and the controls — on real glass.
// Everything reads the live MusicNowPlaying model and drives the real player.
import SwiftUI

struct LiquidGlassMusicCard: View {
    @ObservedObject var now: MusicNowPlaying
    var unit: CGFloat                       // container height
    var glow: AdaptiveGlowRenderer
    var onActivateLyrics: () -> Void        // tapping the thumbnail / title area

    static func size(_ u: CGFloat) -> CGSize { CGSize(width: u * 0.46, height: u * 0.19) }

    var body: some View {
        let s = Self.size(unit)
        let pad = unit * 0.016
        let radius = unit * 0.042
        VStack(spacing: unit * 0.008) {
            // Info row: the interactive area that opens the lyrics
            HStack(spacing: unit * 0.012) {
                Group {
                    if let art = now.artwork {
                        Image(nsImage: art).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    } else {
                        AsyncImage(url: now.artworkURL) { phase in
                            switch phase {
                            case .success(let image): image.resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                            default: Rectangle().fill(Color.white.opacity(0.2))
                            }
                        }
                    }
                }
                .frame(width: unit * 0.056, height: unit * 0.056)
                .clipShape(RoundedRectangle(cornerRadius: unit * 0.011, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 3, y: 1)

                VStack(alignment: .leading, spacing: unit * 0.001) {
                    Text(now.title).font(.system(size: unit * 0.0235, weight: .bold)).lineLimit(1)
                        .foregroundColor(.white)
                    Text(now.artist).font(.system(size: unit * 0.0205, weight: .medium)).lineLimit(1)
                        .foregroundColor(Color.white.opacity(0.68))
                }
                Spacer(minLength: 0)
                Image(systemName: "waveform").font(.system(size: unit * 0.018, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.6))
                    .symbolRenderingMode(.hierarchical)
            }
            .contentShape(Rectangle())
            .onTapGesture { onActivateLyrics() }

            MusicProgressView(now: now, unit: unit)
            MusicCardControls(now: now, unit: unit, accent: glow.accentColor)
        }
        .padding(.horizontal, pad * 1.1)
        .padding(.vertical, pad * 0.85)
        .frame(width: s.width, height: s.height)
        .liquidGlass(cornerRadius: radius)
        .glassInteraction(cornerRadius: radius, glow: glow.rippleColor)
        .animation(.easeInOut(duration: 0.4), value: now.trackID)
    }
}
