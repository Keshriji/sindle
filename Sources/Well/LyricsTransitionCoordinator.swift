import Foundation
import CoreGraphics

// LyricsTransitionCoordinator: decides how each word waits, arrives and leaves. The choice is a pure function of the
// lyrics (the word, the gaps around it), so a seek lands on exactly the same animation as playing through.
//
// In the reference every change between words that follow each other is the same camera move, the zoom-through; only
// the timing differs. So that is what almost every word gets, with a faint ghost on some of them. A word after a pause is
// a reveal, and words that come too fast for a zoom get a clean change.

final class LyricsTransitionCoordinator {
    /// Silence (end of one word to start of the next) above which the first word just fades instead of being flown through.
    var pauseGap: Double = 0.30
    /// Silence above which the next word is a slow reveal.
    var revealGap: Double = 0.85
    var narrowEm: CGFloat = 0.55
    /// Start-to-start spacing below which a word gets the clean change.
    var fastGap: Double = 0.20
    /// How long a word's preview waits, at most, before its zoom.
    var previewLead: Double = 0.80
    /// A preview appears once the word before has settled, this long after that word started.
    var settleTime: Double = 0.34

    func kind(of i: Int, words: [ChromeWord]) -> KineticTransitionKind {
        if i <= 0 { return .reveal }
        let w: ChromeWord = words[i]
        let p: ChromeWord = words[i - 1]
        if w.start - p.end > revealGap { return .reveal }
        if w.start - p.start < fastGap { return .clean }
        let h: Double = ChromeHash.unit(ChromeHash.seed(of: w.text.lowercased()), 11)
        return h < 0.70 ? .zoom : .ghost
    }

    /// The middle of the first letter with a round counter (b, d, o, p, q first, then a, e, g and capitals), in em from
    /// the centre of the word. Letter positions come from the advance of the text before them.
    func counterAnchor(_ text: String, widthEm: (String) -> CGFloat) -> CGPoint? {
        let chars: [Character] = Array(text)
        var pick: Int? = chars.firstIndex(where: { "bdopqOQ".contains($0) })
        if pick == nil { pick = chars.firstIndex(where: { "aegBDPR".contains($0) }) }
        guard let k = pick, chars.count > 1 else { return nil }
        let before: CGFloat = k == 0 ? 0 : widthEm(String(chars[..<k]))
        let through: CGFloat = widthEm(String(chars[...k]))
        let mid: CGFloat = (before + through) / 2
        return CGPoint(x: mid - widthEm(text) / 2, y: 0.06)
    }

    func model(_ i: Int, words: [ChromeWord], widthEm: (String) -> CGFloat) -> LyricsWordModel {
        let w: ChromeWord = words[i]
        let width: CGFloat = widthEm(w.text)
        let k: KineticTransitionKind = kind(of: i, words: words)
        let gapIn: Double = i > 0 ? w.start - words[i - 1].start : 1
        let speed: Double = min(max(gapIn / 0.6, 0.5), 1)

        // when the small preview appears and how fast it fades in
        var previewStart: Double = w.start
        var previewFade: Double = 0.12
        switch k {
        case .reveal:
            previewStart = w.start - 0.55
            previewFade = 0.35
        case .clean:
            previewStart = w.start
        case .zoom, .ghost:
            let afterSettle: Double = words[i - 1].start + settleTime
            previewStart = max(afterSettle, w.start - previewLead)
            if previewStart > w.start - 0.10 { previewStart = w.start - 0.10 }
            if gapIn < 0.30 { previewStart = w.start }                 // no time for one
        }

        var exitStart: Double
        var mode: KineticExitMode = .through
        var nextKind: KineticTransitionKind = .zoom
        var exitSpeed: Double = 1
        if i + 1 < words.count {
            let n: ChromeWord = words[i + 1]
            if n.start - w.end > pauseGap {
                mode = .fade
                exitStart = min(max(w.end, w.start + 0.25), n.start)
            } else {
                exitStart = n.start
                nextKind = kind(of: i + 1, words: words)
                exitSpeed = min(max((n.start - w.start) / 0.6, 0.5), 1)
            }
        } else {
            mode = .fade
            exitStart = w.end + 0.4
        }

        // the preview of a word that follows a very narrow one (I, a) waits above it instead of on top of it
        var lift: Double = 0
        if i > 0 {
            let pw: CGFloat = widthEm(words[i - 1].text)
            if pw < narrowEm && (w.start - words[i - 1].end) <= pauseGap { lift = 1.0 }
        }
        // it appears together with the narrow word and grows above it while that word is held
        if lift > 0 && (k == .zoom || k == .ghost) && gapIn >= 0.30 {
            previewStart = words[i - 1].start + 0.08
        }
        // otherwise it waits inside a letter's counter of the word being sung
        var anchor: CGPoint? = nil
        if lift == 0 && (k == .zoom || k == .ghost) && gapIn >= 0.30 && i > 0 {
            anchor = counterAnchor(words[i - 1].text, widthEm: widthEm)
        }
        let seed: Int = ChromeHash.seed(of: w.text.lowercased())
        return LyricsWordModel(
            index: i, text: w.text, start: w.start, end: w.end, secondary: nil,
            kind: k, previewStart: previewStart, previewFade: previewFade, speed: speed,
            intensity: w.trigger == .pulse ? 1.0 : 0.7 + 0.3 * w.emphasis,
            exitStart: exitStart, exitMode: mode, nextKind: nextKind, exitSpeed: exitSpeed,
            liftEm: lift, side: ChromeHash.unit(seed, 5) < 0.5 ? -1 : 1, widthEm: width, anchorEm: anchor)
    }
}
