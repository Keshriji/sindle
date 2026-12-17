// OrbitWordModel.swift — Orbit lyric style
import Foundation
import CoreGraphics

/// A synced lyric line, as most lyric sources provide it.
struct OrbitLyricLine: Hashable {
    var time: TimeInterval
    var text: String
    var endTime: TimeInterval? = nil
}

/// One word with its own start time.
struct OrbitWordModel: Identifiable, Hashable {
    let id: Int
    let text: String
    let start: TimeInterval
    let end: TimeInterval
    let lineIndex: Int
}

/// Everything the renderer needs to draw one word in one frame.
struct OrbitWordPose: Identifiable {
    let id: Int
    let text: String
    var x: CGFloat
    var y: CGFloat
    var rotation: CGFloat      // radians
    var em: CGFloat            // font size in points
    var opacity: CGFloat
    var focus: CGFloat         // 0…1, 1 when the word is the one being sung
}
