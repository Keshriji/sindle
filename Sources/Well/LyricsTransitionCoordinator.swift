import Foundation
import CoreGraphics

// LyricsTransitionCoordinator: picks the transition for each lyric change. The choice is a pure function of the lyrics
// (the word, the gap before it, whether it is stressed), so a seek lands on exactly the same animation as playing
// through. Most changes are the zoom-through, as in the reference; a few are directional, clean or ghosted; a word after
// a pause is a dramatic reveal.

final class LyricsTransitionCoordinator {
    /// Gap (end of this word to start of the next) above which the next word is a reveal and this one just fades.
    var pauseGap: Double = 0.30
    var revealGap: Double = 0.85
    var narrowEm: CGFloat = 0.55
    /// Lowest gap between two word starts that still gets the zoom (faster than this is a clean change).
    var fastGap: Double = 0.20

    func kind(of i: Int, words: [ChromeWord]) -> KineticTransitionKind {
        if i <= 0 { return .reveal }
        let w: ChromeWord = words[i]
        let p: ChromeWord = words[i - 1]
        let silence: Double = w.start - p.end
        if silence > revealGap { return .reveal }
        let gap: Double = w.start - p.start
        if gap < fastGap { return .clean }
        if w.trigger == .pulse { return .zoom }
        let h: Double = ChromeHash.unit(ChromeHash.seed(of: w.text.lowercased()), 11)
        if h < 0.46 { return .zoom }
        if h < 0.68 { return .ghost }
        if h < 0.88 { return .directional }
        return .clean
    }

    func model(_ i: Int, words: [ChromeWord], widthEm: (String) -> CGFloat) -> LyricsWordModel {
        let w: ChromeWord = words[i]
        let width: CGFloat = widthEm(w.text)
        let k: KineticTransitionKind = kind(of: i, words: words)
        let gapIn: Double = i > 0 ? w.start - words[i - 1].start : 1
        let speed: Double = min(max(gapIn / 0.6, 0.45), 1)

        var exitStart: Double
        var mode: KineticExitMode
        var nextKind: KineticTransitionKind = .zoom
        var exitSpeed: Double = 1
        if i + 1 < words.count {
            let n: ChromeWord = words[i + 1]
            let silence: Double = n.start - w.end
            if silence > pauseGap {
                mode = .fade
                exitStart = max(w.end, w.start + 0.25)
                if exitStart > n.start { exitStart = n.start }
            } else {
                exitStart = n.start
                nextKind = kind(of: i + 1, words: words)
                exitSpeed = min(max((n.start - w.start) / 0.6, 0.45), 1)
                mode = (width < narrowEm && widthEm(n.text) > 1.0) ? .linger : .through
            }
        } else {
            mode = .fade
            exitStart = w.end + 0.4
        }

        // a word that follows a very narrow one (I, a) starts above it instead of on top of it
        var lift: Double = 0
        if i > 0 {
            let pw: CGFloat = widthEm(words[i - 1].text)
            if pw < narrowEm && width > 1.0 && (w.start - words[i - 1].end) <= pauseGap { lift = 0.78 }
        }
        let seed: Int = ChromeHash.seed(of: w.text.lowercased())
        return LyricsWordModel(
            index: i, text: w.text, start: w.start, end: w.end, secondary: nil,
            kind: k, speed: speed,
            intensity: w.trigger == .pulse ? 1.0 : 0.7 + 0.3 * w.emphasis,
            blurScale: 1.0,
            exitStart: exitStart, exitMode: mode, nextKind: nextKind, exitSpeed: exitSpeed,
            liftEm: lift, side: ChromeHash.unit(seed, 5) < 0.5 ? -1 : 1, widthEm: width)
    }
}
