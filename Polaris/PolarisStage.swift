// PolarisStage.swift — the lock-screen wrapper for Polaris.
import SwiftUI
import AppKit

struct PolarisLyricsLockView: View {
    @ObservedObject var lyrics: LyricsStore
    let track: Track?
    let size: CGSize
    @StateObject private var controller = OrbitAnimationController()
    @StateObject private var colors = ConstellationColorEngine()

    private var trackKey: String { "\(track?.title ?? "")|\(track?.artist ?? "")" }

    var body: some View {
        let _ = syncTrack()
        LyricConstellationView(controller: controller, colors: colors)
            .frame(width: size.width, height: size.height)
            .onAppear { configureController(); updateLines() }
            .onChange(of: lyrics.lines) { _, _ in updateLines() }
            .task(id: track?.artworkURL) { await loadArtwork() }
    }

    private func configureController() {
        syncTrack()
    }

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
