// GlassCardPreview.swift — Glass card experience (DEBUG only)
// Stand-in wallpaper, fake player and the test lyrics, so the whole flow can be tried in an Xcode preview.
import SwiftUI

#if DEBUG
struct GlassCardPreview: View {
    @StateObject private var coordinator: MusicExperienceCoordinator
    @StateObject private var lyrics: OrbitAnimationController

    init() {
        let n = MusicNowPlaying()
        n.trackID = "preview"; n.title = "WE ON GO"; n.artist = "BIA"; n.duration = 167; n.isPlaying = true
        n.setElapsed(115)
        n.artwork = NSImage(size: NSSize(width: 400, height: 400), flipped: false) { r in
            NSGradient(starting: NSColor(calibratedRed: 0.75, green: 0.90, blue: 0.95, alpha: 1),
                       ending: NSColor(calibratedRed: 0.95, green: 0.60, blue: 0.30, alpha: 1))?.draw(in: r, angle: 60)
            return true
        }
        n.actions.togglePlayPause = { [weak n] in
            guard let n else { return }
            n.setElapsed(n.currentTime(at: Date())); n.isPlaying.toggle()
        }
        _coordinator = StateObject(wrappedValue: MusicExperienceCoordinator(now: n))
        let c = OrbitAnimationController(lines: ConstellationReferenceLyrics.lines)
        c.loopDuration = ConstellationReferenceLyrics.loopDuration
        c.sync(playbackTime: 0, isPlaying: true)
        _lyrics = StateObject(wrappedValue: c)
    }

    var body: some View {
        MusicExperienceView(coordinator: coordinator, now: coordinator.now, lyricsController: lyrics,
                            fixedClockDate: LyricsClockView.referenceDate) {
            LinearGradient(colors: [Color(red: 0.45, green: 0.45, blue: 0.85), Color(red: 0.92, green: 0.62, blue: 0.62),
                                    Color(red: 0.55, green: 0.40, blue: 0.55)], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: 1280, height: 800)
    }
}
#Preview { GlassCardPreview() }
#endif
