import SwiftUI
import AppKit

// MARK: - the words

/// The wording of the trial countdown shown in the notch. Pure functions, driven by the real remaining time
/// (Licensing.trialSecondsLeft), never by a typed-in number.
enum TrialNotice {
    static func text(seconds s: TimeInterval) -> String {
        if s <= 0 { return "TRIAL EXPIRED" }
        if s >= 86_400 {
            let d = Int((s / 86_400).rounded(.up))                    // 1.2 days still reads as "2 DAYS", like Settings
            return d == 1 ? "1 DAY TRIAL LEFT" : "\(d) DAYS TRIAL LEFT"
        }
        let h = Int(s / 3_600)
        if h >= 1 { return h == 1 ? "1 HOUR LEFT" : "\(h) HOURS LEFT" }
        let m = max(1, Int((s / 60).rounded(.up)))
        return m == 1 ? "1 MINUTE LEFT" : "\(m) MINUTES LEFT"
    }

    static func isExpired(_ text: String) -> Bool { text == "TRIAL EXPIRED" }

    /// "Wed 18 Dec 2026, 15:43" in the Mac's own region and time zone. The stored expiry is an absolute moment in time.
    static func expiryString(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }

    /// "2 days 3 hours", "5 hours 10 minutes", "12 minutes": the long form for the details panel.
    static func longRemaining(_ s: TimeInterval) -> String {
        if s <= 0 { return "Ended" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 2
        f.allowedUnits = s >= 86_400 ? [.day, .hour] : (s >= 3_600 ? [.hour, .minute] : [.minute])
        return f.string(from: s) ?? ""
    }
}

// MARK: - the details panel (click the note in the notch)

@MainActor
enum TrialPanelController {
    private static var panel: NSPanel?
    private static var closeWork: DispatchWorkItem?

    static func show() {
        close()
        guard let screen = NSScreen.main else { return }
        let size = CGSize(width: 320, height: 190)
        let topInset = screen.safeAreaInsets.top
        let origin = CGPoint(x: screen.frame.midX - size.width / 2,
                             y: screen.frame.maxY - topInset - size.height - 8)
        let p = NSPanel(contentRect: CGRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.contentView = NSHostingView(rootView: TrialInfoView(close: { close() }))
        p.orderFrontRegardless()
        panel = p
        let w = DispatchWorkItem { close() }                       // it does not stay forever
        closeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: w)
    }

    static func close() {
        closeWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }
}

struct TrialInfoView: View {
    let close: () -> Void
    @ObservedObject private var license = Licensing.shared

    var body: some View {
        let secs = license.trialSecondsLeft()
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: (secs ?? 1) <= 0 ? "exclamationmark.circle" : "hourglass")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                Text(secs.map { TrialNotice.text(seconds: $0) } ?? "SPINDLE IS LICENSED")
                    .font(.system(size: 12, weight: .semibold)).tracking(0.5).foregroundStyle(.white)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close")
            }
            if let secs {
                detail("Time left", TrialNotice.longRemaining(secs))
                detail("Ends", TrialNotice.expiryString(license.trialEndsOn))
                Text("Your settings are kept either way.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            } else {
                Text("This Mac is licensed. Nothing to count down.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                pill("Upgrade", primary: true) { close(); NotchLicence.show() }
                pill("Manage licence", primary: false) { close(); NotchLicence.show() }
            }
        }
        .padding(16)
        .frame(width: 320, height: 190)
        .background(LiquidGlassBackground(shape: shape, frost: 1, darkness: 0.55, tint: .black))
        .clipShape(shape)
        .environment(\.colorScheme, .dark)
    }

    private func detail(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            Spacer()
            Text(v).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).monospacedDigit()
        }
    }

    private func pill(_ title: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primary ? Color.black : Color.white)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(Capsule().fill(primary ? Color.white : Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }
}
