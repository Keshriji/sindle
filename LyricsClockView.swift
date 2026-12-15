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
                Text(Self.timeFmt.string(from: d))
                    .font(.system(size: containerHeight * 0.125, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(LinearGradient(colors: onLight ? [Color.black.opacity(0.82), Color(white: 0.25, opacity: 0.8)]
                                                                  : [Color.white.opacity(0.88), Color(white: 0.62, opacity: 0.92)],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: onLight ? .clear : .black.opacity(0.35), radius: 2, x: 0, y: 1)
            }
        }
    }

    /// 7:17 pm on Sat 12 Dec 2026, as in the reference video.
    static var referenceDate: Date {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 12; c.hour = 7; c.minute = 17
        return Calendar.current.date(from: c) ?? Date()
    }
}
