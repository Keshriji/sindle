import SwiftUI
import AppKit

/// What changed in this build. Needle shows its notes after an update; Spindle opens this once per
/// version and keeps it in the menu bar afterwards.
struct WhatsNewView: View {
    var finish: () -> Void

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    private let items: [(symbol: String, title: String, text: String)] = [
        ("clock.fill", "Seven lock-screen clocks",
         "Rounded, Classic, Light, Serif, Mono, Tall and Weekday — with glass figures, date and size."),
        ("rectangle.inset.filled.and.person.filled", "Album backgrounds & no-card player",
         "Pick System, Album Blur, Sharp Cover or Aura behind the lock player, and slide Opacity down to No Card."),
        ("text.below.photo.fill", "18 lyric styles, live controls",
         "Bloom, Water, Wave, Focus and full-screen Lens join Mist, Stars and eight Metal shader looks. Each style shows only its own sliders."),
        ("photo.on.rectangle.angled", "Live wallpapers",
         "Twelve scenes behind your desktop icons — Kaleidoscope, Ink Bloom, Black Hole, Rain and more — moving to the music."),
        ("display.2", "Every display",
         "Beat Glow lights each monitor with its own notch and corners, and the island can move to the display you pick."),
        ("heart.fill", "Loved in Apple Music",
         "The heart in the island likes the current song in Apple Music and keeps it in your listening diary.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "opticaldisc").font(.system(size: 30)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What's new in Spindle").font(.title2.bold())
                    Text("Version \(version)").font(.callout).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(items, id: \.title) { item in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.tint)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.system(size: 13, weight: .semibold))
                                Text(item.text).font(.system(size: 12))
                                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            HStack {
                Spacer()
                Button("Continue") { finish() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480, height: 430)
    }
}

enum WhatsNewController {
    private static var win: NSWindow?
    private static let seenKey = "spindle.whatsNewSeen"

    /// Opens the notes, and remembers the version that was read.
    static func show() {
        if win == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WhatsNewView(finish: {
                markSeen()
                win?.close()
            })))
            w.title = "What's New"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }

    /// Called at launch: a new version opens the notes by itself, an old one stays quiet.
    static func showIfNew() {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
        guard UserDefaults.standard.string(forKey: seenKey) != version else { return }
        show()
    }

    private static func markSeen() {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
        UserDefaults.standard.set(version, forKey: seenKey)
    }
}
