// ConstellationReferenceLyrics.swift — Polaris
// TEST DATA ONLY: short fragments taken from the reference video, with rough timing. Never used in production;
// the real lyrics come from the current track.
import SwiftUI
import AppKit

enum ConstellationReferenceLyrics {
    static let lines: [OrbitLyricLine] = [
        .init(time: 0.2,  text: "Let 'em know, let 'em know-ow-ow-ow", endTime: 3.4),
        .init(time: 3.6,  text: "Whoa, Whoa, whoa, ah-huh, whoa, whoa,", endTime: 7.6),
        .init(time: 8.0,  text: "WO-O-O-OW", endTime: 9.6),
        .init(time: 12.4, text: "I person, me in she she", endTime: 15.0),
        .init(time: 15.4, text: "my blunt pullin' in corner, post the I'm person, me stuck Sit a she like in", endTime: 22.0),
        .init(time: 25.0, text: "you out wanna lil' smoke start When you", endTime: 28.0),
        .init(time: 29.0, text: "I'm 'Cause why? at mad y'all timid", endTime: 32.0),
    ]
    static let loopDuration: TimeInterval = 34
}

#if DEBUG
/// Click through five artworks: lines, nodes, rings and the active word all change colour together.
struct PolarisPaletteTestPreview: View {
    @StateObject private var controller: OrbitAnimationController = {
        let c = OrbitAnimationController(lines: ConstellationReferenceLyrics.lines)
        c.loopDuration = ConstellationReferenceLyrics.loopDuration
        c.sync(playbackTime: 0, isPlaying: true)
        return c
    }()
    @StateObject private var colors = ConstellationColorEngine()
    private let arts = TidelineReferenceLyrics.testArtwork()
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(red: 0.10, green: 0.11, blue: 0.14)          // stand-in only: the real style is transparent
                LyricConstellationView(controller: controller, colors: colors)
            }
            HStack { ForEach(arts, id: \.name) { a in Button(a.name) { colors.updateArtwork(a.image, key: a.name) } } }.padding(8)
        }
        .frame(width: 1280, height: 760)
        .onAppear { colors.updateArtwork(arts[0].image, key: arts[0].name) }
    }
}
#Preview { PolarisPaletteTestPreview() }
#endif
