// TidelineStage.swift — the lock-screen wrapper for Tideline.
// Owns the lyric clock and the album-colour engine, and keeps them in step with the player.
import SwiftUI
import AppKit

struct TidelineLyricsLockView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    @StateObject private var controller = OrbitAnimationController()
    @StateObject private var colors = AdaptiveLyricsColorEngine()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        let _ = syncTrack()                 // the player polls every second: take the fresh position each time
        TidelineLyricsView(controller: controller, colors: colors)
            .frame(width: size.width, height: size.height)
            .onAppear { configureController(); updateLines() }
            .onChange(of: lyrics.lines) { _, _ in updateLines() }
            .task(id: track?.artworkURL) { await loadArtwork() }
    }

    private func configureController() {
        syncTrack()
    }

    /// Keep the clock on the real playback position. Without this the controller holds the track as it was when
    /// the view appeared, and its stale `polledAt` makes the time run away past the end of the lyrics.
    private func syncTrack() {
        let c = controller
        guard let track else {
            c.currentTrack = nil
            return
        }
        c.currentTrack = track
        c.position = { lockLivePos(c.currentTrack) }
        c.isPlaying = { c.currentTrack?.isPlaying ?? false }
    }

    private func updateLines() {
        controller.setLines(lyrics.lines.map { OrbitLyricLine(time: $0.t, text: $0.s) })
    }

    private func loadArtwork() async {
        guard let url = track?.artworkURL else {
            colors.updateArtwork(nil, key: trackKey)
            return
        }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let img = NSImage(data: data) {
            colors.updateArtwork(img, key: trackKey)
        }
    }
}
