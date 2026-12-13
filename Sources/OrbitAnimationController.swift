// OrbitAnimationController.swift — Orbit lyric style
// Owns the lyric timeline and a playback clock. Frame timing is timestamp based: the view asks for
// `time(at: displayDate)` every frame, so motion is identical at 60 and 120 Hz.
import SwiftUI
import AVFoundation
import Combine

final class OrbitAnimationController: ObservableObject {
    @Published private(set) var timeline: OrbitLyricsTimelineEngine
    var transitionDuration: TimeInterval { didSet { timeline = OrbitLyricsTimelineEngine(lines: lines, maxTransition: transitionDuration) } }
    /// Loop the clock (used by the fixed reference mode).
    var loopDuration: TimeInterval?
    /// Show words slightly early to hide display latency.
    var lead: TimeInterval = 0.06

    private var lines: [OrbitLyricLine]
    /// The track whose position drives the clock. Updated by the view on every poll so pause/resume is not stale.
    var currentTrack: Track? = nil
    var position: () -> TimeInterval = { 0 }
    var isPlaying: () -> Bool = { false }
    private var anchorMedia: TimeInterval = 0
    private var anchorDate = Date()
    private var playing = false
    private var lastSync: Date = .distantPast
    private var observers: [Any] = []
    private var bag = Set<AnyCancellable>()
    private weak var player: AVPlayer?

    init(lines: [OrbitLyricLine] = [], transitionDuration: TimeInterval = 0.6) {
        self.lines = lines
        self.transitionDuration = transitionDuration
        self.timeline = OrbitLyricsTimelineEngine(lines: lines, maxTransition: transitionDuration)
    }

    /// Call when the track or its lyrics change.
    func setLines(_ newLines: [OrbitLyricLine]) {
        lines = newLines
        timeline = OrbitLyricsTimelineEngine(lines: newLines, maxTransition: transitionDuration)
    }

    func time(at date: Date) -> TimeInterval {
        // Re-anchor from the player's position so motion tracks the song.
        let pos = position()
        let nowPlaying = isPlaying()
        if nowPlaying != playing || abs(pos - (anchorMedia + (playing ? date.timeIntervalSince(anchorDate) : 0))) > 0.05 {
            anchorMedia = pos
            anchorDate = date
            playing = nowPlaying
        }
        var t = anchorMedia + (playing ? date.timeIntervalSince(anchorDate) : 0) + lead
        if let loop = loopDuration, loop > 0 { t = t.truncatingRemainder(dividingBy: loop) }
        return max(0, t)
    }

    /// Feed this from your existing player (elapsed time + playing flag). Safe to call often:
    /// it only re-anchors on a seek, a pause/resume, or when drift exceeds 50 ms.
    func sync(playbackTime: TimeInterval, isPlaying: Bool, at date: Date = Date()) {
        let predicted = anchorMedia + (playing ? date.timeIntervalSince(anchorDate) : 0)
        if isPlaying == playing && abs(predicted - playbackTime) < 0.05 { return }
        anchorMedia = playbackTime
        anchorDate = date
        playing = isPlaying
    }

    /// Optional convenience for an AVPlayer-based pipeline.
    func attach(player: AVPlayer) {
        detach()
        self.player = player
        let tick = CMTime(seconds: 0.25, preferredTimescale: 600)
        let token = player.addPeriodicTimeObserver(forInterval: tick, queue: .main) { [weak self, weak player] time in
            guard let self, let player else { return }
            self.sync(playbackTime: time.seconds, isPlaying: player.rate != 0)
        }
        observers.append(token)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak player] _ in
                guard let self, let player else { return }
                self.sync(playbackTime: player.currentTime().seconds, isPlaying: player.rate != 0)
            }.store(in: &bag)
    }

    func detach() {
        if let p = player { for o in observers { p.removeTimeObserver(o) } }
        observers.removeAll(); bag.removeAll(); player = nil
    }

    deinit { detach() }
}
