// MusicNowPlaying.swift — Glass card experience
// The ONLY thing you connect to your existing player: fill this model from it and set the actions.
// No second playback engine, no second lyric provider.
import SwiftUI
import AppKit

enum MusicRepeatMode { case off, all, one }

struct MusicPlaybackActions {
    var togglePlayPause: () -> Void = {}
    var next: () -> Void = {}
    var previous: () -> Void = {}
    var seek: (TimeInterval) -> Void = { _ in }
    var toggleShuffle: () -> Void = {}
    var cycleRepeat: () -> Void = {}
}

final class MusicNowPlaying: ObservableObject {
    @Published var trackID = ""                  // anything that changes when the track changes
    @Published var title = ""
    @Published var artist = ""
    @Published var artwork: NSImage?
    @Published var artworkURL: URL?
    @Published var isPlaying = false
    @Published var duration: TimeInterval = 0
    @Published var shuffleOn = false
    @Published var repeatMode: MusicRepeatMode = .off
    @Published var supportsShuffle = true
    @Published var supportsRepeat = true
    var actions = MusicPlaybackActions()

    // Progress is anchored, so the bar moves smoothly between your updates.
    private var anchorTime: TimeInterval = 0
    private var anchorDate = Date()

    /// Call whenever your player reports its position (a few times a second is plenty), and on seek / pause.
    func setElapsed(_ t: TimeInterval, at date: Date = Date()) { anchorTime = t; anchorDate = date; objectWillChange.send() }

    func currentTime(at date: Date) -> TimeInterval {
        let t = anchorTime + (isPlaying ? date.timeIntervalSince(anchorDate) : 0)
        return duration > 0 ? min(max(0, t), duration) : max(0, t)
    }
}
