import SwiftUI
import AppKit
import Combine

/// Applies the Glass Card experience to the lock screen.
struct LockGlassCardView: View {
    @ObservedObject var player: NowPlaying
    let lyrics: LyricsStore
    let audio: AudioLevel

    @StateObject private var now: MusicNowPlaying
    @StateObject private var coordinator: MusicExperienceCoordinator
    @StateObject private var lyricsController: OrbitAnimationController

    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel) {
        self.player = player
        self.lyrics = lyrics
        self.audio = audio
        let n = MusicNowPlaying()
        n.actions.togglePlayPause = { player.send("playpause") }
        n.actions.next = { player.send("next track") }
        n.actions.previous = { player.send("previous track") }
        n.actions.seek = { t in player.seek(to: t) }
        _now = StateObject(wrappedValue: n)
        _coordinator = StateObject(wrappedValue: MusicExperienceCoordinator(now: n))
        _lyricsController = StateObject(wrappedValue: OrbitAnimationController(lines: []))
    }

    var body: some View {
        MusicExperienceView(
            coordinator: coordinator,
            now: now,
            lyricsController: lyricsController,
            fixedClockDate: nil,
            wallpaper: { Color.clear }
        )
        .onAppear { sync() }
        .onChange(of: player.track?.title) { _, _ in sync() }
        .onChange(of: player.track?.isPlaying) { _, _ in sync() }
        .onReceive(player.objectWillChange) { _ in sync() }
    }

    private func sync() {
        guard let t = player.track else { return }
        now.trackID = t.title + "|" + t.artist
        now.title = t.title
        now.artist = t.artist
        now.artworkURL = t.artworkURL
        now.isPlaying = t.isPlaying
        now.duration = t.duration
        now.setElapsed(t.position, at: Date())
        lyricsController.currentTrack = t
        lyricsController.position = { t.position }
        lyricsController.isPlaying = { t.isPlaying }
        lyricsController.setLines(lyrics.lines.map { OrbitLyricLine(time: $0.t, text: $0.s) })
        if let url = t.artworkURL {
            Task {
                if let img = await loadArtwork(url) {
                    await MainActor.run { now.artwork = img }
                }
            }
        }
    }

    private func loadArtwork(_ url: URL) async -> NSImage? {
        if url.isFileURL { return NSImage(contentsOf: url) }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: data)
    }
}