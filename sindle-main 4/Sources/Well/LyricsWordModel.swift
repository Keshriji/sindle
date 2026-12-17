import Foundation
import CoreGraphics

// LyricsWordModel: everything the animation needs to know about one lyric word, separate from how it is drawn.
// The lyric data (text and timestamps) comes from the shared LyricsTimelineEngine; this adds how the word waits, comes
// in and goes out. Nothing here depends on the renderer.
//
// A word's life in the reference (measured frame by frame):
//   1. PREVIEW  a small word (about 0.04 of the stage height) waits at the centre, on top of the word being sung.
//   2. ENTRY    at `start` the camera zooms through the old word and the preview grows to full size in about 0.36 s.
//   3. DWELL    a slow push-in while the word is held.
//   4. EXIT     when the next word starts, it is flown through: it zooms at the viewer to about 3x and more, smeared,
//               fading out in about a quarter of a second.

/// How a word arrives.
enum KineticTransitionKind: Int {
    case zoom           // the usual: zoom through the old word, the preview grows into focus
    case ghost          // the same, with a faint duplicate left behind for an instant
    case reveal         // after a pause: the preview fades in slowly, then grows
    case clean          // words arriving too fast for a zoom: a quick fade up from 0.85x
}

/// How the word leaves.
enum KineticExitMode {
    case through        // zoomed through and blurred as the next word grows (the usual)
    case fade           // nothing follows soon: a slow soft fade
}

struct LyricsWordModel {
    let index: Int
    let text: String
    let start: Double                           // when the zoom into this word begins
    let end: Double
    /// Optional second, smaller text shown with the word. Nil unless the lyric source supplies one.
    let secondary: String?
    let kind: KineticTransitionKind             // how this word comes in
    let previewStart: Double                    // when the small preview appears (equals `start` when there is none)
    let previewFade: Double                     // how long the preview takes to fade in
    let speed: Double                           // 0.5...1: scales the entry when words come fast
    let intensity: Double                       // 0...1: how hard the camera moves for this word
    let exitStart: Double                       // when this word starts to leave
    let exitMode: KineticExitMode
    let nextKind: KineticTransitionKind         // the transition that takes it away
    let exitSpeed: Double
    let liftEm: Double                          // how far above centre the preview waits when the word before is very narrow
    let side: Double                            // -1 or +1: which way the tiny rotation turns
    let widthEm: CGFloat
    /// Where the preview waits: the middle of a letter's counter (the bowl of a "d", "b" or "o") in the word before,
    /// in that word's em, measured from its centre. Nil when that word has no such letter or the preview is lifted.
    let anchorEm: CGPoint?

    var hasPreview: Bool { previewStart < start - 0.001 }
}
