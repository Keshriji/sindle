// MusicCardTransitionAnimator.swift — Glass card experience
// All the timing in one place, so the artwork, glass card, clock and lyrics move to the same beat.
import SwiftUI

struct MusicCardTransitionAnimator {
    /// Record ⇄ large artwork, and the card repositioning beneath it.
    static let morph = Animation.spring(response: 0.62, dampingFraction: 0.82)
    /// Card + artwork leaving to, or returning from, the thumbnail.
    static let collapse = Animation.spring(response: 0.52, dampingFraction: 0.88)
    /// Constellation ⇄ music card (runs under the bright-blur bloom).
    static let lyrics = Animation.easeInOut(duration: 0.75)

    static let bloomIn = Animation.easeIn(duration: 0.30)
    static let bloomOut = Animation.easeOut(duration: 0.85).delay(0.05)
    static let bloomPeakDelay: UInt64 = 300_000_000   // ns before the next state is swapped in

    static func animation(to s: MusicExperienceState) -> Animation {
        switch s {
        case .overview, .expanded: return morph
        case .collapsed: return collapse
        case .lyrics: return lyrics
        }
    }

    /// What each state looks like. Both the coordinator and the view read this, nothing else positions things.
    struct Layout {
        var morph: CGFloat          // 0 record … 1 large square
        var artOpacity: Double
        var cardOpacity: Double
        var cardScale: CGFloat
        var thumbOpacity: Double
        var lyricsOpacity: Double
        var backdrop: Double        // dark presentation behind the lyrics

        static func of(_ s: MusicExperienceState) -> Layout {
            switch s {
            case .overview:  return Layout(morph: 0, artOpacity: 1, cardOpacity: 1, cardScale: 1,    thumbOpacity: 0, lyricsOpacity: 0, backdrop: 0)
            case .expanded:  return Layout(morph: 1, artOpacity: 1, cardOpacity: 1, cardScale: 1.0, thumbOpacity: 0, lyricsOpacity: 0, backdrop: 0)
            case .collapsed: return Layout(morph: 0, artOpacity: 0, cardOpacity: 0, cardScale: 0.8,  thumbOpacity: 1, lyricsOpacity: 0, backdrop: 0)
            case .lyrics:    return Layout(morph: 0, artOpacity: 0, cardOpacity: 0, cardScale: 0.92, thumbOpacity: 1, lyricsOpacity: 1, backdrop: 1)
            }
        }
    }
}
