import Foundation
import AppKit
import simd

// Globe: lock-screen lyric style 9.
//
// What the reference shows, measured from the video:
//  - A transparent glass sphere about 0.88 of the screen high, with a thin lit edge.
//  - The lyrics are ONE continuous stream of text that spirals round the sphere like the groove of a record: line after
//    line runs along a row, and when the row has gone once round the sphere the text carries on in the next row down.
//    So the top row holds earlier lyrics, the middle row the lyrics being sung, the bottom row the lyrics still to come.
//  - The whole globe turns, as one solid thing, so that the word being sung is always at the front. It never stops:
//    it turns at the pace of the singing (1 to 2 radians a second in a fast verse) and keeps drifting in the gaps.
//  - The sphere is tilted: rows rise to the right by 9 to 17 degrees, and it leans a little and slowly.
//  - The word being sung is bold, bright, a little larger and lifted slightly off the surface; the other words are
//    smaller, grey and dimmer towards the sides, where the curve compresses them, and nearly gone on the far side.
//
// Everything is a pure function of the playback position (no stored state), so seeking and pausing just work.
//
// Files:  GlobeTimeline.swift  (this)  SphericalLyricsEngine, SphericalCoordinate, GlobeLyricWord,
//                                      GlobeProjectionEngine, GlobeRotationAnimator
//         GlobeText.swift              line and word textures
//         GlobeMetal.swift             shaders, Globe3DRenderer, GlobeLightingRenderer, ActiveGlobeLyricRenderer
//         GlobeView.swift              GlobeLyricsView, GlobeColorPalette, AlbumArtworkColorAnalyzer

// MARK: - the numbers

enum GlobeSpec {
    static let rowSpacing: Double = 0.30                  // radians of latitude between one turn of the spiral and the next
    static let radiusShare: Double = 0.44                 // sphere radius as a share of the screen height
    static let centerX: Double = 0.5
    static let centerY: Double = 0.54
    static let camD: Double = 5.0                         // camera distance in sphere radii: mild perspective
    static let emAngle: Double = 0.118                    // one em of text, in radians along the surface
    static let activeScale: Double = 1.12                 // the bold word is a little larger; its slot is wide enough that it never touches a neighbour
    static let wordSpace: String = "\u{2002}"             // an en space: words sit about twice as far apart as with a normal space, as in the reference
    static let lineGap: Double = 0.30                     // radians between two lines
    static let regularWeight: Double = 0.34               // AppKit weight scale: between semibold and bold
    static let activeWeight: Double = 0.58                // heavy
    static let tracking: Double = -0.012                  // em
    static let activeLift: Double = 0.05                  // the active word floats this far off the surface (radius share)
    static let visibleSpan: Double = 3.4 * Double.pi      // lines further than this from the front (a turn and a half) are not drawn
    static let smoothing: Double = 0.12                   // seconds either side over which the turning speed is averaged
    static let preDrift: Double = 0.15                    // rad/s the globe turns before the first word
    static let tailDrift: Double = 0.15                   // and after the last
}

/// A point on the sphere. Latitude is up, longitude is to the right, zero is the front.
struct SphericalCoordinate {
    var lat: Double
    var lon: Double
}

// MARK: - fonts and measuring

enum GlobeFont {
    static func ns(_ size: CGFloat, weight: Double) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: NSFont.Weight(rawValue: CGFloat(weight)))
    }

    static func attrs(_ size: CGFloat, weight: Double, color: NSColor = NSColor.white) -> [NSAttributedString.Key: Any] {
        [.font: ns(size, weight: weight), .foregroundColor: color, .kern: GlobeSpec.tracking * Double(size)]
    }

    /// Width of `s` in em.
    static func widthEm(_ s: String, weight: Double) -> Double {
        let sz: CGFloat = 100
        return Double((s as NSString).size(withAttributes: attrs(sz, weight: weight)).width) / 100
    }
}

// MARK: - words and lines

struct GlobeLyricWord {
    let text: String
    let start: Double           // seconds
    let end: Double
    let x0: Double              // where it begins and ends along its line, in em
    let x1: Double
}

struct GlobeLine {
    let index: Int              // among the non-empty lines
    let text: String
    let words: [GlobeLyricWord]
    let start: Double
    let end: Double
    let widthEm: Double
    var stripStart: Double      // where the line begins along the spiral, in radians
    var widthRad: Double { widthEm * GlobeSpec.emAngle }
}

// MARK: - the engine

