import SwiftUI
import AppKit

/// The seven lock-screen clock faces: Rounded, Classic, Light, Serif, Mono, Tall and Weekday.
enum LockClockFace: Int, CaseIterable, Identifiable {
    case rounded = 0, classic = 1, light = 2, serif = 3, mono = 4, tall = 5, weekday = 6
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .rounded: return "Rounded"
        case .classic: return "Classic"
        case .light:   return "Light"
        case .serif:   return "Serif"
        case .mono:    return "Mono"
        case .tall:    return "Tall"
        case .weekday: return "Weekday"
        }
    }

    static func timeString(_ date: Date, use24h: Bool, seconds: Bool) -> String {
        var parts = use24h ? "H:mm" : "h:mm"
        if seconds { parts += ":ss" }
        let key = "lockclock.\(parts)"
        let fmt = DateFormatter.cached(key: key) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = parts
            return f
        }
        return fmt.string(from: date)
    }

    static func dateString(_ date: Date, long: Bool = false) -> String {
        let key = long ? "lockclock.longdate" : "lockclock.shortdate"
        let fmt = DateFormatter.cached(key: key) {
            let f = DateFormatter()
            f.locale = .current
            f.setLocalizedDateFormatFromTemplate(long ? "EEEEdMMMM" : "EEEdMMM")
            return f
        }
        return fmt.string(from: date)
    }

    static func weekdayString(_ date: Date) -> String {
        let fmt = DateFormatter.cached(key: "lockclock.weekday") {
            let f = DateFormatter(); f.locale = .current; f.dateFormat = "EEEE"; return f
        }
        return fmt.string(from: date).uppercased()
    }
}

private extension DateFormatter {
    static let cacheLock = NSLock()
    static var cache: [String: DateFormatter] = [:]

    static func cached(key: String, make: () -> DateFormatter) -> DateFormatter {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let f = cache[key] { return f }
        let f = make()
        cache[key] = f
        return f
    }
}

/// Draws the clock digits, either solid white with a soft shadow or as see-through glass with lit edges.
struct ClockDigits<S: StringProtocol>: View {
    let text: S
    let font: Font
    let tracking: CGFloat
    let glass: Bool
    var squeezeX: CGFloat = 1
    var stretchY: CGFloat = 1

    private var base: some View {
        Text(text)
            .font(font)
            .tracking(tracking)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    var body: some View {
        Group {
            if glass {
                ZStack {
                    // A bright rim just behind the see-through fill catches the light along each figure's edge.
                    base.foregroundStyle(.white.opacity(0.55)).blur(radius: 0.9)
                    base.foregroundStyle(.ultraThinMaterial)
                    base.foregroundStyle(
                        LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.06), .white.opacity(0.28)],
                                       startPoint: .top, endPoint: .bottom)
                    ).blendMode(.plusLighter)
                }
                .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
            } else {
                base.foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 2)
            }
        }
        .scaleEffect(x: squeezeX, y: stretchY)
    }
}

/// The full lock-screen clock: date above, then the chosen face. `baseSize` scales with screen width.
struct LockClockView: View {
    @ObservedObject private var s = SettingsStore.shared
    var baseSize: CGFloat
    var overrideDate: Date? = nil

    var body: some View {
        LockTimeline(every: s.lockClockSeconds ? 1.0 : 1.0) { tl in
            face(at: overrideDate ?? tl.date)
        }
    }

    @ViewBuilder
    private func face(at date: Date) -> some View {
        let style = LockClockFace(rawValue: s.lockClockStyle) ?? .rounded
        let fs = baseSize * CGFloat(s.lockClockSize)
        let time = LockClockFace.timeString(date, use24h: s.lockClock24h, seconds: s.lockClockSeconds)
        VStack(spacing: fs * 0.06) {
            if s.lockClockDate && style != .weekday {
                Text(LockClockFace.dateString(date))
                    .font(.system(size: fs * 0.19, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                    .lineLimit(1)
            }
            switch style {
            case .rounded:
                ClockDigits(text: time, font: .system(size: fs, weight: .bold, design: .rounded),
                            tracking: -fs * 0.015, glass: s.lockClockGlass)
            case .classic:
                ClockDigits(text: time, font: .system(size: fs, weight: .semibold, design: .default),
                            tracking: 0, glass: s.lockClockGlass)
            case .light:
                ClockDigits(text: time, font: .system(size: fs * 1.04, weight: .ultraLight, design: .default),
                            tracking: fs * 0.01, glass: s.lockClockGlass)
            case .serif:
                ClockDigits(text: time, font: .system(size: fs, weight: .medium, design: .serif),
                            tracking: 0, glass: s.lockClockGlass)
            case .mono:
                ClockDigits(text: time, font: .system(size: fs * 0.95, weight: .light, design: .monospaced),
                            tracking: 0, glass: s.lockClockGlass)
            case .tall:
                ClockDigits(text: time, font: .system(size: fs * 1.04, weight: .heavy, design: .rounded),
                            tracking: -fs * 0.02, glass: s.lockClockGlass, squeezeX: 0.78, stretchY: 1.10)
            case .weekday:
                VStack(spacing: fs * 0.12) {
                    if s.lockClockDate {
                        Text(LockClockFace.dateString(date, long: true))
                            .font(.system(size: fs * 0.16, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    ClockDigits(text: LockClockFace.weekdayString(date),
                                font: .system(size: fs * 0.38, weight: .light, design: .default),
                                tracking: fs * 0.16, glass: s.lockClockGlass)
                    ClockDigits(text: time,
                                font: .system(size: fs * 0.28, weight: .medium, design: .rounded),
                                tracking: fs * 0.03, glass: s.lockClockGlass)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.3), value: s.lockClockStyle)
    }
}

/// Miniature "9:41" tile used in Settings > Lock Screen > Clock, like Needle's clock picker.
struct ClockFaceTilePreview: View {
    let style: Int

    var body: some View {
        let face = LockClockFace(rawValue: style) ?? .rounded
        VStack(spacing: 3) {
            switch face {
            case .rounded:
                Text("9:41").font(.system(size: 23, weight: .bold, design: .rounded))
            case .classic:
                Text("9:41").font(.system(size: 23, weight: .semibold, design: .default))
            case .light:
                Text("9:41").font(.system(size: 23, weight: .ultraLight, design: .default))
            case .serif:
                Text("9:41").font(.system(size: 23, weight: .medium, design: .serif))
            case .mono:
                Text("9:41").font(.system(size: 21, weight: .light, design: .monospaced))
            case .tall:
                Text("9:41").font(.system(size: 24, weight: .heavy, design: .rounded))
                    .scaleEffect(x: 0.78, y: 1.10)
            case .weekday:
                Text("THURSDAY").font(.system(size: 11, weight: .light)).tracking(3.2).lineLimit(1).minimumScaleFactor(0.5)
            }
            Text(face.title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 58)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}
