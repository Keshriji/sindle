// OrbitReferenceLyrics.swift — Orbit lyric style
// TEST DATA ONLY: the fragments legible in the reference video, timed from it (~0.3 s per word).
// The renderer never refers to this; replace it with your synced lyrics source.
import Foundation

enum OrbitReferenceLyrics {
    static let lines: [OrbitLyricLine] = [
        .init(time: 0.25,  text: "You can tell by the way she walks in the room"),
        .init(time: 3.50,  text: "She said it's her first time"),
        .init(time: 5.60,  text: "I think she might have lied"),
        .init(time: 7.50,  text: "Feels so good damn, and I don't know why"),
        .init(time: 10.30, text: "I'm addicted, something like an addict", endTime: 12.4),
        .init(time: 12.60, text: "Got me twisted, but still I gotta have it", endTime: 15.4),
    ]
    static let loopDuration: TimeInterval = 16.5
}
