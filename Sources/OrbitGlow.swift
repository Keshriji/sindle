// OrbitGlow.swift — album-art glow engine and ambient lighting view for the Orbit lyric style
import SwiftUI
import AppKit

/// Tracks the dominant colour of the current album artwork and drives a faint ambient tint behind the lyrics.
final class AdaptiveLyricsGlowEngine: ObservableObject {
    @Published var color: Color = .white
    @Published var intensity: Double = 0.18
    private var lastKey: String = ""

    func updateArtwork(_ image: NSImage?, key: String) {
        guard key != lastKey else { return }
        lastKey = key
        guard let image else { return }
        // Sample a rough dominant colour from the artwork.
        let size = NSSize(width: 4, height: 4)
        let small = NSImage(size: size)
        small.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: size))
        small.unlockFocus()
        if let bmp = NSBitmapImageRep(data: small.tiffRepresentation ?? Data()) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0, n: CGFloat = 0
            for x in 0..<4 {
                for y in 0..<4 {
                    if let c = bmp.colorAt(x: x, y: y) {
                        r += c.redComponent; g += c.greenComponent; b += c.blueComponent; a += c.alphaComponent; n += 1
                    }
                }
            }
            if n > 0 { color = Color(red: Double(r/n), green: Double(g/n), blue: Double(b/n)) }
        }
    }
}

/// A faint album-colour tint drawn over the shared lyrics background.
struct AlbumAmbientLightingView: View {
    @ObservedObject var glow: AdaptiveLyricsGlowEngine
    var body: some View {
        RadialGradient(colors: [glow.color.opacity(glow.intensity), .clear],
                       center: .center, startRadius: 0,
                       endRadius: 600)
            .blendMode(.screen)
            .ignoresSafeArea()
    }
}