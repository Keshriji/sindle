// OrbitLyricsStageView.swift — Orbit lyric style
// The full "Orbit" lock-screen style: night-navy ground, rings + orbiting words, clock, glowing border.
import SwiftUI

struct OrbitLyricsStageView: View {
    @ObservedObject var controller: OrbitAnimationController
    var options = OrbitStyleOptions()
    var showClock = true
    var showBorder = true
    var fixedClockDate: Date? = nil          // pass LyricsClockView.referenceDate for visual matching

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(colors: [Color(red: 0.040, green: 0.050, blue: 0.105),
                                        Color(red: 0.027, green: 0.035, blue: 0.078)],
                               center: .center, startRadius: 0, endRadius: max(geo.size.width, geo.size.height) * 0.7)
                EllipticalLyricsView(controller: controller, options: options)
                if showClock {
                    LyricsClockView(containerHeight: geo.size.height, fixedDate: fixedClockDate)
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.158)
                }
                if showBorder { LyricsDisplayBorder() }
            }
        }
        .ignoresSafeArea()
    }
}

/// Wrapper used by the lock screen: owns an OrbitAnimationController and syncs it with the player's position.
struct OrbitLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    @StateObject private var controller = OrbitAnimationController()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        OrbitLyricsStageView(controller: controller)
            .frame(width: size.width, height: size.height)
            .onAppear { updateLines(); syncController() }
            .onChange(of: lyrics.lines) { _, _ in updateLines() }
            .onChange(of: trackKey) { _, _ in syncController() }
            .task {
                while !Task.isCancelled {
                    syncController()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
    }

    private func updateLines() {
        let orbitLines = lyrics.lines.map { OrbitLyricLine(time: $0.t, text: $0.s) }
        controller.setLines(orbitLines)
    }

    private func syncController() {
        guard let track else { return }
        controller.sync(playbackTime: lockLivePos(track), isPlaying: track.isPlaying)
    }
}

/// Registration info for your style picker (same wording pattern as the other styles).
enum OrbitLyricsStyle {
    static let id = "orbit"
    static let title = "Orbit"
    static let summary = "Orbit: every word rides a wide, tilted oval. The word being sung swings to the middle, big and bright, while the next ones circle above in small curved type. Fills the lock screen."
}

#if DEBUG
/// Plays the reference lines on a loop so you can compare against the video.
struct OrbitLyricsReferencePreview: View {
    @StateObject private var controller: OrbitAnimationController = {
        let c = OrbitAnimationController(lines: OrbitReferenceLyrics.lines)
        c.loopDuration = OrbitReferenceLyrics.loopDuration
        c.sync(playbackTime: 0, isPlaying: true)
        return c
    }()
    var body: some View {
        OrbitLyricsStageView(controller: controller, fixedClockDate: LyricsClockView.referenceDate)
            .frame(width: 1440, height: 900)
    }
}
#Preview { OrbitLyricsReferencePreview() }
#endif
