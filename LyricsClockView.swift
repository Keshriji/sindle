// LyricsClockView.swift — Orbit lyric style
import SwiftUI

/// Small date over a large time, centred. Pass `fixedDate` for the reference mode (Sat 12 Dec, 7:17).
struct LyricsClockView: View {
    var containerHeight: CGFloat
    var fixedDate: Date? = nil

    private static let dateFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f }()
    private static let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm"; return f }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let d = fixedDate ?? tl.date
            VStack(spacing: containerHeight * 0.002) {
                Text(Self.dateFmt.string(from: d))
                    .font(.system(size: containerHeight * 0.021, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.62))
                Text(Self.timeFmt.string(from: d))
                    .font(.system(size: containerHeight * 0.125, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.88), Color(white: 0.62, opacity: 0.92)],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
            }
        }
    }

    /// 7:17 pm on Sat 12 Dec 2026, as in the reference video.
    static var referenceDate: Date {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 12; c.hour = 7; c.minute = 17
        return Calendar.current.date(from: c) ?? Date()
    }
}
