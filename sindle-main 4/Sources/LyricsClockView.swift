// LyricsClockView.swift — Orbit lyric style
import SwiftUI

/// Small date over a large time, centred. Pass `fixedDate` for the reference mode (Sat 12 Dec, 7:17).
struct LyricsClockView: View {
    var containerHeight: CGFloat
    var fixedDate: Date? = nil
    /// True on a white background: the digits turn dark so they stay readable.
    var onLight: Bool = false

    // Follows the Mac's region and 12/24-hour setting, like the system lock screen clock ("Tue 15 Dec", "1:26").
    private static let dateFmt: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEdMMM"); return f
    }()
    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm")
        // Apple's clock shows no AM/PM mark.
        f.dateFormat = f.dateFormat.replacingOccurrences(of: "a", with: "").replacingOccurrences(of: "\u{202F}", with: "").trimmingCharacters(in: .whitespaces)
        return f
    }()

    var body: some View {
        LockTimeline(every: 15) { tl in      // a plain timer: TimelineView can freeze in the lock-screen layer; 15 s is plenty for minutes
            let d = fixedDate ?? tl.date
            VStack(spacing: containerHeight * 0.002) {
                Text(Self.dateFmt.string(from: d))
                    .font(.system(size: containerHeight * 0.021, weight: .semibold))
                    .foregroundColor(onLight ? Color.black.opacity(0.55) : Color.white.opacity(0.62))
                Self.GlassDigits(text: Self.timeFmt.string(from: d),
                                 size: containerHeight * 0.125,
                                 onLight: onLight)
            }
        }
    }

    /// The liquid glass clock, made the same way as the lock card: a clear pane of true see-through glass cut
    /// into the shape of the numbers, with a light sheen on top so the time stays easy to read.
    private static func glyph(_ text: String, size: CGFloat) -> Text {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
    }

    private static func GlassDigits(text: String, size: CGFloat, onLight: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
        return ZStack {
            // The glass itself: the lock card's clear pane, clipped to the digit shapes.
            Self.glyph(text, size: size)
                .hidden()
                .overlay {
                    LiquidGlassBackground(shape: shape, frost: 0, darkness: 0, tint: .white,
                                          notchFade: false, interactive: false, transparent: true)
                        .mask {
                            Self.glyph(text, size: size)
                        }
                }
            if onLight {
                // On white: dark glass, with a faint light sheen.
                Self.glyph(text, size: size)
                    .foregroundStyle(LinearGradient(colors: [Color.black.opacity(0.68), Color.black.opacity(0.86)],
                                                    startPoint: .top, endPoint: .bottom))
            } else {
                // The liquid sheen: a clear glass body with light catching the top edge and a soft glow below.
                Self.glyph(text, size: size)
                    .foregroundStyle(LinearGradient(stops: [
                        .init(color: .white.opacity(0.78), location: 0.0),
                        .init(color: .white.opacity(0.32), location: 0.32),
                        .init(color: .white.opacity(0.14), location: 0.58),
                        .init(color: .white.opacity(0.46), location: 1.0)
                    ], startPoint: .top, endPoint: .bottom))
                // The rim light: a thin bright edge around each digit.
                Self.glyph(text, size: size)
                    .foregroundStyle(.clear)
                    .shadow(color: .white.opacity(0.55), radius: 1.2)
            }
        }
        .shadow(color: onLight ? .clear : .black.opacity(0.30), radius: 2, x: 0, y: 1)
    }

    /// 7:17 pm on Sat 12 Dec 2026, as in the reference video.
    static var referenceDate: Date {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 12; c.hour = 7; c.minute = 17
        return Calendar.current.date(from: c) ?? Date()
    }
}
