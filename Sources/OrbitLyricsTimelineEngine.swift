// OrbitLyricsTimelineEngine.swift — Orbit lyric style
// (Named with an Orbit prefix because Spindle already has a `LyricsTimelineEngine`.)
import Foundation

/// Turns timestamped lines into per-word times and a continuous "progress" value:
/// progress 5.0 means word 5 is being sung; 5.4 means word 6 is 40% of the way into place.
/// It is a pure function of the playback time, so seeking, pausing and track changes need no state.
final class OrbitLyricsTimelineEngine {
    private(set) var words: [OrbitWordModel] = []
    private var arrivalStart: [TimeInterval] = []
    private var arrivalLength: [TimeInterval] = []
    let maxTransition: TimeInterval

    init(lines: [OrbitLyricLine], maxTransition: TimeInterval = 0.6) {
        self.maxTransition = maxTransition
        build(lines)
    }

    private func build(_ lines: [OrbitLyricLine]) {
        let sorted = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.sorted { $0.time < $1.time }
        var out: [OrbitWordModel] = []
        for (li, line) in sorted.enumerated() {
            let tokens = line.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
            guard !tokens.isEmpty else { continue }
            let nextStart = li + 1 < sorted.count ? sorted[li + 1].time : line.time + Double(tokens.count) * 0.4
            let end = line.endTime ?? min(nextStart, line.time + Double(tokens.count) * 0.45)
            let span = max(0.2, end - line.time)
            let weights = tokens.map { Double($0.count) + 1.5 }      // longer words get longer
            let total = weights.reduce(0, +)
            var t = line.time
            for (i, tok) in tokens.enumerated() {
                let dur = span * weights[i] / total
                out.append(OrbitWordModel(id: out.count, text: tok, start: t, end: t + dur, lineIndex: li))
                t += dur
            }
        }
        words = out
        // Each word swings in over a window that ends just after its start time.
        arrivalStart = []; arrivalLength = []
        for (i, w) in out.enumerated() {
            let gapPrev = i > 0 ? w.start - out[i - 1].start : 1.0
            let gapNext = i + 1 < out.count ? out[i + 1].start - w.start : 1.0
            let len = max(0.12, min(maxTransition, 0.8 * min(gapPrev, gapNext)))
            arrivalLength.append(len)
            arrivalStart.append(w.start - 0.25 * len)
        }
    }

    /// Smootherstep: slow start, slow finish, no overshoot.
    private func ease(_ u: Double) -> Double { let x = min(1, max(0, u)); return x * x * x * (x * (x * 6 - 15) + 10) }

    func progress(at t: TimeInterval) -> Double {
        guard !words.isEmpty else { return 0 }
        // last word whose arrival has begun
        var lo = 0, hi = words.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if arrivalStart[mid] <= t { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        if found < 0 { return -1 }
        let u = (t - arrivalStart[found]) / arrivalLength[found]
        return Double(found - 1) + ease(u)
    }

    func activeIndex(at t: TimeInterval) -> Int {
        max(0, min(words.count - 1, Int((progress(at: t)).rounded())))
    }

    var duration: TimeInterval { words.last?.end ?? 0 }
}
