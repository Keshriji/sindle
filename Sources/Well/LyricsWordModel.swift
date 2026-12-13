import Foundation
import CoreGraphics

// LyricsWordModel: everything the animation needs to know about one lyric word, separate from how it is drawn.
// The lyric data (text and timestamps) comes from the shared LyricsTimelineEngine; this adds how the word comes in and
// goes out. Nothing here depends on the renderer, so the same data can drive any other visual.

/// How a word arrives (and how the word before it leaves). The five behaviours measured in the reference.
enum KineticTransitionKind: Int {
    case clean          // A: the word fades in from 0.85x, the old one fades slightly
    case directional    // B: the old word slides away under a horizontal blur, the new one comes through it
    case zoom           // C: the camera zooms through the old word while the new one grows from a tiny size
    case ghost          // D: like zoom, with a faint duplicate of the outgoing word left behind for a moment
    case reveal         // E: a small word rapidly grows into focus (after a pause, and for the first word)
}

/// How the word leaves.
enum KineticExitMode {
    case through        // zoomed through and blurred as the next word grows (the usual)
    case fade           // nothing follows soon: a slow soft fade
    case linger         // a very narrow word (I, a): it stays under the word coming in above it, then fades
}

struct LyricsWordModel {
    let index: Int
    let text: String
    let start: Double
    let end: Double
    /// Optional second, smaller text shown with the word. Nil unless the lyric source supplies one.
    let secondary: String?
    let kind: KineticTransitionKind             // how this word comes in
    let speed: Double                           // 0.45...1: scales the entry when words come fast
    let intensity: Double                       // 0...1: how hard the camera moves for this word
    let blurScale: Double                       // 0...1.5: multiplies the blur for this word
    let exitStart: Double                       // when this word starts to leave
    let exitMode: KineticExitMode
    let nextKind: KineticTransitionKind         // the transition that takes it away
    let exitSpeed: Double
    let liftEm: Double                          // how far above centre it starts when it follows a very narrow word
    let side: Double                            // -1 or +1: which way the tiny rotation turns
    let widthEm: CGFloat

    var dwell: Double { max(exitStart - start, 0) }
}
