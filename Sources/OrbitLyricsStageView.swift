// OrbitLyricsStageView.swift — Orbit lyric style (CHANGED: no own background, no clock/notch by default)
import SwiftUI

/// The Orbit style. It draws NO background of its own: put Spindle's shared lyrics background in the
/// `background` closure (the same one the other lyric styles use) and it sits behind the words.
struct OrbitLyricsStageView<Background: View>: View {
    @ObservedObject var controller: OrbitAnimationController
    var options = OrbitStyleOptions()
    var showClock = false                    // off by default
    var showBorder = false                   // off by default (the notch outline)
    var fixedClockDate: Date? = nil
    /// Optional album-art / beat glow. nil = plain white Orbit.
    var glow: AdaptiveLyricsGlowEngine? = nil
    @ViewBuilder var background: () -> Background

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background()
                if let glow { AlbumAmbientLightingView(glow: glow) }     // faint album tint over the shared background
                EllipticalLyricsView(controller: controller, options: options, glow: glow)
                if showClock {
                    LyricsClockView(containerHeight: geo.size.height, fixedDate: fixedClockDate)
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.158)
                }
                if showBorder { LyricsDisplayBorder() }
            }
        }
    }
}

extension OrbitLyricsStageView where Background == Color {
    /// Transparent background: whatever view hosts the lyrics shows through.
    init(controller: OrbitAnimationController, options: OrbitStyleOptions = OrbitStyleOptions(),
         showClock: Bool = false, showBorder: Bool = false, fixedClockDate: Date? = nil,
         glow: AdaptiveLyricsGlowEngine? = nil) {
        self.init(controller: controller, options: options, showClock: showClock, showBorder: showBorder,
                  fixedClockDate: fixedClockDate, glow: glow) { Color.clear }
    }
}

/// Wrapper used by the lock screen: owns an OrbitAnimationController and syncs it with the player's position.
struct OrbitLyricsView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    @StateObject private var controller = OrbitAnimationController()
    @StateObject private var glow = AdaptiveLyricsGlowEngine()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        let _ = syncTrack()
        OrbitLyricsStageView(controller: controller, glow: glow)
            .frame(width: size.width, height: size.height)
            .onAppear { updateLines(); configureController(); refreshGlow() }
            .onChange(of: lyrics.lines) { _, _ in updateLines() }
            .task(id: track?.artworkURL) { await loadArtwork() }
    }

    private func refreshGlow() {
        glow.updateArtwork(nil, key: trackKey)
    }

    private func loadArtwork() async {
        guard let url = track?.artworkURL else {
            glow.updateArtwork(nil, key: trackKey)
            return
        }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let img = NSImage(data: data) {
            glow.updateArtwork(img, key: trackKey)
        }
    }

    private func syncTrack() {
        guard let track else { return }
        let c = controller
        c.currentTrack = track
        c.position = { lockLivePos(c.currentTrack) }
        c.isPlaying = { c.currentTrack?.isPlaying ?? false }
    }

    private func updateLines() {
        let orbitLines = lyrics.lines.map { OrbitLyricLine(time: $0.t, text: $0.s) }
        controller.setLines(orbitLines)
    }

    private func configureController() {
        guard let track else { return }
        let c = controller
        c.currentTrack = track
        c.position = { lockLivePos(c.currentTrack) }
        c.isPlaying = { c.currentTrack?.isPlaying ?? false }
    }
}

/// Registration info for your style picker.
enum OrbitLyricsStyle {
    static let id = "orbit"
    static let title = "Orbit"
    static let summary = "Orbit: every word rides a wide, tilted oval. The word being sung swings to the middle, big and bright, while the next ones circle above in small curved type. Fills the lock screen."
}

#if DEBUG
/// Preview only: a stand-in dark backdrop. In the app, pass Spindle's real shared background instead.
struct OrbitLyricsReferencePreview: View {
    @StateObject private var controller: OrbitAnimationController = {
        let c = OrbitAnimationController(lines: OrbitReferenceLyrics.lines)
        c.loopDuration = OrbitReferenceLyrics.loopDuration
        c.sync(playbackTime: 0, isPlaying: true)
        return c
    }()
    @StateObject private var glow = AdaptiveLyricsGlowEngine()
    var body: some View {
        OrbitLyricsStageView(controller: controller, glow: glow) {
            Color(red: 0.10, green: 0.11, blue: 0.14)
        }
        .frame(width: 1440, height: 900)
        .onAppear {
            let img = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
                NSColor(calibratedRed: 0.1, green: 0.3, blue: 0.9, alpha: 1).setFill(); r.fill(); return true }
            glow.updateArtwork(img, key: "preview")
        }
    }
}
#Preview { OrbitLyricsReferencePreview() }
#endif