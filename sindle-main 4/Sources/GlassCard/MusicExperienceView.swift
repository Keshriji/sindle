// MusicExperienceView.swift — Glass card experience
// The whole lock-screen-style presentation: clock + date, record / large artwork, liquid-glass card, the
// small thumbnail, and the constellation lyrics — all positioned from one layout, moved by one coordinator.
import SwiftUI

struct CollapsedThumbnail: View {
    var artwork: NSImage?
    var artworkURL: URL?
    var unit: CGFloat
    var glow: Color
    var body: some View {
        let s = unit * 0.056, r = unit * 0.013
        Group {
            if let artwork { Image(nsImage: artwork).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
            else {
                AsyncImage(url: artworkURL) { phase in
                    switch phase {
                    case .success(let image): image.resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    default: Rectangle().fill(Color.white.opacity(0.25))
                    }
                }
            }
        }
        .frame(width: s, height: s)
        .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .glassInteraction(cornerRadius: r, glow: glow, expressive: true)
    }
}

struct MusicExperienceView<Wallpaper: View>: View {
    @ObservedObject var coordinator: MusicExperienceCoordinator
    @ObservedObject var now: MusicNowPlaying              // pass coordinator.now
    let lyricsController: OrbitAnimationController        // your existing synced lyrics, via the shared clock
    var fixedClockDate: Date? = nil
    @ViewBuilder var wallpaper: () -> Wallpaper           // Color.clear if the system wallpaper is already behind you

    @State private var spinner = VinylSpinner()
    private let navy = Color(red: 0.035, green: 0.045, blue: 0.10)

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, u = geo.size.height
            let L = coordinator.layout
            let pal = coordinator.colors.palette(at: Date())
            let glow = AdaptiveGlowRenderer(palette: pal)
            let lyricsVisible = coordinator.state == .lyrics || L.lyricsOpacity > 0.01

            ZStack {
                // — scene (this is what the bright-blur transition softens) —
                ZStack {
                    wallpaper()
                    navy.opacity(L.backdrop)                                               // dark minimal presentation

                    // empty space: click to tuck everything away (overview / expanded only)
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { coordinator.send(.dismiss) }
                        .allowsHitTesting(coordinator.state == .overview || coordinator.state == .expanded)

                    if lyricsVisible {
                        LyricConstellationView(controller: lyricsController, colors: coordinator.colors)
                            .opacity(L.lyricsOpacity)
                            .scaleEffect(0.95 + 0.05 * CGFloat(L.lyricsOpacity))
                            .overlay(Color.clear.contentShape(Rectangle()).onTapGesture { coordinator.send(.tapLyrics) })
                    }

                    // clock + date: same place in every state
                    LockScreenClockBlock(height: u, fixedDate: fixedClockDate)
                        .position(x: W / 2, y: u * 0.125)
                        .allowsHitTesting(false)

                    // record → large artwork
                    TimelineView(.animation(minimumInterval: nil, paused: !(now.isPlaying && L.morph < 0.5 && L.artOpacity > 0.05))) { tl in
                        AlbumArtworkView(artwork: now.artwork, artworkURL: now.artworkURL, trackID: now.trackID, morph: L.morph,
                                         spin: spinner.advance(to: tl.date, playing: now.isPlaying),
                                         side: u * 0.43, disc: u * 0.24)
                    }
                    .position(x: W / 2, y: u * 0.365)
                    .opacity(L.artOpacity)
                    .scaleEffect(0.9 + 0.1 * CGFloat(L.artOpacity))
                    .allowsHitTesting(L.artOpacity > 0.5)
                    .onTapGesture { coordinator.send(.tapArtwork) }

                    // liquid-glass card
                    LiquidGlassMusicCard(now: now, unit: u, glow: glow) { coordinator.send(.tapInfo) }
                        .scaleEffect(L.cardScale)
                        .opacity(L.cardOpacity)
                        .position(x: W / 2, y: u * lerp(0.625, 0.675, L.morph))
                        .allowsHitTesting(L.cardOpacity > 0.5)

                    // small thumbnail (collapsed / lyrics)
                    CollapsedThumbnail(artwork: now.artwork, artworkURL: now.artworkURL, unit: u, glow: glow.rippleColor)
                        .position(x: W * 0.90, y: u * 0.86)
                        .opacity(L.thumbOpacity)
                        .allowsHitTesting(L.thumbOpacity > 0.5)
                        .onTapGesture { coordinator.send(.tapThumbnail) }
                }
                .blur(radius: coordinator.bloom * 20)                                       // brief defocus …
                .scaleEffect(1 + 0.03 * coordinator.bloom)
                .brightness(Double(coordinator.bloom) * 0.08)                                // … with a restrained bloom
                .saturation(1 + Double(coordinator.bloom) * 0.15)

                AdaptiveGlowOverlay(palette: pal, amount: coordinator.bloom)               // colour-derived, capped
            }
            .frame(width: W, height: u)
            .clipped()
        }
        .focusable()
        .onExitCommand { coordinator.send(.dismiss) }
    }
}
