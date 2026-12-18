// MusicProgressView.swift — Glass card experience
// Thin progress bar with elapsed time on the left and remaining time on the right. Drag to seek.
import SwiftUI

enum MusicTime {
    static func string(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct MusicProgressView: View {
    @ObservedObject var now: MusicNowPlaying
    var unit: CGFloat                       // container height; sizes scale with it
    @State private var scrubbing: Double?   // 0…1 while dragging
    @State private var hovering = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            let t = now.currentTime(at: tl.date)
            let frac = now.duration > 0 ? t / now.duration : 0
            let shown = scrubbing ?? frac
            let shownTime = scrubbing.map { $0 * now.duration } ?? t
            HStack(spacing: unit * 0.010) {
                Text(MusicTime.string(shownTime)).frame(minWidth: unit * 0.04, alignment: .leading)
                GeometryReader { geo in
                    let h = max(2.5, unit * 0.0045)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.26)).frame(height: h)
                        Capsule().fill(Color.white.opacity(0.88)).frame(width: geo.size.width * CGFloat(shown), height: h)
                        Circle().fill(Color.white).frame(width: h * 2.6, height: h * 2.6)
                            .offset(x: geo.size.width * CGFloat(shown) - h * 1.3)
                            .opacity(scrubbing != nil || hovering ? 1 : 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in scrubbing = Double(min(1, max(0, v.location.x / geo.size.width))) }
                        .onEnded { v in
                            let f = Double(min(1, max(0, v.location.x / geo.size.width)))
                            if now.duration > 0 { now.setElapsed(f * now.duration); now.actions.seek(f * now.duration) }
                            scrubbing = nil
                        })
                    .onHover { hovering = $0 }
                }
                .frame(height: unit * 0.02)
                Text("-" + MusicTime.string(max(0, now.duration - shownTime))).frame(minWidth: unit * 0.045, alignment: .trailing)
            }
            .font(.system(size: unit * 0.0165, weight: .medium)).monospacedDigit()
            .foregroundColor(Color.white.opacity(0.72))
        }
    }
}
