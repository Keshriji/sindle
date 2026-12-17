import Foundation

// LyricsTimelineEngine: which word is being sung, and what is happening around it. Pure logic, no drawing, so it can
// be tested on its own and the visuals can be swapped without touching it.
//
// Timing sources, best first:
//   1. Word timestamps in the lyric text itself (enhanced LRC: "<00:12.34>word"). Used exactly as given.
//   2. Line timestamps (what LRCLIB normally provides). Each word gets a share of its line weighted by how many
//      syllables it has and whether it ends in a pause, instead of an equal share per word or per letter.
// The playback position always comes from the player (see ChromePlayhead); this file never keeps its own clock.

/// An optional hint the animators can react to.
enum ChromeTrigger: Equatable {
    case none
    case pulse          // a held or stressed word: a stronger landing and an extra glint
}

struct ChromeWord: Equatable {
    let id: Int
    let text: String            // exactly as written in the source, punctuation and capitals included
    let start: Double
    let end: Double
    let emphasis: Double        // 0...1
    let trigger: ChromeTrigger
    let lineIndex: Int
    let lineEnd: Bool
    let hasOwnTiming: Bool      // true when the timestamp came from the source rather than being spread over a line

    var duration: Double { max(end - start, 0.001) }
}

struct ChromeTimelineState: Equatable {
    var current: Int?           // the word being sung (the last one that has started), nil before the first
    var previous: Int?
    var next: Int?
    var elapsed: Double = 0     // seconds since the current word started
    var progress: Double = 0    // 0...1 across the current word's own span
    var resting: Bool = false   // the current word ended a while ago and nothing new has started (an instrumental)
    var restAmount: Double = 0  // 0...1, how far into the rest
}

enum ChromeClockEvent: Equatable {
    case none
    case seek                   // the position jumped: snap, do not replay
    case paused
    case resumed
    case trackChanged
}

// MARK: - building the words

enum ChromeWordSource {
    /// Longest a line is allowed to stretch when there is no word timing, per syllable. Stops one line spreading
    /// across a long instrumental break.
    static let maxPerSyllable: Double = 0.62

    static func build(from lines: [LyricLine]) -> [ChromeWord] {
        var out: [ChromeWord] = []
        for (li, line) in lines.enumerated() {
            let tokens: [(text: String, time: Double?)] = tokenize(line.s)
            if tokens.isEmpty { continue }
            let nextStart: Double = li + 1 < lines.count ? lines[li + 1].t : line.t + 5
            let allTimed: Bool = tokens.allSatisfy { $0.time != nil }

            var starts: [Double] = []
            var ends: [Double] = []
            if allTimed {
                for (i, tk) in tokens.enumerated() {
                    starts.append(tk.time ?? line.t)
                    ends.append(i + 1 < tokens.count ? (tokens[i + 1].time ?? nextStart) : min(nextStart, (tk.time ?? line.t) + 2.5))
                }
            } else {
                let weights: [Double] = tokens.map { weight($0.text) }
                let total: Double = weights.reduce(0, +)
                let syllables: Double = tokens.map { syllableCount($0.text) }.reduce(0, +)
                let room: Double = max(0.5, nextStart - line.t)
                let span: Double = min(room * 0.94, max(0.7, syllables * maxPerSyllable))
                var acc: Double = 0
                for w in weights {
                    starts.append(line.t + span * acc / total)
                    acc += w
                    ends.append(line.t + span * acc / total)
                }
            }

            let mean: Double = zip(starts, ends).map { $0.1 - $0.0 }.reduce(0, +) / Double(tokens.count)
            for (i, tk) in tokens.enumerated() {
                let dur: Double = ends[i] - starts[i]
                var emphasis: Double = 0.5
                if mean > 0 { emphasis += min(0.35, max(-0.2, (dur / mean - 1) * 0.25)) }
                if let last = tk.text.last, ",.!?;:".contains(last) { emphasis += 0.1 }
                if let first = tk.text.first, first.isUppercase { emphasis += 0.04 }
                emphasis = min(max(emphasis, 0), 1)
                out.append(ChromeWord(id: out.count, text: tk.text, start: starts[i], end: ends[i], emphasis: emphasis,
                                      trigger: emphasis > 0.82 ? .pulse : .none, lineIndex: li,
                                      lineEnd: i == tokens.count - 1, hasOwnTiming: allTimed))
            }
        }
        // The search in LyricsTimelineEngine needs time order. LRC lines nearly always are; if a source is not, sort and renumber.
        var sorted: Bool = true
        if out.count > 1 {
            for i in 1..<out.count where out[i].start < out[i - 1].start { sorted = false }
        }
        if !sorted {
            let ordered: [ChromeWord] = out.sorted { $0.start < $1.start }
            out = ordered.enumerated().map { (i: Int, w: ChromeWord) -> ChromeWord in
                ChromeWord(id: i, text: w.text, start: w.start, end: w.end, emphasis: w.emphasis, trigger: w.trigger,
                           lineIndex: w.lineIndex, lineEnd: w.lineEnd, hasOwnTiming: w.hasOwnTiming)
            }
        }
        return out
    }

