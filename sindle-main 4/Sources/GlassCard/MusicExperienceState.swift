// MusicExperienceState.swift — Glass card experience
// The four presentations seen in the reference, and the events that move between them.
import Foundation

enum MusicExperienceState: Equatable {
    case overview      // spinning record above the glass card (A)
    case expanded      // the record has grown into large square artwork (B)
    case lyrics        // dark constellation lyrics (C)
    case collapsed     // only a small thumbnail bottom-right; clock and date stay
}

enum MusicExperienceEvent {
    case tapArtwork        // record ⇄ large artwork
    case tapInfo           // the title/thumbnail area of the glass card
    case tapThumbnail      // the small thumbnail (collapsed or lyrics)
    case tapLyrics         // anywhere on the lyrics screen
    case dismiss           // Esc, or a click on empty space
}

enum MusicExperienceReducer {
    /// Returns the next state (nil = event does nothing here) and whether to play the bright-blur transition.
    static func next(from s: MusicExperienceState, on e: MusicExperienceEvent) -> (MusicExperienceState, bloom: Bool)? {
        switch (s, e) {
        case (.overview, .tapArtwork):  return (.expanded, false)
        case (.expanded, .tapArtwork):  return (.overview, false)
        case (.overview, .tapInfo), (.expanded, .tapInfo): return (.lyrics, true)
        case (.overview, .dismiss), (.expanded, .dismiss): return (.collapsed, false)
        case (.collapsed, .tapThumbnail): return (.lyrics, true)
        case (.collapsed, .dismiss):    return (.overview, false)
        case (.lyrics, .tapLyrics), (.lyrics, .tapThumbnail), (.lyrics, .dismiss): return (.overview, true)
        default: return nil
        }
    }
}