/// Which words are where on the sphere at playback position `t`.
final class SphericalLyricsEngine {
    private(set) var lines: [GlobeLine] = []
    private var lineStarts: [Double] = []
    // Every word of the song in order, with when it starts and where its centre is along the spiral.
    private var flatStart: [Double] = []
    private var flatCentre: [Double] = []

    var isEmpty: Bool { lines.isEmpty }

    init(lines source: [LyricLine]) {
        var items: [(t: Double, s: String)] = []
        for l in source {
            // Strip any per-word time tags: the words are shown, not the tags.
            let clean: String = l.s.replacingOccurrences(of: "<[0-9:.]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty { items.append((l.t, clean)) }
        }
        items.sort { $0.t < $1.t }

        var built: [GlobeLine] = []
        var pos: Double = 0
        for (i, item) in items.enumerated() {
            let tokens: [String] = item.s.split(separator: " ").map { String($0) }
            if tokens.isEmpty { continue }
            let start: Double = item.t
            let nextStart: Double = i + 1 < items.count ? items[i + 1].t : start + 4
            let avail: Double = max(0.6, (nextStart - start) * 0.92)
            var weights: [Double] = []
            for tok in tokens {
                var letters: Int = 0
                for ch in tok where ch.isLetter || ch.isNumber { letters += 1 }
                weights.append(0.12 + 0.045 * Double(max(letters, 1)))
            }
            let total: Double = weights.reduce(0, +)
            // A long gap before the next line is not filled: the words are sung in the first part of it.
            let span: Double = min(avail, max(1.0, total * 1.6))

            var words: [GlobeLyricWord] = []
            var acc: Double = 0
            var prefix: String = ""
            for (g, tok) in tokens.enumerated() {
                let ws: Double = start + span * acc / total
                acc += weights[g]
                let we: Double = start + span * acc / total
                let x0: Double = prefix.isEmpty ? 0 : GlobeFont.widthEm(prefix + GlobeSpec.wordSpace, weight: GlobeSpec.regularWeight)
                prefix = prefix.isEmpty ? tok : prefix + GlobeSpec.wordSpace + tok
                let x1: Double = GlobeFont.widthEm(prefix, weight: GlobeSpec.regularWeight)
                words.append(GlobeLyricWord(text: tok, start: ws, end: we, x0: x0, x1: x1))
            }
            let text: String = tokens.joined(separator: GlobeSpec.wordSpace)
            var line = GlobeLine(index: built.count, text: text, words: words, start: start, end: start + span,
                                 widthEm: words.last?.x1 ?? 0, stripStart: pos)
            line.stripStart = pos
            pos += line.widthRad + GlobeSpec.lineGap          // the next line follows on the same spiral
            built.append(line)
        }
        lines = built
        lineStarts = built.map { $0.start }
        for l in built {
            for w in l.words {
                flatStart.append(w.start)
                flatCentre.append(l.stripStart + (w.x0 + w.x1) / 2 * GlobeSpec.emAngle)
            }
        }
    }

    // MARK: which line and word

    /// The last line that has started by `t`.
    func activeLine(_ t: Double) -> Int? {
        var lo = 0
        var hi = lineStarts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lineStarts[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }

    /// How "sung" each word is right now, 0 to 1, for the words around the current one (usually one or two).
    func activations(_ t: Double) -> [(line: Int, word: Int, a: Double)] {
        guard let L = activeLine(t) else { return [] }
        var out: [(line: Int, word: Int, a: Double)] = []
        for j in max(0, L - 1)...min(lines.count - 1, L + 1) {
            let line: GlobeLine = lines[j]
            let nextLine: Double = j + 1 < lines.count ? lines[j + 1].start : Double.infinity
            for (w, word) in line.words.enumerated() {
                let isLast: Bool = w == line.words.count - 1
                // The last word of a line stays lit a little after it, until the next line starts.
                let e: Double = isLast ? min(nextLine, line.end + 1.2) : word.end
                let rise: Double = globeSstep(word.start - 0.10, word.start + 0.22, t)
                let fall: Double = 1 - globeSstep(e - 0.02, e + 0.26, t)
                let a: Double = rise * fall
                if a > 0.003 { out.append((j, w, a)) }
            }
        }
        return out
    }

    // MARK: how the globe turns

    /// Where along the spiral the reading point is at `t`: it glides from the centre of each word to the centre of
    /// the next at the pace of the singing, and never stops, so across a gap between lines it keeps turning.
    private func rawTheta(_ t: Double) -> Double {
        guard let firstStart = flatStart.first, let lastStart = flatStart.last else { return 0 }
        if t < firstStart { return flatCentre[0] - min(firstStart - t, 4.0) * GlobeSpec.preDrift }
        if t >= lastStart {
            guard let lastLine = lines.last, let lastWord = lastLine.words.last else { return flatCentre[flatCentre.count - 1] }
            let halfWord: Double = (lastWord.x1 - lastWord.x0) / 2 * GlobeSpec.emAngle
            let f: Double = min(max((t - lastStart) / max(lastLine.end - lastStart, 0.01), 0), 1)
            return flatCentre[flatCentre.count - 1] + halfWord * 0.6 * f
                + min(max(t - lastLine.end, 0), 3.0) * GlobeSpec.tailDrift
        }
        var lo = 0
        var hi = flatStart.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if flatStart[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        let i: Int = max(0, lo - 1)
        let t0: Double = flatStart[i]
        let t1: Double = flatStart[i + 1]
        let f: Double = t1 > t0 ? min(max((t - t0) / (t1 - t0), 0), 1) : 0
        return flatCentre[i] + (flatCentre[i + 1] - flatCentre[i]) * f
    }

    /// The globe's turn at `t`: the reading point, averaged over a short moment either side so that the speed changes
    /// smoothly from word to word instead of in steps.
    func theta(_ t: Double) -> Double {
        var sum: Double = 0
        for k in -2...2 { sum += rawTheta(t + Double(k) * GlobeSpec.smoothing / 2) }
        return sum / 5
    }
}

@inline(__always) func globeSmooth(_ u: Double) -> Double {
    let x: Double = min(max(u, 0), 1)
    return x * x * (3 - 2 * x)
}

@inline(__always) func globeSstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    globeSmooth((x - a) / (b - a))
}

// MARK: - how the whole globe sits and sways

/// The tilt of the sphere. The rows rise to the right by 9 to 17 degrees (it drifts slowly between the two, as in the
/// reference), and the globe leans up and down a little, so the word being sung moves between the upper and middle row.
enum GlobeRotationAnimator {
    static func attitude(_ t: Double) -> (roll: Double, pitch: Double, yaw: Double) {
        let roll: Double = 0.23 - 0.08 * cos(2 * Double.pi * t / 20) + 0.015 * sin(2 * Double.pi * t / 7.3)
        let pitch: Double = 0.05 + 0.09 * sin(2 * Double.pi * t / 10.5)
        let yaw: Double = 0.06 * sin(2 * Double.pi * t / 6.1)       // a slow wander of the reading point either side of the front
        return (roll, pitch, yaw)
    }
}

// MARK: - perspective

/// Real 3D: a point of the sphere is turned by the globe's tilt, then projected through a pinhole camera.
/// The same matrix is given to the shader, which does this for every vertex of every word.
struct GlobeProjectionEngine {
    let radiusPx: Double
    let cx: Double
    let cy: Double
    let focal: Double
    let rows: [SIMD3<Double>]

    init(size: CGSize, radiusShare: Double, roll: Double, pitch: Double) {
        radiusPx = radiusShare * Double(size.height)
        cx = Double(size.width) * GlobeSpec.centerX
        cy = Double(size.height) * GlobeSpec.centerY
        let D: Double = GlobeSpec.camD
        focal = radiusPx * (D * D - 1).squareRoot()      // so the sphere's outline is exactly `radiusPx`
        let cz: Double = cos(roll), sz: Double = sin(roll), c: Double = cos(pitch), s: Double = sin(pitch)
        rows = [SIMD3<Double>(cz, -sz * c, sz * s),
                SIMD3<Double>(sz, cz * c, -cz * s),
                SIMD3<Double>(0, s, c)]
    }

    /// Pixels along the surface per radian, at the front of the sphere. Text is drawn at this density.
    var pxPerRad: Double { focal / (GlobeSpec.camD - 1) }

    func project(_ c: SphericalCoordinate, radius: Double = 1) -> (x: Double, y: Double, z: Double, scale: Double) {
        let p = SIMD3<Double>(cos(c.lat) * sin(c.lon), sin(c.lat), cos(c.lat) * cos(c.lon)) * radius
        let q = SIMD3<Double>(simd_dot(rows[0], p), simd_dot(rows[1], p), simd_dot(rows[2], p))
        let s: Double = focal / (GlobeSpec.camD - q.z)
        return (cx + q.x * s, cy - q.y * s, q.z, s)
    }
}
