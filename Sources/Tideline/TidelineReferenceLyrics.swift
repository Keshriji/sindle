// TidelineReferenceLyrics.swift — Tideline
// TEST DATA ONLY: a few fragments legible in the reference video, with rough timing.
// The renderer never refers to this; replace it with your synced lyrics.
import SwiftUI
import AppKit

enum TidelineReferenceLyrics {
    static let lines: [OrbitLyricLine] = [
        .init(time: 0.2,  text: "Honorable"),
        .init(time: 1.2,  text: "Ah-huh, ah-huh, ah-huh,", endTime: 3.6),
        .init(time: 4.2,  text: "two, three"),
        .init(time: 5.4,  text: "We on go, we on go, we on go-o-o-o,", endTime: 9.6),
        .init(time: 10.0, text: "Let 'em know, let 'em know-ow-ow-ow", endTime: 14.0),
        .init(time: 14.6, text: "Uh,"),
    ]
    static let loopDuration: TimeInterval = 16.5

    /// Five synthetic "album covers" for the acceptance test: each should give a matching lyric + wave colour.
    static func testArtwork() -> [(name: String, image: NSImage)] {
        func art(_ name: String, _ a: NSColor, _ b: NSColor) -> (String, NSImage) {
            let img = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { r in
                NSGradient(starting: a, ending: b)?.draw(in: r, angle: 55)
                NSColor.black.withAlphaComponent(0.55).setFill()
                NSBezierPath(rect: NSRect(x: 0, y: 0, width: 128, height: 26)).fill()
                return true
            }
            return (name, img)
        }
        return [art("Blue",   NSColor(calibratedRed: 0.10, green: 0.30, blue: 0.92, alpha: 1), NSColor(calibratedRed: 0.05, green: 0.60, blue: 0.85, alpha: 1)),
                art("Purple", NSColor(calibratedRed: 0.55, green: 0.20, blue: 0.85, alpha: 1), NSColor(calibratedRed: 0.30, green: 0.10, blue: 0.55, alpha: 1)),
                art("Red",    NSColor(calibratedRed: 0.85, green: 0.10, blue: 0.15, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.45, alpha: 1)),
                art("Green",  NSColor(calibratedRed: 0.10, green: 0.65, blue: 0.35, alpha: 1), NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.60, alpha: 1)),
                art("Orange", NSColor(calibratedRed: 0.95, green: 0.50, blue: 0.08, alpha: 1), NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.20, alpha: 1))]
    }
}

#if DEBUG
/// Click through five artworks and watch the lyrics, wave and glow change together.
struct TidelinePaletteTestPreview: View {
    @StateObject private var controller: OrbitAnimationController = {
        let c = OrbitAnimationController(lines: TidelineReferenceLyrics.lines)
        c.loopDuration = TidelineReferenceLyrics.loopDuration
        c.sync(playbackTime: 0, isPlaying: true)
        return c
    }()
    @StateObject private var colors = AdaptiveLyricsColorEngine()
    private let arts = TidelineReferenceLyrics.testArtwork()
    var body: some View {
        VStack(spacing: 0) {
            TidelineStageView(controller: controller, colors: colors) { Color(red: 0.10, green: 0.11, blue: 0.14) }
            HStack {
                ForEach(arts, id: \.name) { a in
                    Button(a.name) { colors.updateArtwork(a.image, key: a.name) }
                }
            }.padding(8)
        }
        .frame(width: 1280, height: 760)
        .onAppear { colors.updateArtwork(arts[0].image, key: arts[0].name) }
    }
}
#Preview { TidelinePaletteTestPreview() }
#endif
