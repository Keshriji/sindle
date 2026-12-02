import SwiftUI

/// A repeating redraw for the lock screen that runs on a plain timer.
///
/// SwiftUI's own TimelineView is tied to the window's visibility, and a window moved into the lock-screen layer can
/// count as hidden. Then the progress bar, the clock and the lyric animations freeze or crawl, which showed up as "the
/// timing line does not work on the lock screen" and as random lag. A timer in the common run-loop mode keeps ticking.
struct LockTimelineTick { let date: Date }

struct LockTimeline<Content: View>: View {
    private let every: TimeInterval
    private let content: (LockTimelineTick) -> Content
    @State private var date = Date()

    init(every: TimeInterval, @ViewBuilder content: @escaping (LockTimelineTick) -> Content) {
        self.every = every
        self.content = content
    }

    var body: some View {
        content(LockTimelineTick(date: date))
            .onReceive(Timer.publish(every: every, tolerance: every * 0.1, on: .main, in: .common).autoconnect()) { now in
                date = now
            }
    }
}