    /// Splits a lyric line into words, reading "<mm:ss.xx>" tags if there are any. The wording is kept as written.
    static func tokenize(_ s: String) -> [(text: String, time: Double?)] {
        var out: [(text: String, time: Double?)] = []
        var cur: String = ""
        var curTime: Double? = nil
        var pending: Double? = nil
        func flush() {
            if !cur.isEmpty { out.append((cur, curTime)) }
            cur = ""
            curTime = nil
        }
        var i: String.Index = s.startIndex
        while i < s.endIndex {
            let ch: Character = s[i]
            if ch == "<", let close = s[i...].firstIndex(of: ">"), let t = parseTag(s[s.index(after: i)..<close]) {
                flush()
                pending = t
                i = s.index(after: close)
                continue
            }
            if ch.isWhitespace {
                flush()
            } else {
                if cur.isEmpty {
                    curTime = pending
                    pending = nil
                }
                cur.append(ch)
            }
            i = s.index(after: i)
        }
        flush()
        return out
    }

    private static func parseTag(_ body: Substring) -> Double? {
        let parts: [Substring] = body.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { return nil }
        return m * 60 + sec
    }

    /// Rough count of sung syllables: groups of vowels. Good enough to give "Hypnotised" more time than "by".
    static func syllableCount(_ w: String) -> Double {
        var groups: Double = 0
        var inGroup: Bool = false
        for ch in w.lowercased() {
            let vowel: Bool = "aeiouyàáâãäåèéêëìíîïòóôõöùúûüœæ".contains(ch)
            if vowel && !inGroup { groups += 1 }
            inGroup = vowel
        }
        if w.lowercased().hasSuffix("e") && groups > 1 && !w.lowercased().hasSuffix("le") { groups -= 1 }
        return max(groups, 1)
    }

    /// A word's share of its line: its syllables, plus a little for a pause after a comma or full stop.
    private static func weight(_ w: String) -> Double {
        var v: Double = syllableCount(w)
        if let last = w.last, ",.!?;:".contains(last) { v += 0.45 }
        return v
    }
}

// MARK: - the playhead

/// Turns the player's raw position estimate into a clean playhead and says when something happened to it.
/// The raw value is the last reading plus the time since, so it can step back a little when the next reading arrives;
/// small backward steps are held, forward steps are followed, and a big jump either way is reported as a seek.
final class ChromePlayhead {
    static let seekThreshold: Double = 0.9

    private(set) var position: Double = 0
    private var lastWall: Double?
    private var playing: Bool = false
    private var needsSnap: Bool = true

    /// Forget everything: the next update is reported as a track change.
    func reset() {
        lastWall = nil
        needsSnap = true
    }

    func update(raw: Double, playing nowPlaying: Bool, wall: Double) -> (position: Double, event: ChromeClockEvent) {
        defer { lastWall = wall }
        if needsSnap || lastWall == nil {
            needsSnap = false
            position = raw
            playing = nowPlaying
            return (position, .trackChanged)
        }
        let dt: Double = max(0, wall - (lastWall ?? wall))
        let expected: Double = position + (playing ? dt : 0)
        let delta: Double = raw - expected
        var event: ChromeClockEvent = .none

        if abs(delta) > Self.seekThreshold {
            position = raw
            event = .seek
        } else if delta >= 0 {
            position = raw                          // follow the player forward
        } else {
            position = expected                     // a small step back is the estimate correcting itself: hold
        }
        if nowPlaying != playing {
            playing = nowPlaying
            if event == .none { event = nowPlaying ? .resumed : .paused }
        }
        return (position, event)
    }
}

// MARK: - the engine

final class LyricsTimelineEngine {
    /// A word stays big this long after it ends before the stage counts as resting (an instrumental, a long pause).
    static let restAfter: Double = 1.4
    static let restFade: Double = 0.9

    private(set) var words: [ChromeWord] = []
    /// Bumped every time the words change, so animators know to snap instead of animating from stale state.
    private(set) var revision: Int = 0

    func configure(lines: [LyricLine]) {
        words = ChromeWordSource.build(from: lines)
        revision += 1
    }

    func clear() {
        words = []
        revision += 1
    }

    /// The state at a playback position. A binary search, so it costs the same after a seek as during playback.
    func state(at position: Double) -> ChromeTimelineState {
        var s = ChromeTimelineState(current: nil, previous: nil, next: nil)
        let n: Int = words.count
        if n == 0 { return s }
        var lo: Int = 0
        var hi: Int = n - 1
        var found: Int = -1
        while lo <= hi {
            let mid: Int = (lo + hi) / 2
            if words[mid].start <= position {
                found = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        if found >= 0 {
            s.current = found
            s.previous = found > 0 ? found - 1 : nil
            s.elapsed = position - words[found].start
            s.progress = min(max(s.elapsed / words[found].duration, 0), 1)
            let overrun: Double = position - words[found].end
            let upcoming: Double = found + 1 < n ? words[found + 1].start - position : 99
            if overrun > Self.restAfter && upcoming > 0.5 {
                s.resting = true
                s.restAmount = min(max((overrun - Self.restAfter) / Self.restFade, 0), 1)
            }
        }
        let nextIndex: Int = found + 1
        s.next = nextIndex < n ? nextIndex : nil
        return s
    }

    /// The shortest gap before this word, used to shorten transitions when words come fast.
    func gapBefore(_ index: Int) -> Double {
        guard index > 0, index < words.count else { return 1 }
        return max(words[index].start - words[index - 1].start, 0.02)
    }
}
