// LockScreenClockView.swift — Glass card experience
// Large, light, translucent time with a small date above it, centred, with no container.
// Real system time, the Mac's locale and 12/24-hour setting, independent of playback.
import SwiftUI

struct LockScreenDateView: View {
    var height: CGFloat                 // container height; type scales with it
    var fixedDate: Date? = nil

    var body: some View {
        TimelineView(.everyMinute) { tl in
            let f = DateFormatter()
            let _ = f.setLocalizedDateFormatFromTemplate("EEEdMMM")      // "Sat 12 Dec"
            Text(f.string(from: fixedDate ?? tl.date))
                .font(.system(size: height * 0.027, weight: .semibold, design: .serif))
                .foregroundColor(Color.white.opacity(0.78))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        }
    }
}

struct LockScreenClockView: View {
    var height: CGFloat
    var fixedDate: Date? = nil

    private func timeString(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm")                      // follows 12 / 24-hour preference
        f.amSymbol = ""; f.pmSymbol = ""                                 // the reference shows no AM/PM
        return f.string(from: d).trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        TimelineView(.everyMinute) { tl in
            let s = timeString(fixedDate ?? tl.date)
            Group {
                if #available(macOS 14.0, *) {
                    Text(s).contentTransition(.numericText()).animation(.easeInOut(duration: 0.5), value: s)
                } else {
                    Text(s)
                }
            }
            .font(.system(size: height * 0.135, weight: .light))
            .monospacedDigit()
            .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.92), Color.white.opacity(0.58)],
                                            startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.white.opacity(0.18), radius: 10)       // the faint glassy halo
            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        }
    }
}

/// Date directly above time, as one centred block.
struct LockScreenClockBlock: View {
    var height: CGFloat
    var fixedDate: Date? = nil
    var body: some View {
        VStack(spacing: height * 0.004) {
            LockScreenDateView(height: height, fixedDate: fixedDate)
            LockScreenClockView(height: height, fixedDate: fixedDate)
        }
    }
}
